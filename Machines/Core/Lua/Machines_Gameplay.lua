local CIV = "CIVILIZATION_SGA_MACHINES"
local LEARNING_COUNT = "SGA_MACHINES_LEARNING_COUNT"
local LAST_LEARNING_GAIN = "SGA_MACHINES_LAST_LEARNING_GAIN_TURN"
local LAST_LEARNING_DECAY = "SGA_MACHINES_LAST_LEARNING_DECAY_TURN"
local LEARNING_CAP = 255
-- Use the pre-loss bonus. Decay can return the player to a faster tier.
local function LearningAfterLoss(current)
  if current < 20 then return current + 5 end
  if current < 40 then return current + 4 end
  if current < 60 then return current + 3 end
  return math.min(LEARNING_CAP, current + 2)
end
local LEARNING_INTERVAL = 2
local LEARNING_DECAY_DIVISOR = 4 -- Remove one quarter of the bonus, rounding the loss up.
local LEARNING_NOTIFICATION = DB.MakeHash("NOTIFICATION_SGA_MACHINES_LEARNING_PROTOCOL")
local FORMATION = "SGA_MACHINES_FORMATION_STRENGTH"
local PROCESSED = "SGA_MACHINES_POPULATION_PROCESSED"
local ALREADY_PROCESSED = "SGA_MACHINES_CITY_ALREADY_PROCESSED"
local EXPORT_GOLD = "SGA_MACHINES_VERSATRAN_EXPORT_GOLD"
local IMPORT_PRODUCTION = "SGA_MACHINES_VERSATRAN_IMPORT_PRODUCTION"
local GOLD_PERCENT_PER_EXPORT = 25
local PRODUCTION_PERCENT_WITH_IMPORT = 25
local sentinel = GameInfo.Units["UNIT_SGA_MACHINES_SENTINEL"].Index
local digger = GameInfo.Units["UNIT_SGA_MACHINES_DIGGER"].Index
local versatran = GameInfo.Resources["RESOURCE_SGA_MACHINES_VERSATRAN"].Index
local VERSATRAN_SUPPLY = 0
for argument in GameInfo.ModifierArguments() do
  if argument.ModifierId == "SGA_MACHINES_VERSATRAN_SUPPLY" and argument.Name == "Amount" then
    VERSATRAN_SUPPLY = tonumber(argument.Value) or 0
    break
  end
end
local populationByPlot = {}
local tiers = {
  {4, "HUMAN_FIELDS"}, {8, "BIOELECTRIC_TOWER"}, {16, "POD_ARRAY"},
  {32, "MATRIX_1"}, {64, "MATRIX_2"}, {96, "MATRIX_3_5"}, {160, "MATRIX_6"}
}

local function machine(playerID)
  local config = PlayerConfigurations[playerID]
  if config and config:GetCivilizationTypeName() == CIV then return Players[playerID] end
end

local function notify(player, key, value, plot)
  if player:IsHuman() then
    NotificationManager.SendNotification(player:GetID(), NotificationTypes.USER_DEFINED_1, {
      Message = Locale.Lookup("LOC_CIVILIZATION_SGA_MACHINES_NAME"),
      Summary = Locale.Lookup(key, value),
      Icon = "ICON_CIVILIZATION_SGA_MACHINES",
      AlwaysUnique = true,
      LocationX = plot and plot:GetX() or nil,
      LocationY = plot and plot:GetY() or nil
    })
  end
end

local function set(object, key, amount)
  if (object:GetProperty(key) or 0) ~= amount then object:SetProperty(key, amount) end
end

local function combat(unit)
  local info = GameInfo.Units[unit:GetType()]
  return info and (info.Combat > 0 or info.RangedCombat > 0 or info.Bombard > 0)
end

