-- Use the stock encampment banner for both machine districts.
local farm = GameInfo.Districts["DISTRICT_SGA_MACHINES_BATTERY"]
local matrix = GameInfo.Districts["DISTRICT_SGA_MACHINES_MATRIX"]
local addMiniBanner = AddMiniBannerToMap
local createEncampmentBanner = CityBanner.CreateEncampmentBanner
local updateEncampmentBanner = CityBanner.UpdateEncampmentBanner

local function isMachineDistrict(district)
  return district and (district:GetType() == farm.Index or district:GetType() == GameInfo.Districts.DISTRICT_SGA_MACHINES_BATTERY_2.Index or district:GetType() == GameInfo.Districts.DISTRICT_SGA_MACHINES_BATTERY_3.Index or district:GetType() == GameInfo.Districts.DISTRICT_SGA_MACHINES_BATTERY_4.Index or district:GetType() == GameInfo.Districts.DISTRICT_SGA_MACHINES_BATTERY_5.Index or district:GetType() == matrix.Index)
end

function AddMiniBannerToMap(playerID, cityID, districtID, style)
  local player = Players[playerID]
  local district = player and player:GetDistricts():FindID(districtID)
  if isMachineDistrict(district) and district:IsComplete() then
    style = BANNERTYPE_ENCAMPMENT
  end
  return addMiniBanner(playerID, cityID, districtID, style)
end

function CityBanner:CreateEncampmentBanner(...)
  createEncampmentBanner(self, ...)
  if isMachineDistrict(self:GetDistrict()) then
    self.m_Instance.EncampmentFontIcon:SetText(self:GetDistrict():GetType() == matrix.Index and "[ICON_DISTRICT_SGA_MACHINES_MATRIX]" or "[ICON_DISTRICT_SGA_MACHINES_BATTERY]")
  end
end

function CityBanner:UpdateEncampmentBanner(...)
  updateEncampmentBanner(self, ...)
  local district = self:GetDistrict()
  if isMachineDistrict(district) then
    local maxHP = district:GetMaxDamage(DefenseTypes.DISTRICT_GARRISON)
    if maxHP > 0 then
      local hp = maxHP - district:GetDamage(DefenseTypes.DISTRICT_GARRISON)
      self.m_Instance.CityHealthBar:SetHide(false)
      self.m_Instance.CityHealthBar:SetPercent(hp / maxHP)
    end
  end
end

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

-- UI may still be looking at the previous owner during cityconquered.
-- Recheck after transfer events and up to three batches of game events this turn.
local waiting = {}
local function queueKeep(owner,id,x,y)
  if GameConfiguration.IsAnyMultiplayer() then return "skipped" end
  local result = requestKeep(owner,id,x,y)
  if result == "no city" or result:match("^waiting") or result:match("^rejected") then
    waiting[table.concat({owner,x,y},"/")] = {owner=owner,id=id,x=x,y=y,turn=Game.GetCurrentGameTurn(),batches=0}
  end
  return result
end
local function retry(batch)
  if not next(waiting) then return end
  for key,p in pairs(waiting) do
    if Game.GetCurrentGameTurn() ~= p.turn or GameConfiguration.IsAnyMultiplayer() then
      waiting[key]=nil
    elseif not p.busy then
      p.busy=true
      if batch then p.batches=p.batches+1 end
      local ok,result=pcall(requestKeep,p.owner,p.id,p.x,p.y)
      if not ok or p.batches>=3 or result:match("^requested") or result=="skipped" or result=="request refused" then
        waiting[key]=nil
        print("[OP Keep Machines]",p.turn,key,"UI retry",tostring(result))
      end
      p.busy=false
    end
  end
end
if ExposedMembers then
  ExposedMembers.SGA_OP_Keep_Machines = queueKeep
  local function transfer() retry(false) end
  if Events.CityTransfered then Events.CityTransfered.Add(transfer) end
  Events.CityAddedToMap.Add(transfer)
  Events.CityOccupationChanged.Add(transfer)
  Events.GameCoreEventPublishComplete.Add(function() retry(true) end)
end

end
