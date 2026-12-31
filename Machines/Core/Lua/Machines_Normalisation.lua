-- The database checks the opponent during combat. Lua mirrors excess strength at the same scope as the source property without changing the original.
local prefix = "SGA_NORM_"
local cap = 250
local offsets = {}
local count = 0
for argument in GameInfo.ModifierArguments() do
  if argument.Name == "Key" and argument.ModifierId:sub(1, #prefix) == prefix
      and argument.Value:sub(1, #prefix) == prefix then
    local source = argument.Value:sub(#prefix + 1)
    if not offsets[source] then
      offsets[source] = argument.Value
      count = count + 1
    end
  end
end
print("Combat Normalisation: property keys", count)
if count == 0 then return end

local function sync(object)
  for source, offset in pairs(offsets) do
    local value = object:GetProperty(source)
    local excess = type(value) == "number" and math.min(0, cap - value) or 0
    if (object:GetProperty(offset) or 0) ~= excess then
      object:SetProperty(offset, excess)
    end
  end
end

local function syncUnit(id, unitID)
  local player = Players[id]
  if not player then return end
  sync(player)
  local unit = player:GetUnits():FindID(unitID)
  if unit then sync(unit) end
end

local function syncPlayer(id)
  local player = Players[id]
  if not player or not player:IsAlive() then return end
  sync(player)
  for _, unit in player:GetUnits():Members() do sync(unit) end
end

-- Run after the usual source scripts. Combat and kill callbacks can arrive separately, and a newly created unit may have received its own property.
Events.UnitAddedToMap.Add(syncUnit)
Events.UnitKilledInCombat.Add(function(victim, victimUnit, killer, killerUnit)
  if Players[victim] then sync(Players[victim]) end
  if killer and killerUnit then syncUnit(killer, killerUnit) end
end)
Events.Combat.Add(function(result)
  local k = CombatResultParameters
  local function update(side)
    local id = side and side[k.ID]
    if id and id.type == ComponentType.UNIT then syncUnit(id.player, id.id) end
  end
  update(result[k.ATTACKER])
  update(result[k.DEFENDER])
end)
Events.PlayerTurnActivated.Add(syncPlayer)
for _, id in ipairs(PlayerManager.GetWasEverAliveIDs()) do syncPlayer(id) end