-- Store the eight flags in the capital. The trait checks ownership empire-wide.
local learningBits = {}
for _, value in ipairs({128, 64, 32, 16, 8, 4, 2, 1}) do
  local row = GameInfo.Buildings["BUILDING_SGA_MACHINES_AW_" .. value]
  if row then learningBits[#learningBits+1] = {value=value, index=row.Index} end
end
if #learningBits ~= 8 then print("[SGA_MACHINES_AW_] Missing Adaptive Warfare database rows") end

local function writeLearning(city, target)
  local buildings = city:GetBuildings()
  local actual, changed = 0, false
  -- Remove outgoing bits first so a carry never briefly exceeds the cap.
  for _, bit in ipairs(learningBits) do
    if buildings:HasBuilding(bit.index) and math.floor(target / bit.value) % 2 == 0 then
      buildings:RemoveBuilding(bit.index)
      changed = true
    end
  end
  for _, bit in ipairs(learningBits) do
    if math.floor(target / bit.value) % 2 == 1 and not buildings:HasBuilding(bit.index) then
      city:GetBuildQueue():CreateBuilding(bit.index,city:GetX(),city:GetY())
      changed = true
    end
    if buildings:HasBuilding(bit.index) then actual = actual + bit.value end
  end
  if changed or actual ~= target then
    print("[SGA_MACHINES_AW_]",Game.GetCurrentGameTurn(),city:GetOwner(),city:GetID(),"target",target,"markers",actual)
  end
end

local function syncLearning(player, reconcile)
  if not player then return end
  local cities = player:GetCities()
  local capital = cities:GetCapitalCity()
  if reconcile then
    for _, city in cities:Members() do
      if not capital or city:GetID() ~= capital:GetID() then writeLearning(city,0) end
    end
  end
  if capital then writeLearning(capital,player:GetProperty(LEARNING_COUNT) or 0) end
end

-- Reconcile after ownership changes, once the engine has reassigned capitals.
local learningDirty = false
local function invalidateLearning() learningDirty = true end
if Events.CityTransfered then Events.CityTransfered.Add(invalidateLearning) end
if Events.CapitalCityChanged then Events.CapitalCityChanged.Add(invalidateLearning) end
if GameEvents and GameEvents.CityConquered then GameEvents.CityConquered.Add(invalidateLearning) end
Events.GameCoreEventPublishComplete.Add(function()
  if not learningDirty then return end
  learningDirty = false
  for _, p in ipairs(PlayerManager.GetAliveMajors()) do
    if machine(p:GetID()) then syncLearning(p,true) end
  end
end)

local function notifyLearning(player, key, bonus)
  if not player:IsHuman() or not NotificationManager or not Locale then return end
  NotificationManager.SendNotification(player:GetID(), LEARNING_NOTIFICATION, {
    Message = Locale.Lookup("LOC_SGA_MACHINES_LEARNING_TITLE"),
    Summary = Locale.Lookup(key, bonus, LEARNING_INTERVAL),
    Icon = "ICON_NOTIFICATION_SGA_MACHINES_LEARNING_PROTOCOL",
    AlwaysUnique = true
  })
end

local function syncFormations(player, removedID)
  local units, sentinels, diggers = {}, {}, {}
  for _, unit in player:GetUnits():Members() do
    if unit:GetID() ~= removedID and combat(unit) then
      local plot = Map.GetPlot(unit:GetX(), unit:GetY())
      if plot then
        table.insert(units, unit)
        local markers = unit:GetType() == sentinel and sentinels or unit:GetType() == digger and diggers
        if markers then markers[plot:GetIndex()] = true end
      end
    end
  end
  for _, unit in ipairs(units) do
    local adjacentSentinels, adjacentDiggers = 0, 0
    for direction = 0, 5 do
      local plot = Map.GetAdjacentPlot(unit:GetX(), unit:GetY(), direction)
      if plot then
        local index = plot:GetIndex()
        if sentinels[index] then adjacentSentinels = adjacentSentinels + 1 end
        if diggers[index] then adjacentDiggers = adjacentDiggers + 1 end
      end
    end
    local bonus = 8 * adjacentDiggers
    if unit:GetType() == sentinel then bonus = bonus + 4 * adjacentSentinels end
    set(unit, FORMATION, bonus)
  end
end

local function unitMoved(playerID)
  local player = machine(playerID)
  if player then syncFormations(player) end
end

local function unitRemoved(playerID, unitID)
  local player = machine(playerID)
  if player then syncFormations(player, unitID) end
end

local function unitAdded(playerID)
  local player = machine(playerID)
  if player then
    syncFormations(player)
  end
end

local function unitKilled(killedPlayerID)
  local player = machine(killedPlayerID)
  if not player then return end
  local current = player:GetProperty(LEARNING_COUNT) or 0
  if current == LEARNING_CAP then return end
  player:SetProperty(LAST_LEARNING_GAIN, Game.GetCurrentGameTurn())
  local bonus = LearningAfterLoss(current)
  set(player, LEARNING_COUNT, bonus)
  syncLearning(player)
  notifyLearning(player, "LOC_SGA_MACHINES_LEARNING_GAIN", bonus)
end

local function decayLearning(playerID)
  local player = machine(playerID)
  if not player then return end
  local bonus = player:GetProperty(LEARNING_COUNT) or 0
  if bonus <= 0 then syncLearning(player) return end
  local turn = Game.GetCurrentGameTurn()
  local lastGain = player:GetProperty(LAST_LEARNING_GAIN) or turn
  local lastDecay = player:GetProperty(LAST_LEARNING_DECAY) or -9999
  if turn - lastGain >= LEARNING_INTERVAL and turn - lastDecay >= LEARNING_INTERVAL then
    bonus = bonus - math.ceil(bonus / LEARNING_DECAY_DIVISOR)
    set(player, LEARNING_COUNT, bonus)
    player:SetProperty(LAST_LEARNING_DECAY, turn)
    notifyLearning(player, "LOC_SGA_MACHINES_ADAPTATION_DECAY", bonus)
  end
  syncLearning(player)
end

-- Unlock once per empire, even before either district exists. The database enforces district membership and the preceding tier separately in each city.
local function unlockFarm(player)
  local total = player:GetProperty(PROCESSED) or 0
  for _, tier in ipairs(tiers) do
    local required, name = tier[1], tier[2]
    if total < required then break end
    local function grant(suffix)
      local granted = "SGA_MACHINES_NETWORK_GRANTED_" .. name .. suffix
      if player:GetProperty(granted) then return end
      player:AttachModifierByID("SGA_MACHINES_FARM_ENABLE_" .. required .. suffix)
      player:SetProperty(granted, true)
      print("Machines: unlocked " .. name .. suffix .. " at " .. total .. " population")
    end
    grant("")
    if required <= 16 then
      grant("_2")
      grant("_3")
      grant("_4")
      grant("_5")
    end
  end
end

local function observePopulation(playerID, cityID)
  local player = Players[playerID]
  local city = player and player:GetCities():FindID(cityID)
  if not city then return end
  local plot = Map.GetPlot(city:GetX(), city:GetY())
  if not plot then return end
  local previousOwner = plot:GetProperty("SGA_MACHINES_POPULATION_SAMPLE_OWNER")
  if previousOwner and previousOwner ~= playerID then
    plot:SetProperty("SGA_MACHINES_PREVIOUS_OWNER", previousOwner)
    plot:SetProperty("SGA_MACHINES_PREVIOUS_POPULATION", plot:GetProperty("SGA_MACHINES_POPULATION_SAMPLE_VALUE"))
  end
  local sample = {owner = playerID, population = city:GetPopulation()}
  populationByPlot[plot:GetIndex()] = sample
  plot:SetProperty("SGA_MACHINES_POPULATION_SAMPLE_OWNER", sample.owner)
  plot:SetProperty("SGA_MACHINES_POPULATION_SAMPLE_VALUE", sample.population)
end

local function creditConquest(player, oldOwner, plot, city)
  if not plot or plot:GetProperty(ALREADY_PROCESSED) then return end
  local cached = populationByPlot[plot:GetIndex()]
  local amount = cached and cached.owner == oldOwner and cached.population or nil
  if not amount and plot:GetProperty("SGA_MACHINES_POPULATION_SAMPLE_OWNER") == oldOwner then
    amount = plot:GetProperty("SGA_MACHINES_POPULATION_SAMPLE_VALUE")
  end
  if not amount and plot:GetProperty("SGA_MACHINES_PREVIOUS_OWNER") == oldOwner then
    amount = plot:GetProperty("SGA_MACHINES_PREVIOUS_POPULATION")
  end
  amount = amount or (city and city:GetPopulation())
  if not amount or amount < 1 then return end
  local total = (player:GetProperty(PROCESSED) or 0) + amount
  plot:SetProperty(ALREADY_PROCESSED, true)
  player:SetProperty(PROCESSED, total)
  print("Machines Farm: credited " .. amount .. " population from " ..
        plot:GetX() .. "," .. plot:GetY() .. "; total " .. total)
  unlockFarm(player)
  notify(player, "LOC_SGA_MACHINES_FARM_PROGRESS", total, plot)
end

local function cityConquered(newOwner, oldOwner, cityID, x, y)
  local player = machine(newOwner)
  if not player or newOwner == oldOwner then return end
  creditConquest(player, oldOwner, Map.GetPlot(x, y), Cities.GetCityInPlot(x, y))
end

local function recoverConquest(player, city)
  local plot = Map.GetPlot(city:GetX(), city:GetY())
  if not plot or plot:GetProperty(ALREADY_PROCESSED) then return end
  local playerID = player:GetID()
  local oldOwner = plot:GetProperty("SGA_MACHINES_POPULATION_SAMPLE_OWNER")
  if oldOwner == nil or oldOwner == playerID then
    oldOwner = plot:GetProperty("SGA_MACHINES_PREVIOUS_OWNER")
  end
  if oldOwner == nil or oldOwner == playerID then return end
  -- Transfers can also be peaceful. Only use this fallback during an active war.
  if player:GetDiplomacy():IsAtWarWith(oldOwner) then
    creditConquest(player, oldOwner, plot, city)
  end
end

local function cityTransferred(playerID, cityID)
  local player = machine(playerID)
  if not player then return end
  local city = player:GetCities():FindID(cityID)
  if city then recoverConquest(player, city) end
end

local function updateVersatran(player)
  local capital = player:GetCities():GetCapitalCity()
  if not capital then return end
  for _, city in player:GetCities():Members() do
    if city:GetID() ~= capital:GetID() then
      set(city, EXPORT_GOLD, 0)
      set(city, IMPORT_PRODUCTION, 0)
    end
  end
  local resources = player:GetResources()
  if machine(player:GetID()) then
    local inventory = resources:GetResourceAmount(versatran) or 0
    local shortage = math.max(0, VERSATRAN_SUPPLY - inventory)
    local abroad = 0
    if shortage > 0 then
      for _, buyer in ipairs(PlayerManager.GetAliveMajors()) do
        if not machine(buyer:GetID()) then
          abroad = abroad + (buyer:GetResources():GetResourceAmount(versatran) or 0)
        end
      end
    end
    set(capital, EXPORT_GOLD, math.min(shortage, abroad) * GOLD_PERCENT_PER_EXPORT)
    set(capital, IMPORT_PRODUCTION, 0)
  else
    set(capital, EXPORT_GOLD, 0)
    set(capital, IMPORT_PRODUCTION, (resources:GetResourceAmount(versatran) or 0) > 0 and PRODUCTION_PERCENT_WITH_IMPORT or 0)
  end
end

local function turnActivated(playerID, firstTime)
  if firstTime == false then return end
  local player = Players[playerID]
  if not player or not player:IsAlive() then return end
  local isMachine = machine(playerID) ~= nil
  for _, city in player:GetCities():Members() do
    if isMachine then recoverConquest(player, city) end
    observePopulation(playerID, city:GetID())
  end
  if not isMachine then
    updateVersatran(player)
    return
  end

  unlockFarm(player)
  syncFormations(player)
  updateVersatran(player)
end

local function onCityProductionCompleted(playerID)
  local player = machine(playerID)
  if player then unlockFarm(player) end
end

-- Clamp saves from before the cap, preserving the original decay timer.
for _, player in ipairs(PlayerManager.GetAliveMajors()) do
  if machine(player:GetID()) then
    if (player:GetProperty(LEARNING_COUNT) or 0) > LEARNING_CAP then
      set(player, LEARNING_COUNT, LEARNING_CAP)
    end
    syncLearning(player,true)
  end
end

Events.UnitKilledInCombat.Add(unitKilled)
Events.UnitAddedToMap.Add(unitAdded)
Events.UnitRemovedFromMap.Add(unitRemoved)
Events.UnitMoveComplete.Add(unitMoved)
Events.PlayerTurnActivated.Add(decayLearning)
Events.PlayerTurnActivated.Add(turnActivated)
Events.CityPopulationChanged.Add(observePopulation)
if Events.CityProductionCompleted then Events.CityProductionCompleted.Add(onCityProductionCompleted) end
if GameEvents and GameEvents.CityConquered then GameEvents.CityConquered.Add(cityConquered) end
if Events.CityTransfered then Events.CityTransfered.Add(cityTransferred) end
if Events.CityAddedToMap then Events.CityAddedToMap.Add(cityTransferred) end
print("Machines Farm: conquest and tier tracking initialized")

-- Request that the AI keep captured cities in single-player games.
do
local function requestKeep(owner, id, x, y)
  if not (CityManager and CityManager.CanStartCommand and CityManager.RequestCommand
          and CityDestroyDirectives and CityDestroyDirectives.KEEP ~= nil
          and CityCommandTypes and CityCommandTypes.DESTROY ~= nil
          and UnitOperationTypes and UnitOperationTypes.PARAM_FLAGS ~= nil) then return "unavailable" end
  local player, config = Players[owner], PlayerConfigurations[owner]
  if not player or player:IsHuman() or not config or config:GetCivilizationTypeName() ~= "CIVILIZATION_SGA_MACHINES" then return "skipped" end
  local city = Cities.GetCityInPlot(x,y)
  if not city then return "no city" end
  if city:GetOwner() ~= owner then return "waiting for owner " .. city:GetOwner() end
  -- The conquest ID can belong to the previous owner. Always use the live city on this tile.
  local liveID = city:GetID()
  -- Firaxis RazeCity.lua onbutton3. Destroy is the shared decision command.
  local params = {[UnitOperationTypes.PARAM_FLAGS] = CityDestroyDirectives.KEEP}
  if not CityManager.CanStartCommand(city, CityCommandTypes.DESTROY, params) then return "rejected liveID=" .. liveID end
  local result = CityManager.RequestCommand(city, CityCommandTypes.DESTROY, params)
  return result == false and "request refused" or ("requested liveID=" .. liveID)
end

local function captured(owner, previous, id, x, y)
  if owner == previous or not Players[owner] or Players[owner]:IsHuman() then return end
  local config = PlayerConfigurations[owner]
  if not config or config:GetCivilizationTypeName() ~= "CIVILIZATION_SGA_MACHINES" then return end
  if GameConfiguration.IsAnyMultiplayer() then return end
  local turn = Game.GetCurrentGameTurn()
  local key = table.concat({owner,x,y}, "/")
  local ok,result = pcall(requestKeep,owner,id,x,y)
  local source = "gameplay"
  if (not ok or result == "unavailable" or result == "no city" or result:match("^waiting") or result:match("^rejected") or result == "request refused") and ExposedMembers and ExposedMembers.SGA_OP_Keep_Machines then
    source = "UI"
    ok,result = pcall(ExposedMembers.SGA_OP_Keep_Machines,owner,id,x,y)
  end
  print("[OP Keep Machines]", turn, key, "eventID=" .. tostring(id), source, tostring(result))
end
-- Attempt to keep the city first. Defer refounding until removal callbacks finish.
local queueKey = "SGA_OP_RESETTLE_Machines_V1"
local rebuildBusy = false
local function eligible(owner)
  local player, cfg = Players[owner], PlayerConfigurations[owner]
  return player and cfg and cfg:GetCivilizationTypeName() == "CIVILIZATION_SGA_MACHINES"
    and player:IsAlive() and not player:IsHuman()
end
local function cityRazing(city)
  if not city then return false end
  local ok, value = pcall(function() return city:IsRazing() end)
  if ok then return value and true or false end
  ok, value = pcall(function() return city:GetRazingTurns() end)
  if ok then return (tonumber(value) or 0) > 0 end
  return nil
end
local function cityAt(x, y)
  local city = Cities.GetCityInPlot(x, y)
  if city then return city end
  if CityManager and CityManager.GetCityAt then return CityManager.GetCityAt(x, y) end
  return nil
end
local function snapshotPlots(city)
  local plots, seen = {}, {}
  local function add(plot)
    if type(plot) == "number" then plot = Map.GetPlotByIndex(plot) end
    if not plot then return end
    local idx = plot:GetIndex()
    if seen[idx] then return end
    seen[idx] = true
    plots[#plots + 1] = idx
  end
  if city and city.GetOwnedPlots then
    for _, plot in pairs(city:GetOwnedPlots()) do add(plot) end
  end
  if city and Map.GetCityPlots then
    local ok, purchased = pcall(function() return Map.GetCityPlots():GetPurchasedPlots(city) end)
    if ok and purchased then
      for _, idx in ipairs(purchased) do add(idx) end
    end
  end
  return plots
end
local function plotCityManager()
  if WorldBuilder and WorldBuilder.CityManager then return WorldBuilder.CityManager() end
  if ExposedMembers and ExposedMembers.CityManager then return ExposedMembers.CityManager() end
  return nil
end
local function restorePlots(city, plotIndexes)
  local restored, skipped = 0, 0
  if not city or not plotIndexes then return restored, skipped end
  local manager = plotCityManager()
  for _, idx in ipairs(plotIndexes) do
    local plot = Map.GetPlotByIndex(idx)
    if not plot then
      skipped = skipped + 1
    else
      local other = cityAt(plot:GetX(), plot:GetY())
      if plot:GetX() == city:GetX() and plot:GetY() == city:GetY() then
        restored = restored + 1
      elseif other and (other:GetOwner() ~= city:GetOwner() or other:GetID() ~= city:GetID()) then
        skipped = skipped + 1
      else
        local assigned = false
        if manager and manager.SetPlotOwner then
          local owning = Cities.GetPlotPurchaseCity and Cities.GetPlotPurchaseCity(plot)
          local owningID = owning and owning.GetID and owning:GetID() or owning
          if plot:GetOwner() ~= -1 and (plot:GetOwner() ~= city:GetOwner() or owningID ~= city:GetID()) then
            pcall(function() manager:SetPlotOwner(plot, false) end)
          end
          assigned = pcall(function() manager:SetPlotOwner(plot, city) end)
            and plot:GetOwner() == city:GetOwner()
        end
        if not assigned and plot.SetOwner then
          pcall(function() plot:SetOwner(city:GetOwner(), city:GetID(), true, true) end)
          assigned = plot:GetOwner() == city:GetOwner()
        end
        if assigned then restored = restored + 1 else skipped = skipped + 1 end
      end
    end
  end
  return restored, skipped
end
local function onCapture(owner, previous, id, x, y)
  if GameConfiguration.IsAnyMultiplayer() or owner == previous or not x or not y then return end
  local plot = Map.GetPlot(x,y)
  if not plot then return end
  local sites = Game:GetProperty(queueKey) or {}
  local key = tostring(plot:GetIndex())
  -- A subsequent conquest by anyone supersedes the earlier claim.
  if not eligible(owner) then
    if sites[key] then sites[key] = nil; Game:SetProperty(queueKey, sites) end
    return
  end
  local turn = Game.GetCurrentGameTurn()
  if sites[key] and sites[key].owner == owner and sites[key].turn == turn then return end
  local city = cityAt(x, y)
  local plots = snapshotPlots(city)
  sites[key] = {owner=owner, x=x, y=y, turn=turn, plots=plots}
  Game:SetProperty(queueKey, sites)
  print("[OP Resettle Machines]", turn, key, "queued", owner, x, y, "plots=" .. #plots)
  captured(owner, previous, id, x, y)
end

-- Never found a city inside a removal callback. At that point the engine can still be dismantling the old city and cancelling its trade routes.
local batchesLeft = 0
local function scheduleCheck()
  if not GameConfiguration.IsAnyMultiplayer() and next(Game:GetProperty(queueKey) or {}) then
    batchesLeft = 3
  end
end

local function resettle(p)
  local plot = Map.GetPlot(p.x, p.y)
  if not plot or plot:IsCity() or plot:IsWater() or plot:IsImpassable() then return "site unavailable" end
  for _,unit in ipairs(Units.GetUnitsInPlot(plot) or {}) do
    if unit:GetOwner() ~= p.owner then return "foreign unit" end
  end
  local cities = Players[p.owner]:GetCities()
  if not cities:IsValidFoundLocation(p.x, p.y) then return "founding blocked" end
  print("[OP Resettle Machines]", Game.GetCurrentGameTurn(), "founding", p.owner, p.x, p.y)
  cities:Create(p.x, p.y)
  local city = cityAt(p.x, p.y)
  if not city or city:GetOwner() ~= p.owner then return "creation unconfirmed" end
  local restored, skipped = restorePlots(city, p.plots)
  return "rebuilt, city=" .. city:GetID() .. " tiles=" .. restored .. " skipped=" .. skipped
end

local function checkSite(p, turn)
  if not eligible(p.owner) then return true, "ineligible" end
  local city = cityAt(p.x, p.y)
  if city then
    -- The old owner can still be visible during transfer. Keep the original snapshot intact until the AI has had a chance to make its raze decision.
    if turn <= p.turn then return false end
    if city:GetOwner() ~= p.owner then return true, "ownership changed" end
    if cityRazing(city) then return false, "razing" end
    return true, "kept"
  end
  if turn > p.turn + 1 and not p.razing then return true, "expired" end
  local result = resettle(p)
  -- A create call can complete asynchronously. Never issue a second one.
  if result == "creation unconfirmed" or result:match("^rebuilt") then return true, result end
  if turn > p.turn then return true, result end
  return false, result
end

local function processSites(reason)
  local sites = Game:GetProperty(queueKey)
  if not sites or not next(sites) then batchesLeft = 0 return end
  local turn = Game.GetCurrentGameTurn()
  local keys = {}
  for key in pairs(sites) do keys[#keys+1] = key end
  table.sort(keys)
  for _,key in ipairs(keys) do
    local p = sites[key]
    local ok, done, result = pcall(checkSite, p, turn)
    if not ok then result, done = "error " .. tostring(done), true end
    if result and result ~= "razing" and (done or reason ~= "batch" or batchesLeft == 0) then
      print("[OP Resettle Machines]", turn, p.owner, p.x, p.y, reason, result)
    end
    if done or (result == "razing" and not p.razing) then
      -- City creation can synchronously fire other scripts. Preserve any new claims.
      local live = Game:GetProperty(queueKey) or {}
      local claim = live[key]
      if claim and claim.owner == p.owner and claim.turn == p.turn then
        if done then live[key] = nil else claim.razing = true end
        Game:SetProperty(queueKey, live)
      end
    end
  end
end

local function tryRebuild(reason)
  if rebuildBusy or GameConfiguration.IsAnyMultiplayer() then return end
  if reason == "batch" then
    if batchesLeft == 0 then return end
    batchesLeft = batchesLeft - 1
  end
  rebuildBusy = true
  local ok, err = pcall(processSites, reason)
  rebuildBusy = false
  if not ok then print("[OP Resettle Machines]", reason, tostring(err)) end
end

if GameEvents and GameEvents.CityConquered then
  GameEvents.CityConquered.Add(function(...)
    local ok, err = pcall(onCapture, ...)
    if not ok then print("[OP Keep Machines]", tostring(err)) end
  end)
  if Events.CityRemovedFromMap then Events.CityRemovedFromMap.Add(scheduleCheck) end
  if Events.GameCoreEventPublishComplete then
    Events.GameCoreEventPublishComplete.Add(function() tryRebuild("batch") end)
  end
  Events.PlayerTurnDeactivated.Add(function() tryRebuild("end turn") end)
  Events.PlayerTurnActivated.Add(function() tryRebuild("turn") end)
  print("[OP Keep Machines] keep + bounded resettlement loaded")
end
end

-- Citybuilt excludes transfers and loading an existing city.
do
  local key = "SGA_MACHINES_FOUNDING_GRANTED_V1"
  local function grantFoundingUnits(id, cityID, x, y)
    local p, cfg = Players[id], PlayerConfigurations[id]
    if not p or p:IsHuman() or not cfg or cfg:GetCivilizationTypeName() ~= "CIVILIZATION_SGA_MACHINES" then return end
    local city = CityManager.GetCity(id, cityID)
    if not city and x and y then city = Cities.GetCityInPlot(x,y) end
    if not city or city:GetOwner() ~= id or city:GetProperty(key) then return end
    city:SetProperty(key, 1)
    city:AttachModifierByID("SGA_MACHINES_FOUND_SETTLER")
    city:AttachModifierByID("SGA_MACHINES_FOUND_BUILDER")
    print("[Machines founding] grants attached",Game.GetCurrentGameTurn(),id,cityID,city:GetX(),city:GetY())
  end
  GameEvents.CityBuilt.Add(grantFoundingUnits)
end

-- Repeatable Human Battery Farms. Read district instances, never just the first matching district. Rebuild from map state after loading or transfer.
do
  local farmTypes = {
    [GameInfo.Districts.DISTRICT_SGA_MACHINES_BATTERY.Index] = true,
    [GameInfo.Districts.DISTRICT_SGA_MACHINES_BATTERY_2.Index] = true,
    [GameInfo.Districts.DISTRICT_SGA_MACHINES_BATTERY_3.Index] = true,
    [GameInfo.Districts.DISTRICT_SGA_MACHINES_BATTERY_4.Index] = true,
    [GameInfo.Districts.DISTRICT_SGA_MACHINES_BATTERY_5.Index] = true,
  }
  local bits, dirty = {}, {}
  local prefix = "BUILDING_SGA_MACHINES_FARM_COUNT_"
  local n = 1
  while GameInfo.Buildings[prefix .. n] do
    bits[#bits+1] = {value=n, index=GameInfo.Buildings[prefix .. n].Index}
    n = n * 2
  end

  local function syncCity(city, count)
    local buildings = city:GetBuildings()
    local previous = 0
    for _,bit in ipairs(bits) do
      local exists = buildings:HasBuilding(bit.index)
      if exists then previous = previous + bit.value end
      local needed = math.floor(count / bit.value) % 2 == 1
      if needed and not exists then
        city:GetBuildQueue():CreateBuilding(bit.index,city:GetX(),city:GetY())
      elseif exists and not needed then
        buildings:RemoveBuilding(bit.index)
      end
    end
    if previous ~= count then
      print("Machines Farm: active",Game.GetCurrentGameTurn(),city:GetOwner(),city:GetID(),previous,count)
    end
  end

  local function sync(id)
    local player = machine(id)
    if not player or not player:IsAlive() then return end
    local counts = {}
    for _,district in player:GetDistricts():Members() do
      if farmTypes[district:GetType()] and district:IsComplete() and not district:IsPillaged() then
        local city = district:GetCity()
        if city then
          local key = city:GetID()
          counts[key] = (counts[key] or 0) + 1
        end
      end
    end
    for _,city in player:GetCities():Members() do
      syncCity(city, counts[city:GetID()] or 0)
    end
  end

  -- Defer edits until the engine has finished mutating districts.
  local function changed(id)
    if id and id >= 0 and machine(id) then dirty[id] = true end
  end
  local function transfer(id,cid)
    if not id or id < 0 then return end
    if machine(id) then changed(id) return end
    local player = Players[id]
    local city = player and player:GetCities():FindID(cid)
    if city then syncCity(city,0) end
  end
  Events.DistrictBuildProgressChanged.Add(changed)
  Events.DistrictPillaged.Add(changed)
  if Events.DistrictRemovedFromMap then Events.DistrictRemovedFromMap.Add(changed) end
  if Events.CityTransfered then Events.CityTransfered.Add(transfer) end
  Events.CityAddedToMap.Add(transfer)
  if GameEvents and GameEvents.CityConquered then
    GameEvents.CityConquered.Add(function(id,old,cid,x,y)
      changed(old)
      local city = CityManager.GetCityAt(x,y)
      if city then transfer(city:GetOwner(),city:GetID()) end
    end)
  end
  Events.GameCoreEventPublishComplete.Add(function()
    if not next(dirty) then return end
    local batch = dirty
    dirty = {}
    for id in pairs(batch) do sync(id) end
  end)
  Events.PlayerTurnActivated.Add(sync)
  for _,player in ipairs(PlayerManager.GetAliveMajors()) do changed(player:GetID()) end
end
