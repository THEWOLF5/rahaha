-- RAHE Racing Client Track Creation.lua (Deobfuscated)
-- This module handles track creation: placing checkpoints/objects, rendering previews, NUI integration.
-- Assumes globals like playerRaceStatus, activeRaces, clConfig, playerPosition, playerPed from main client.

local spawnedRaceObjects = {}  -- { id, object }
local isCreatingTrack = false
local checkpoints = {}  -- Track checkpoints { coords, blip }
local trackObjects = {}  -- Placed objects { hash, coords, rotation, objectId }
local attachedPreviewObjects = {}  -- Temporary attached objects for preview
local currentObjectIndex = 1
local objectDistance = 5.0
local objectRotation = 0.0

-- Thread: Manage race objects based on player state (create/delete every 2.5s)
CreateThread(function()
  while true do
    local state = playerRaceStatus.state
    if state == PLAYER_STATE_JOINED or state == PLAYER_STATE_RACING then
      createActiveRaceObjects()
    else
      deleteActiveRaceObjects()
    end
    Wait(2500)
  end
end)

-- Create objects from active race track data
function createActiveRaceObjects()
  CreateThread(function()
    local race = activeRaces[playerRaceStatus.raceId]
    if not race or not race.info or not race.info.track or not race.info.track.objects then return end

    local objects = json.decode(race.info.track.objects)
    if not objects or next(objects) == nil then return end

    for objectId, objectData in ipairs(objects) do
      local coords = vector3(objectData.coords.x, objectData.coords.y, objectData.coords.z)
      local dist = #(playerPosition - coords)
      local spawnedIndex = getSpawnedObjectIndex(objectId)

      if dist > clConfig.objectRenderDistance and spawnedIndex then
        -- Delete far object
        DeleteObject(spawnedRaceObjects[spawnedIndex].object)
        table.remove(spawnedRaceObjects, spawnedIndex)
      elseif dist < clConfig.objectRenderDistance and not spawnedIndex then
        -- Spawn nearby object
        local objHash = GetHashKey(objectData.hash)
        local obj = CreateObject(objHash, coords.x, coords.y, coords.z, false, false, false)
        PlaceObjectOnGroundProperly(obj)
        SetEntityRotation(obj, objectData.rotation.x, objectData.rotation.y, objectData.rotation.z)

        table.insert(spawnedRaceObjects, { id = objectId, object = obj })
      end
    end
  end)
end

-- Get index of spawned object by ID
function getSpawnedObjectIndex(id)
  for i, spawned in ipairs(spawnedRaceObjects) do
    if spawned.id == id then return i end
  end
  return false
end

-- Delete all spawned race objects
function deleteActiveRaceObjects()
  CreateThread(function()
    if next(spawnedRaceObjects) == nil then return end
    Wait(2500)  -- Delay to avoid spam

    for _, spawned in ipairs(spawnedRaceObjects) do
      DeleteObject(spawned.object)
    end
    spawnedRaceObjects = {}
  end)
end

-- NUI: Toggle track recording
RegisterNUICallback("toggleTrackRecording", function(data, cb)
  if data.status then
    startTrackCreation()
  else
    pauseTrackCreation()
  end
  cb("ok")
end)

-- NUI: Pause recording
RegisterNUICallback("pauseTrackRecording", function(_, cb)
  pauseTrackCreation()
  cb("ok")
end)

