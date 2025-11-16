-- RAHE Racing Client Tracks Tab NUI.lua (Deobfuscated)
-- NUI callbacks for tracks tab: Filter switch, search, delete, location set, preview, info load.
-- Handles server triggers and client events for track management/preview.

-- NUI: Switch tracks tab (all vs. user)
RegisterNUICallback("tracksTabSwitch", function(data, cb)
  TriggerServerEvent("rahe-racing:server:filteredTracksRequested", data.status)
  cb("ok")
end)

-- NUI: Search tracks
RegisterNUICallback("searchTrack", function(data, cb)
  TriggerServerEvent("rahe-racing:server:trackSearchSubmitted", data.text, data.allTracks)
  cb("ok")
end)

-- NUI: Delete track
RegisterNUICallback("deleteTrack", function(data, cb)
  TriggerServerEvent("rahe-racing:server:trackDeletionRequested", data.trackId)
  cb("ok")
end)

-- NUI: Set track location (start?)
RegisterNUICallback("setTrackLocation", function(data, cb)
  TriggerServerEvent("rahe-racing:server:setTrackLocation", data.trackId)
  cb("ok")
end)

-- NUI: Preview track
RegisterNUICallback("previewTrack", function(data, cb)
  TriggerServerEvent("rahe-racing:server:previewTrack", data.trackId)
  cb("ok")
end)

-- NUI: Load track info
RegisterNUICallback("loadTrackInfo", function(data, cb)
  TriggerServerEvent("rahe-racing:server:loadTrackInfo", data.trackId)
  cb("ok")
end)

-- Event: Track info loaded (send to NUI)
RegisterNetEvent("rahe-racing:client:trackInfoLoaded")
AddEventHandler("rahe-racing:client:trackInfoLoaded", function(data)
  SendNUIMessage({
    action = "loadTrackInfo",
    data = data
  })
end)

-- Event: Set track start location (waypoint)
RegisterNetEvent("rahe-racing:client:setTrackStartLocation")
AddEventHandler("rahe-racing:client:setTrackStartLocation", function(coords)
  SetNewWaypoint(coords.x, coords.y)
end)

-- Event: Preview track (blips for checkpoints, 20s display)
RegisterNetEvent("rahe-racing:client:setTrackPreview")
AddEventHandler("rahe-racing:client:setTrackPreview", function(checkpoints)
  local blips = {}
  for i, cp in ipairs(checkpoints) do
    local blip = AddBlipForCoord(cp.coords.x, cp.coords.y, cp.coords.z)
    if i == 1 then
      -- Start
      SetBlipSprite(blip, 38)
      SetBlipColour(blip, 43)
      BeginTextCommandSetBlipName("STRING")
      AddTextComponentSubstringPlayerName(clConfig.translations.TEXT_TRACK_PREVIEW_RACE_START)
      EndTextCommandSetBlipName(blip)
    elseif i == #checkpoints then
      -- Finish
      SetBlipSprite(blip, 38)
      SetBlipColour(blip, 6)
      BeginTextCommandSetBlipName("STRING")
      AddTextComponentSubstringPlayerName(clConfig.translations.TEXT_TRACK_PREVIEW_RACE_FINISH)
      EndTextCommandSetBlipName(blip)
    else
      -- Checkpoint
      SetBlipColour(blip, clConfig.checkpointBlipColor)
      ShowNumberOnBlip(blip, i)
    end
    SetBlipAsShortRange(blip, true)
    table.insert(blips, blip)
  end

  Wait(20000)  -- 20 seconds
  for _, blip in ipairs(blips) do
    RemoveBlip(blip)
  end
end)