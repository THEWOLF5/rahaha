-- RAHE Racing Client Tablet Entry.lua (Deobfuscated)
-- Main NUI entry: Tab switching, data reception, shared/restriction data, initial load on open.
-- Integrates with server for tab data; assumes openGui from utils.

local isInitialDataLoaded = false

-- NUI: Tab opened (request data)
RegisterNUICallback("tabOpened", function(data, cb)
  TriggerServerEvent("rahe-racing:server:tabDataRequested", data.tab)
  cb("ok")
end)

-- Event: Tab data received (send to NUI)
RegisterNetEvent("rahe-racing:client:tabDataReceived")
AddEventHandler("rahe-racing:client:tabDataReceived", function(tab, data)
  SendNUIMessage({
    action = "loadTabData",
    tab = tab,
    data = data
  })
end)

-- Event: Shared data received (add race active flag, send to NUI)
RegisterNetEvent("rahe-racing:client:sharedDataReceived")
AddEventHandler("rahe-racing:client:sharedDataReceived", function(sharedData)
  sharedData.isRaceActive = playerRaceStatus.raceId ~= 0
  SendNUIMessage({
    action = "loadSharedData",
    data = sharedData
  })
end)

-- Event: Restriction data received (send to NUI)
RegisterNetEvent("rahe-racing:client:restrictionDataReceived")
AddEventHandler("rahe-racing:client:restrictionDataReceived", function(restrictionData)
  SendNUIMessage({
    action = "loadRestrictionData",
    data = restrictionData
  })
end)

-- Open tablet (GUI + initial data request)
function openTablet()
  openGui()  -- From utils
  if not isInitialDataLoaded then
    TriggerServerEvent("rahe-racing:server:loadInitialData")
    isInitialDataLoaded = true
  end
end