-- NUI: Finish recording (validate and send to server)
RegisterNUICallback("finishTrackRecording", function(data, cb)
  if not checkpoints or #checkpoints < 3 then
    sendNuiNotification(NOTIFICATION_TYPE_ERROR, clConfig.translations.NOTIFICATION_TABLET_ERROR_TRACK_POINTS)
    return
  end

  local name = data.trackName
  if name and (#name < 5 or #name > 40) then
    sendNuiNotification(NOTIFICATION_TYPE_ERROR, clConfig.translations.NOTIFICATION_TABLET_ERROR_TRACK_NAME_LENGTH)
    return
  end

  local desc = data.trackDescription
  if desc and (#desc < 10 or #desc > 50) then
    sendNuiNotification(NOTIFICATION_TYPE_ERROR, clConfig.translations.NOTIFICATION_TABLET_ERROR_TRACK_DESC_LENGTH)
    return
  end

  local trackType = data.trackType
  if not trackType or (#trackType < 1 or (trackType ~= "SPRINT" and trackType ~= "CIRCUIT")) then
    sendNuiNotification(NOTIFICATION_TYPE_ERROR, clConfig.translations.NOTIFICATION_TABLET_ERROR_TYPE_MISSING)
    return
  end

  sendNuiNotification(NOTIFICATION_TYPE_INFO, string.format(clConfig.translations.NOTIFICATION_TABLET_INFO_TRACK_CREATED, data.trackName))
  TriggerServerEvent("rahe-racing:server:finishTrackRecording", checkpoints, trackObjects, data.trackName, data.trackDescription, data.trackType)
  stopTrackCreation()
  cb("ok")
end)

-- NUI: Delete created track
RegisterNUICallback("deleteCreatedTrack", function(_, cb)
  deleteCreatedTrack()
  cb("ok")
end)

-- Start track creation mode
function startTrackCreation()
  isCreatingTrack = true
  startCheckpointPlacementThread()
  startObjectPlacementThread()
  startCheckpointDisplayThread()

  if checkpoints and next(checkpoints) then
    for i, cp in ipairs(checkpoints) do
      local blip = AddBlipForCoord(cp.coords.x, cp.coords.y, cp.coords.z)
      cp.blip = blip
      SetBlipColour(blip, clConfig.checkpointBlipColor)
      SetBlipAsShortRange(blip, true)
    end
  end

  SendNUIMessage({ action = "showTrackCreationHelper" })
end

-- Stop track creation
function stopTrackCreation()
  isCreatingTrack = false
  deleteCreatedTrack()
  updateTrackCreationInfo()
  SendNUIMessage({ action = "hideTrackCreationHelper" })
end

-- Pause track creation (clear previews)
function pauseTrackCreation()
  isCreatingTrack = false
  deleteAttachedObjects()
  for _, cp in ipairs(checkpoints) do
    RemoveBlip(cp.blip)
    cp.blip = nil
  end
  SendNUIMessage({ action = "hideTrackCreationHelper" })
end

-- Delete entire created track
function deleteCreatedTrack()
  deleteAttachedObjects()
  for _, obj in ipairs(trackObjects) do
    DeleteObject(obj.objectId)
  end
  for _, cp in ipairs(checkpoints) do
    RemoveBlip(cp.blip)
  end
  checkpoints = {}
  attachedPreviewObjects = {}
  trackObjects = {}
  updateTrackCreationInfo()
end

-- Thread: Place checkpoints
function startCheckpointPlacementThread()
  CreateThread(function()
    while isCreatingTrack do
      if not IsControlPressed(0, clConfig.objectPlacingFirstKey) then
        if IsControlJustPressed(0, clConfig.pointPlacingKey) then
          local ped = PlayerPedId()
          if IsPedInAnyVehicle(ped, false) then
            local coords = GetEntityCoords(ped)
            local cp = { coords = coords }
            local blip = AddBlipForCoord(coords.x, coords.y, coords.z)
            cp.blip = blip
            SetBlipColour(blip, clConfig.checkpointBlipColor)
            SetBlipAsShortRange(blip, true)
            table.insert(checkpoints, cp)
            updateTrackCreationInfo()
          end
        end
      else
        if IsControlJustPressed(0, clConfig.pointAndObjectDeletingKey) then
          deleteNearestPointOrObject()
          updateTrackCreationInfo()
        end
      end
      Wait(0)
    end
  end)
end

-- Thread: Place objects
function startObjectPlacementThread()
  createAttachedObjects()
  CreateThread(function()
    while isCreatingTrack do
      if IsControlPressed(0, clConfig.objectPlacingFirstKey) then
        if IsControlJustPressed(0, clConfig.pointPlacingKey) then
          local ped = PlayerPedId()
          if IsPedInAnyVehicle(ped, false) then
            for _, attachedObj in ipairs(attachedPreviewObjects) do
              local coords = GetEntityCoords(attachedObj)
              local rotation = GetEntityRotation(attachedObj)
              local objHash = GetHashKey(getActivePlacingObject())
              local obj = CreateObject(objHash, coords.x, coords.y, coords.z, false, false, false)
              PlaceObjectOnGroundProperly(obj)
              SetEntityRotation(obj, rotation.x, rotation.y, rotation.z)

              table.insert(trackObjects, {
                hash = getActivePlacingObject(),
                coords = coords,
                rotation = rotation,
                objectId = obj
              })
              updateTrackCreationInfo()
            end
          end
        end
      else
        -- Adjust distance
        if IsControlJustPressed(0, clConfig.objectDistanceIncreaseKey) then
          if IsPedInAnyVehicle(PlayerPedId(), false) then
            objectDistance = objectDistance + 1.0
            createAttachedObjects()
          end
        elseif IsControlJustPressed(0, clConfig.objectDistanceDecreaseKey) then
          if IsPedInAnyVehicle(PlayerPedId(), false) then
            objectDistance = objectDistance - 1.0
            if objectDistance < 1.0 then objectDistance = 1.0 end
            createAttachedObjects()
          end
        -- Adjust rotation
        elseif IsControlJustPressed(0, clConfig.objectRotationSecondKey) then
          if IsPedInAnyVehicle(PlayerPedId(), false) then
            objectRotation = objectRotation - 15.0
            createAttachedObjects()
          end
        elseif IsControlJustPressed(0, clConfig.objectRotationFirstKey) then
          if IsPedInAnyVehicle(PlayerPedId(), false) then
            objectRotation = objectRotation + 15.0
            createAttachedObjects()
          end
        -- Cycle object
        elseif IsControlJustPressed(0, clConfig.objectChangingKey) then
          currentObjectIndex = currentObjectIndex + 1
          if currentObjectIndex > #clConfig.placeableObjectNames then currentObjectIndex = 1 end
          createAttachedObjects()
        end
      end
      Wait(1)
    end
  end)
end

-- Update NUI with creation info
function updateTrackCreationInfo()
  SendNUIMessage({
    action = "updateTrackCreationInfo",
    trackPointAmount = #checkpoints,
    trackObjectAmount = #trackObjects
  })
end

-- Create attached preview objects
function createAttachedObjects()
  deleteAttachedObjects()
  local vehicle = GetVehiclePedIsIn(PlayerPedId(), false)
  local coords = GetEntityCoords(PlayerPedId())
  local objHash = GetHashKey(getActivePlacingObject())

  -- Front preview
  local frontObj = CreateObject(objHash, coords.x, coords.y, coords.z, false, false, false)
  attachedPreviewObjects[1] = frontObj

  -- Back preview
  local backObj = CreateObject(objHash, coords.x, coords.y, coords.z, false, false, false)
  attachedPreviewObjects[2] = backObj

  for i, obj in ipairs(attachedPreviewObjects) do
    SetEntityAlpha(obj, 200, false)
    local offsetX = (i == 2 and -objectDistance) or objectDistance
    AttachEntityToEntity(
      obj, vehicle, GetEntityBoneIndexByName(vehicle, "bodyshell"),
      offsetX, 0.0, 0.0, 0, 0, objectRotation, 1, 1, 0, 1, 0, 1
    )
  end
end

-- Delete attached preview objects
function deleteAttachedObjects()
  for _, obj in ipairs(attachedPreviewObjects) do
    if DoesEntityExist(obj) then
      DeleteObject(obj)
    end
  end
  attachedPreviewObjects = {}
end

-- Delete nearest point or object
function deleteNearestPointOrObject()
  local nearest = nil
  local minDist = math.huge

  -- Check objects
  for i, obj in ipairs(trackObjects) do
    local dist = #(playerPosition - obj.coords)
    if dist < minDist then
      minDist = dist
      nearest = { point = obj, index = i, distance = dist }
    end
  end

  -- Check checkpoints
  for i, cp in ipairs(checkpoints) do
    local dist = #(playerPosition - cp.coords)
    if dist < minDist then
      minDist = dist
      nearest = { point = cp, index = i, distance = dist }
    end
  end

  if not nearest or nearest.distance >= 3 then return end

  if nearest.point.objectId then
    -- Delete object
    DeleteEntity(nearest.point.objectId)
    table.remove(trackObjects, nearest.index)
  else
    -- Delete checkpoint
    RemoveBlip(nearest.point.blip)
    table.remove(checkpoints, nearest.index)
  end
end

-- Get current placing object name
function getActivePlacingObject()
  return clConfig.placeableObjectNames[currentObjectIndex]
end

-- Thread: Display checkpoint labels
function startCheckpointDisplayThread()
  local nearbyLabels = {}
  CreateThread(function()
    while isCreatingTrack do
      nearbyLabels = getNearbyPointsWithLabels()
      Wait(500)
    end
  end)

  CreateThread(function()
    while isCreatingTrack do
      for _, label in ipairs(nearbyLabels) do
        DrawText3Ds(label.x, label.y, label.z, label.label)
      end
      Wait(0)
    end
  end)
end

-- Get nearby points with labels
function getNearbyPointsWithLabels()
  local labels = {}

  for i, cp in ipairs(checkpoints) do
    local dist = #(playerPosition - cp.coords)
    if dist < 30 then
      local color = dist < 3 and "~g~" or ""
      local text = color .. clConfig.translations.LABEL_TRACK_CREATION_POINT .. " #" .. i
      table.insert(labels, { x = cp.coords.x, y = cp.coords.y, z = cp.coords.z, label = text })
    end
  end

  for _, obj in ipairs(trackObjects) do
    local dist = #(playerPosition - obj.coords)
    if dist < 30 then
      local color = dist < 3 and "~g~" or ""
      local text = color .. clConfig.translations.LABEL_TRACK_CREATION_OBJECT
      table.insert(labels, { x = obj.coords.x, y = obj.coords.y, z = obj.coords.z, label = text })
    end
  end

  return labels
end

-- 3D Text utility
function DrawText3Ds(x, y, z, text)
  local onScreen, screenX, screenY = World3dToScreen2d(x, y, z)
  if not onScreen then return end

  local camCoords = table.unpack(GetGameplayCamCoords())
  local dist = #(vector3(x, y, z) - vector3(camCoords.x, camCoords.y, camCoords.z))
  local scale = 0.4 * (1 / dist) * (1 / GetGameplayCamFov()) * 100

  SetTextScale(scale, scale)
  SetTextFont(clConfig.textFont)
  SetTextProportional(1)
  SetTextColour(255, 255, 255, 215)
  SetTextEntry("STRING")
  SetTextCentre(1)
  AddTextComponentString(text)
  DrawText(screenX, screenY)

  local textLen = string.len(text) / 370
  DrawRect(screenX, screenY + 0.0125, 0.015 + textLen, 0.03, 0, 0, 0, 100)
end

-- Resource stop: Cleanup
AddEventHandler("onResourceStop", function(resourceName)
  if GetCurrentResourceName() ~= resourceName then return end
  deleteCreatedTrack()
end)