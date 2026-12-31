-- Machine siege: AI annexation requires a lethal automatic hit.
local CIV = "CIVILIZATION_SGA_MACHINES"
local WALL_DAMAGE, CITY_DAMAGE, RADIUS, MIN_FORCE = 60, 50, 2, 3

local MAX_SCALING_UNITS = 8
local EXTRA_WALL_DAMAGE, EXTRA_CITY_DAMAGE = 15, 10

local function force(player, x, y)
  local n, melee = 0, false
  for _,u in player:GetUnits():Members() do
    local r = GameInfo.Units[u:GetType()]
    if r and (r.Domain == "DOMAIN_LAND" or r.Domain == "DOMAIN_SEA")
      and (r.Combat > 0 or r.RangedCombat > 0 or r.Bombard > 0)
      and (not u.IsEmbarked or not u:IsEmbarked())
      and Map.GetPlotDistance(x,y,u:GetX(),u:GetY()) <= RADIUS then
      n = n + 1
      if r.Combat > 0 and r.RangedCombat == 0 and r.Bombard == 0
        and (r.CanCapture == true or r.CanCapture == 1) then melee = true end
      if n >= MAX_SCALING_UNITS and melee then return MAX_SCALING_UNITS end
    end
  end
  if melee and n >= MIN_FORCE then return n end
end

-- Store attacks per attacker and city so a reload cannot award a second hit.
local function onCombat(result)
  local k = CombatResultParameters
  local a, d = result[k.ATTACKER], result[k.DEFENDER]
  local attacker, defender = a and a[k.ID], d and d[k.ID]
  if not attacker or not defender or defender.type ~= ComponentType.DISTRICT then return end
  local id = attacker.player
  local cfg, player = PlayerConfigurations[id], Players[id]
  if not cfg or cfg:GetCivilizationTypeName() ~= CIV or not player or player:IsHuman() then return end
  local owner = Players[defender.player]
  local target = owner and owner:GetDistricts():FindID(defender.id)
  local pos = result[k.LOCATION]
  local city
  if target then
    city = CityManager.GetCityAt(target:GetX(),target:GetY())
  elseif pos then
    city = CityManager.GetCityAt(pos.x,pos.y)
  end
  if city and city:GetOwner() == defender.player then
    city:SetProperty("MS2_attack_"..id,Game.GetCurrentGameTurn())
  end
end

local function resolve(id, player, owner, x, y, turn)
  local city = CityManager.GetCityAt(x,y)
  if not city or city:GetOwner() ~= owner or not player:GetDiplomacy():IsAtWarWith(owner) then return end
  if city:GetProperty("MS2_attack_"..id) == turn then
    print("Machine Siege skipped: conventional attack",turn,id,x,y)
    return
  end
  local key = "MS2_"..id.."_"..owner.."_"
  local last = city:GetProperty(key.."turn")
  if last == turn then return end
  local unitCount = force(player,x,y)
  if not unitCount then return end
  local extraUnits = unitCount - MIN_FORCE
  local wallDamage = WALL_DAMAGE + extraUnits * EXTRA_WALL_DAMAGE
  local cityDamage = CITY_DAMAGE + extraUnits * EXTRA_CITY_DAMAGE
  local district = CityManager.GetDistrictAt(x,y)
  if not district then return end
  local layer = DefenseTypes.DISTRICT_GARRISON
  local maximum = district:GetMaxDamage(layer)
  if not maximum or maximum <= 0 then return end
  local hp = maximum - district:GetDamage(layer)
  if hp <= 0 then return end
  city:SetProperty(key.."turn",turn)
  local outer = DefenseTypes.DISTRICT_OUTER
  local wallMax = district:GetMaxDamage(outer)
  local walls = wallMax > 0 and math.max(0, wallMax - district:GetDamage(outer)) or 0
  local cityHit = cityDamage
  if walls > 0 then
    -- Spend the wall hit first. Only unused points can reach the city.
    local wallHit = math.min(wallDamage, walls)
    district:ChangeDamage(outer, wallHit, id)
    walls = math.max(0, wallMax - district:GetDamage(outer))
    cityHit = math.min(cityDamage, wallDamage - wallHit)
  end
  -- Resolve the lethal point by transfer, keeping the district alive for the engine call.
  local lethal = walls == 0 and cityHit >= hp
  if walls == 0 and cityHit > 0 and hp > 1 then
    district:ChangeDamage(layer, math.min(cityHit, hp - 1), id)
  end
  hp = maximum - district:GetDamage(layer)
  print("Machine Siege",turn,id,x,y,"lethal",lethal,"walls",walls,wallMax,"HP",hp,maximum)
  if lethal then
    local ok,err = pcall(CityManager.TransferCity,city,id)
    local after = CityManager.GetCityAt(x,y)
    if after and after:GetOwner() == id then
      print("Machine Siege annexed",turn,id,x,y)
    else
      print("Machine Siege transfer failed",turn,id,x,y,ok,err)
    end
  end
end

local function onTurn(id)
  local cfg, player = PlayerConfigurations[id], Players[id]
  if not cfg or cfg:GetCivilizationTypeName() ~= CIV or not player or player:IsHuman() or not player:IsAlive() then return end
  local turn = Game.GetCurrentGameTurn()
  if player:GetProperty("MS2_processed") == turn then return end
  player:SetProperty("MS2_processed",turn)
  local targets = {}
  for _,owner in ipairs(PlayerManager.GetWasEverAliveIDs()) do
    local other = Players[owner]
    if owner ~= id and other and other:IsAlive() and player:GetDiplomacy():IsAtWarWith(owner) then
      for _,city in other:GetCities():Members() do
        targets[#targets+1] = {owner,city:GetX(),city:GetY()}
      end
    end
  end
  for _,t in ipairs(targets) do
    local ok,err = pcall(resolve,id,player,t[1],t[2],t[3],turn)
    if not ok then print("Machine Siege error",turn,id,err) end
  end
end
Events.Combat.Add(onCombat)
Events.PlayerTurnDeactivated.Add(onTurn)
print("Machine Siege fallback loaded", CIV)
