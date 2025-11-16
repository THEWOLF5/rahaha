-- Initialization
local activeRaces = {}

local playerRaceStatus = {
  state = PLAYER_STATE_IDLE,
  raceId = 0,
  checkpointNumber = 0,
  checkpointsActive = {},
  lastLapFinishedAt = nil,
  bestLapTime = nil
}

-- Global flags for nearby race detection
local currentNearbyRaceId = nil
local displayingStartingRace = false

-- Thread to detect nearby starting races when idle
CreateThread(function()
  while true do
    local state = playerRaceStatus.state
    if state ~= PLAYER_STATE_RACING then
      if state == PLAYER_STATE_JOINED then
        -- Do nothing if already joined
      else
        local nearbyRaceId = getNearbyStartingRace()
        currentNearbyRaceId = nearbyRaceId
        if not nearbyRaceId then
          displayingStartingRace = false
        end
      end
    end
    Wait(1000)
  end
end)

-- Function to find and request info for the nearest starting race
function getNearbyStartingRace()
  for raceId, race in pairs(activeRaces) do
    local status = race.status
    if status ~= RACE_STATUS_RACING then
      local dist = #(playerPosition - race.startCoords)
      if dist < clConfig.joinProximity then
        if not race.dataRequested then
          TriggerServerEvent("rahe-racing:server:raceInfoRequested", race.id)
          race.dataRequested = true
        end
        return race.id
      end
    end
  end
  return nil
end

-- Thread to draw information for nearby starting races
CreateThread(function()
  while true do
    local race = activeRaces[currentNearbyRaceId]
    if currentNearbyRaceId and not displayingStartingRace then
      local state = playerRaceStatus.state
      if state == PLAYER_STATE_RACING then
        -- Skip if racing
      elseif race then
        if race.dataLoaded then
          local status = race.status
          if status == RACE_STATUS_STARTING then
            drawStartingRaceInformation(race)
          end
        end
      end
    end
    Wait(1000)
  end
end)

-- Function to draw 3D text and handle joining for starting races
function drawStartingRaceInformation(race)
  displayingStartingRace = true

  local trackTypeLabel = clConfig.translations.LABEL_RACE_START_TRACKTYPE_SPRINT
  local lapInfo = ""
  if race.info.type == "CIRCUIT" then
    trackTypeLabel = clConfig.translations.LABEL_RACE_START_TRACKTYPE_CIRCUIT
    local lapFormat = "(%d %s)"
    local lapText = clConfig.translations.LABEL_RACE_START_LAP_AMOUNT_PLURAL
    if race.info.laps == 1 then
      lapText = clConfig.translations.LABEL_RACE_START_LAP_AMOUNT_SINGULAR
    end
    lapInfo = string.format(lapFormat, race.info.laps, lapText)
  end

  local startX, startY, startZ = race.startCoords.x, race.startCoords.y, race.startCoords.z
  local tempCoords = vector3(startX, startY, startZ)

  local raceNameText = string.format("~p~%s~w~ (%s)", race.info.track.name, trackTypeLabel)
  local checkpointText = string.format("%d %s %s", #race.info.track.checkpoints, clConfig.translations.LABEL_RACE_START_CHECKPOINTS, lapInfo)
  local competitionText = race.info.isCompetition and clConfig.translations.LABEL_RACE_START_COMPETITION or ""
  local feeText = ""
  if race.info.participationFee > 0 then
    feeText = string.format("%s ~p~$%s", clConfig.translations.LABEL_RACE_START_PARTICIPATION_FEE, race.info.participationFee)
  end
  local classText = ""
  if race.info.class ~= "" then
    classText = string.format("%s ~p~%s", clConfig.translations.LABEL_RACE_START_VEHICLE_CLASS, race.info.class)
  end

  local displayData = {
    raceId = race.id,
    trackName = race.info.track.name,
    trackType = race.info.type,
    laps = race.info.laps,
    trackPointsAmount = #race.info.track.checkpoints,
    startPos = tempCoords,
    isCompetition = race.info.isCompetition,
    participationFee = race.info.participationFee,
    class = race.info.class
  }
  TriggerEvent("rahe-racing:client:startRaceDisplay", displayData)

  -- Countdown thread
  CreateThread(function()
    local lastSecond = nil
    while displayingStartingRace do
      local secondsLeft = math.ceil((race.startTime - GetGameTimer()) / 1000.0)
      if secondsLeft ~= lastSecond then
        lastSecond = secondsLeft
        local countdownText = string.format("%s ~p~%d~w~%s", clConfig.translations.LABEL_RACE_START_STARTS, secondsLeft, clConfig.translations.LABEL_RACE_START_START_TIME)
        local updateData = { raceId = displayData.raceId, timeUntilStart = secondsLeft }
        TriggerEvent("rahe-racing:client:updateRaceDisplay", updateData)
      end
      Wait(100)
    end
    local stopData = { raceId = displayData.raceId }
    TriggerEvent("rahe-racing:client:stopRaceDisplay", stopData)
  end)

  -- 3D text drawing and join handling thread
  CreateThread(function()
    while displayingStartingRace do
      if not clConfig.hide3DStart then
        Draw3DText(startX, startY, startZ + 0.4, competitionText)
        Draw3DText(startX, startY, startZ, raceNameText)
        Draw3DText(startX, startY, startZ - 0.2, checkpointText)
        Draw3DText(startX, startY, startZ - 0.6, feeText or "")  -- nil-safe
      end

      local state = playerRaceStatus.state
      if state == PLAYER_STATE_IDLE then
        if not clConfig.hide3DStart then
          local joinText = string.format("%s [~p~%s~w~] %s", clConfig.translations.LABEL_RACE_START_PRESS, clConfig.translations.LABEL_JOIN_BUTTON, clConfig.translations.LABEL_RACE_START_PRESS_TO_JOIN)
          Draw3DText(startX, startY, startZ - 0.8, joinText)
        end

        if IsControlJustReleased(1, clConfig.joinKeybind) then
          local ped = PlayerPedId()
          if IsPedInAnyVehicle(ped, false) then
            local vehicle = GetVehiclePedIsIn(ped, false)
            local driver = GetPedInVehicleSeat(vehicle, -1)
            if driver == ped then
              joinRace(currentNearbyRaceId)
              TriggerEvent("rahe-racing:client:raceJoinPressed", { raceId = currentNearbyRaceId })
            end
          end
        end
      else
        if not clConfig.hide3DStart then
          Draw3DText(startX, startY, startZ - 0.8, clConfig.translations.LABEL_RACE_START_WAITING)
        end
      end

      if feeText ~= "" then
        if not clConfig.hide3DStart then
          Draw3DText(startX, startY, startZ - 1.2, feeText)
        end
      end

      if classText ~= "" then
        if not clConfig.hide3DStart then
          local classZ = startZ - (feeText ~= "" and 1.4 or 1.2)
          Draw3DText(startX, startY, classZ, classText)
        end
      end

      Wait(1)
    end
  end)
end

-- Function to join a race
function joinRace(raceId)
  local vehicle = GetVehiclePedIsIn(playerPed, false)
  local model = GetEntityModel(vehicle)
  TriggerServerEvent("rahe-racing:server:raceJoinRequested", raceId, model)
end

-- State bag handler for ghosting
AddStateBagChangeHandler("ghosting", nil, function(bagName, key, value)
  local playerId = string.gsub(bagName, "player:", "")
  local serverId = GetPlayerServerId(PlayerId())
  local targetId = tonumber(playerId)
  if serverId ~= targetId then return end
  SetLocalPlayerAsGhost(value)
  SetGhostedEntityAlpha(254)
end)

-- Event: Race joined
RegisterNetEvent("rahe-racing:client:raceJoined")
AddEventHandler("rahe-racing:client:raceJoined", function(raceId)
  playerRaceStatus.state = PLAYER_STATE_JOINED
  playerRaceStatus.raceId = raceId
  playerRaceStatus.vehicleId = GetVehiclePedIsIn(PlayerPedId())
  SetWaypointOff()
  startMainRaceTrackingThread()
end)

-- Event: Race status change
RegisterNetEvent("rahe-racing:client:raceStatusChange")
AddEventHandler("rahe-racing:client:raceStatusChange", function(raceId, newStatus)
  local race = activeRaces[raceId]
  if race then
    race.status = newStatus
  end
end)

-- Main race tracking thread
function startMainRaceTrackingThread()
  CreateThread(function()
    while true do
      local state = playerRaceStatus.state
      if state == PLAYER_STATE_IDLE then break end

      local race = activeRaces[playerRaceStatus.raceId]
      local track = race.info.track
      local currentCheckpoint = track.checkpoints[playerRaceStatus.checkpointNumber]

      if state == PLAYER_STATE_RACING then
        if playerRaceStatus.checkpointNumber == 0 then
          playerRaceStatus.checkpointNumber = 1
          local firstCheckpoint = track.checkpoints[1]
          createCheckpointAtPoint(1)
          local previewPoints = {track.checkpoints[1], track.checkpoints[2], track.checkpoints[3]}
          createBlipsAtPoints(previewPoints)
          local nextCheckpoint = track.checkpoints[2]
          SetBlipRoute(nextCheckpoint.blip, true)
          SetBlipRouteColour(nextCheckpoint.blip, clConfig.routeColor)
        end

        if isPlayerNearCheckpoint(currentCheckpoint) then
          local vehicle = GetVehiclePedIsIn(PlayerPedId(), false)
          if vehicle == playerRaceStatus.vehicleId then
            local driver = GetPedInVehicleSeat(vehicle, -1)
            if driver == PlayerPedId() then
              CreateThread(function()
                RemoveBlip(currentCheckpoint.blip)
                if clConfig.checkpointRadius > 0 then
                  DeleteCheckpoint(currentCheckpoint.checkpoint)
                end

                -- Check for lap completion
                local lapProgress = math.ceil((playerRaceStatus.checkpointNumber - 1) / race.info.originalCheckpointAmount)
                local currentLap = math.ceil(playerRaceStatus.checkpointNumber / race.info.originalCheckpointAmount)
                if lapProgress > 0 and lapProgress ~= currentLap then
                  local now = GetGameTimer()
                  local lapTime = now - playerRaceStatus.lastLapFinishedAt
                  if not playerRaceStatus.bestLapTime or lapTime < playerRaceStatus.bestLapTime then
                    playerRaceStatus.bestLapTime = lapTime
                    updateHudBestLap(lapTime)
                  end
                  playerRaceStatus.lastLapFinishedAt = now
                end

                if playerRaceStatus.checkpointNumber == #track.checkpoints then
                  finishRace()
                else
                  if clConfig.checkpointSoundEnabled then
                    PlaySoundFrontend(-1, "RACE_PLACED", "HUD_AWARDS")
                  end
                  local nextPoints = {track.checkpoints[playerRaceStatus.checkpointNumber + 3]}
                  createBlipsAtPoints(nextPoints)
                  playerRaceStatus.checkpointNumber = playerRaceStatus.checkpointNumber + 1
                  local nextCp = track.checkpoints[playerRaceStatus.checkpointNumber]
                  createCheckpointAtPoint(playerRaceStatus.checkpointNumber)
                  SetBlipRoute(nextCp.blip, true)
                  SetBlipRouteColour(nextCp.blip, clConfig.routeColor)
                  updateHudGeneral(race)
                end
              end)
            end
          end
        end
      end
      Wait(200)
    end
  end)
end

-- Create checkpoint entity
function createCheckpointAtPoint(checkpointNum)
  if clConfig.checkpointRadius == 0 then return end

  local race = activeRaces[playerRaceStatus.raceId]
  local track = race.info.track
  local numCheckpoints = #track.checkpoints
  local cpType = checkpointNum < numCheckpoints and RACE_CHECKPOINT_TYPE or RACE_CHECKPOINT_FINISH_TYPE
  local currentCp = track.checkpoints[checkpointNum]
  local nextCp = checkpointNum + 1 <= numCheckpoints and track.checkpoints[checkpointNum + 1] or { coords = vector3(0, 0, 0) }

  local cp = CreateCheckpoint(
    cpType,
    currentCp.coords.x, currentCp.coords.y, currentCp.coords.z + 5.0,
    nextCp.coords.x, nextCp.coords.y, nextCp.coords.z - 5.0,
    clConfig.checkpointRadius,
    255, 255, 255, 220, 1
  )
  currentCp.checkpoint = cp
  SetCheckpointCylinderHeight(cp, clConfig.checkpointHeight, clConfig.checkpointHeight, clConfig.checkpointRadius)
end

-- Create blips for checkpoint points
function createBlipsAtPoints(points)
  if not points or next(points) == nil then return end
  for i, point in ipairs(points) do
    local blip = AddBlipForCoord(point.coords.x, point.coords.y, point.coords.z)
    point.blip = blip
    SetBlipColour(blip, clConfig.checkpointBlipColor)
    SetBlipAsShortRange(blip, true)
  end
end

-- Check if player is near a checkpoint
function isPlayerNearCheckpoint(checkpoint)
  local playerCoords = GetEntityCoords(PlayerPedId())
  local cpCoords = vector3(checkpoint.coords.x, checkpoint.coords.y, checkpoint.coords.z)
  local dist = #(playerCoords - cpCoords)
  return dist < clConfig.checkpointProximity
end

-- Start HUD update thread
function startHudUpdateThread()
  local race = activeRaces[playerRaceStatus.raceId]
  updateHudGeneral(race)
  if race.info.type == "SPRINT" then
    CreateThread(function()
      while playerRaceStatus.state == PLAYER_STATE_RACING do
        updateHudTimeSprint(race)
        Wait(75)
      end
    end)
  else
    CreateThread(function()
      while playerRaceStatus.state == PLAYER_STATE_RACING do
        updateHudTimeCircuit(race)
        Wait(75)
      end
    end)
  end
end

-- Update general HUD (checkpoints, laps)
function updateHudGeneral(race)
  local cpText = string.format("%d/%d", playerRaceStatus.checkpointNumber, #race.info.track.checkpoints)
  local lapProgress = math.ceil((playerRaceStatus.checkpointNumber - 1) / race.info.originalCheckpointAmount)
  local lapText = string.format("%d/%d", lapProgress, race.info.laps)
  SendNUIMessage({
    action = "updateHudGeneral",
    checkpoints = cpText,
    laps = lapText
  })
end

-- Update HUD time for sprint (total time)
function updateHudTimeSprint(race)
  local now = GetGameTimer()
  local totalMs = now - race.startTime
  local totalSeconds = totalMs / 1000.0
  local minutes = math.floor(totalSeconds / 60.0)
  local seconds = totalSeconds - (60.0 * minutes)
  local timeText = string.format("%02d:%05.2f", minutes, seconds)
  SendNUIMessage({
    action = "updateHudTime",
    totalTime = timeText
  })
end

-- Update HUD time for circuit (total and current lap)
function updateHudTimeCircuit(race)
  local now = GetGameTimer()
  local totalMs = now - race.startTime
  local totalSeconds = totalMs / 1000.0
  local totalMinutes = math.floor(totalSeconds / 60.0)
  local totalSecs = totalSeconds - (60.0 * totalMinutes)
  local totalText = string.format("%02d:%05.2f", totalMinutes, totalSecs)

  local lapMs = now - playerRaceStatus.lastLapFinishedAt
  local lapSeconds = lapMs / 1000.0
  local lapMinutes = math.floor(lapSeconds / 60.0)
  local lapSecs = lapSeconds - (60.0 * lapMinutes)
  local lapText = string.format("%02d:%05.2f", lapMinutes, lapSecs)

  SendNUIMessage({
    action = "updateHudTime",
    totalTime = totalText,
    currentTime = lapText
  })
end

-- Update HUD best lap time
function updateHudBestLap(timeMs)
  if not timeMs then
    SendNUIMessage({ action = "updateHudBestLap", time = "--:--:--" })
    return
  end
  local seconds = timeMs / 1000.0
  local minutes = math.floor(seconds / 60.0)
  local secs = seconds - (60.0 * minutes)
  local timeText = string.format("%02d:%05.2f", minutes, secs)
  SendNUIMessage({ action = "updateHudBestLap", time = timeText })
end

-- Event: Start countdown
RegisterNetEvent("rahe-racing:client:startCountdown")
AddEventHandler("rahe-racing:client:startCountdown", function(startTime)
  local countdownStartTime = startTime
  doStartCountdown()
end)

-- Perform countdown (freeze and draw)
function doStartCountdown()
  local vehicle = GetVehiclePedIsIn(PlayerPedId())
  FreezeEntityPosition(vehicle, true)
  displayingStartingRace = true  -- Reuse flag
  CreateThread(function()
    local lastSecond = nil
    while displayingStartingRace do
      local seconds = math.ceil((countdownStartTime - GetGameTimer()) / 1000.0)
      Draw2DText(0.5, 0.4, string.format("~w~%d", seconds), 3.0)
      Wait(1)
    end
  end)
end

-- Event: Update countdown
RegisterNetEvent("rahe-racing:client:updateCountdown")
AddEventHandler("rahe-racing:client:updateCountdown", function(newTime)
  countdownStartTime = newTime
end)

-- Event: Race status change (detailed)
AddEventHandler("rahe-racing:client:raceStatusChange", function(raceId, newStatus)
  local race = activeRaces[raceId]
  if not race then return end
  race.status = newStatus

  if playerRaceStatus.raceId == raceId then
    if newStatus == RACE_STATUS_RACING then
      local vehicle = GetVehiclePedIsIn(PlayerPedId())
      FreezeEntityPosition(vehicle, false)
      displayingStartingRace = false
      updateHudBestLap(nil)
      SendNUIMessage({
        action = "showLeaderboard",
        trackType = race.info.type
      })
      playerRaceStatus.state = PLAYER_STATE_RACING
      playerRaceStatus.checkpointNumber = 0
      playerRaceStatus.lastLapFinishedAt = race.startTime
      startHudUpdateThread()
    end
  end
end)

-- Thread to send player race status to server
CreateThread(function()
  while true do
    local race = activeRaces[playerRaceStatus.raceId]
    local state = playerRaceStatus.state
    if state == PLAYER_STATE_RACING and race.dataLoaded then
      local playerCoords = GetEntityCoords(playerPed)
      local currentCheckpoint = race.info.track.checkpoints[playerRaceStatus.checkpointNumber]
      local distToCp = math.floor(#(playerCoords - currentCheckpoint.coords))
      TriggerServerEvent("rahe-racing:server:receivePlayerRaceStatus", race.id, playerRaceStatus.checkpointNumber, distToCp)
      Wait(100)
    else
      Wait(1000)
    end
  end
end)

-- Finish the race
function finishRace()
  local race = activeRaces[playerRaceStatus.raceId]
  race.status = RACE_STATUS_FINISHED

  if clConfig.finishSoundEnabled then
    PlaySoundFrontend(-1, "ScreenFlash", "WastedSounds")
  end

  local vehicle = GetVehiclePedIsIn(playerPed, false)
  local model = GetEntityModel(vehicle)
  local displayName = GetDisplayNameFromVehicleModel(model)
  local vehicleName = GetLabelText(displayName)

  TriggerServerEvent("rahe-racing:server:playerFinishedRace", playerRaceStatus.raceId, playerRaceStatus.bestLapTime, model, vehicleName)
  resetPlayerRaceData()
end

-- Leave the race
function leaveRace()
  TriggerServerEvent("rahe-racing:server:playerLeftRace", playerRaceStatus.raceId)
  resetPlayerRaceData()
end

-- Reset player race data
function resetPlayerRaceData()
  SendNUIMessage({ action = "hideLeaderboard" })
  cleanupRace()
  playerRaceStatus.state = PLAYER_STATE_IDLE
  playerRaceStatus.raceId = 0
  playerRaceStatus.checkpointNumber = 0
  playerRaceStatus.lastLapFinishedAt = nil
  playerRaceStatus.bestLapTime = nil
end

-- Event: Race finished
RegisterNetEvent("rahe-racing:client:raceFinished")
AddEventHandler("rahe-racing:client:raceFinished", function(raceId)
  if playerRaceStatus.raceId == raceId then
    notifyPlayer(clConfig.translations.NOTIFICATION_CHAT_RACE_END)
    leaveRace()
  end
  activeRaces[raceId] = nil
end)

-- Cleanup race elements
function cleanupRace()
  local raceId = playerRaceStatus.raceId
  if raceId == 0 then return end

  local race = activeRaces[raceId]
  local track = race.info.track
  for _, checkpoint in pairs(track.checkpoints) do
    if checkpoint.blip then RemoveBlip(checkpoint.blip) end
    if checkpoint.checkpoint then DeleteCheckpoint(checkpoint.checkpoint) end
  end

  local state = playerRaceStatus.state
  if state == PLAYER_STATE_RACING then
    local lastCp = track.checkpoints[#track.checkpoints]
    SetNewWaypoint(lastCp.coords.x, lastCp.coords.y)
  end

  local vehicle = GetVehiclePedIsIn(PlayerPedId(), false)
  FreezeEntityPosition(vehicle, false)
end

-- Event: Receive race info
RegisterNetEvent("rahe-racing:client:raceInfoReceived")
AddEventHandler("rahe-racing:client:raceInfoReceived", function(raceId, info)
  local race = activeRaces[raceId]
  race.info = info
  race.dataLoaded = true
end)

-- Event: Race status changed
RegisterNetEvent("rahe-racing:client:raceStatusChanged")
AddEventHandler("rahe-racing:client:raceStatusChanged", function(raceId, status)
  local race = activeRaces[raceId]
  if race then
    race.status = status
  end
end)

-- Event: Toggle race menu
RegisterNetEvent("rahe-racing:client:toggleRaceMenu")
AddEventHandler("rahe-racing:client:toggleRaceMenu", function(show, allRaces, userRaces, userResults, alias, canEdit)
  SetNuiFocus(show, show)
  if show then
    SendNUIMessage({
      action = "showRaceMenu",
      allRaces = allRaces,
      userRaces = userRaces,
      userRaceResults = userResults,
      racingAlias = alias,
      canEdit = canEdit
    })
  else
    SendNUIMessage({ action = "hideRaceMenu" })
  end
end)

-- NUI Callback: Create race
RegisterNUICallback("createRace", function(data, cb)
  local laps = tonumber(data.lapAmount)
  if data.trackType == "CIRCUIT" and laps < 2 then
    sendNuiNotification(NOTIFICATION_TYPE_ERROR, clConfig.translations.NOTIFICATION_TABLET_MINIMUM_LAPS_REQUIRED)
    return
  end

  local fee = tonumber(data.participationFee)
  if fee < 0 then
    sendNuiNotification(NOTIFICATION_TYPE_ERROR, clConfig.translations.NOTIFICATION_TABLET_NEGATIVE_PARTICIPATION_FEE)
    return
  end

  if data.raceType == "COMPETITION" and data.selectedClass == "" then
    sendNuiNotification(NOTIFICATION_TYPE_ERROR, clConfig.translations.NOTIFICATION_TABLET_COMPETITION_CLASS)
    return
  end

  local notificationType = NOTIFICATION_TYPE_INFO
  local message = clConfig.translations.NOTIFICATION_TABLET_COMPETITION_STARTING
  if data.raceType ~= "COMPETITION" then
    message = string.format(clConfig.translations.NOTIFICATION_TABLET_RACE_STARTING, data.startTime)
  end
  sendNuiNotification(notificationType, message)

  TriggerServerEvent("rahe-racing:server:raceCreated", data)
  TriggerEvent("rahe-racing:client:newActiveTab", "tracks")
  cb("ok")
end)

-- Event: New race created
RegisterNetEvent("rahe-racing:client:newRaceCreated")
AddEventHandler("rahe-racing:client:newRaceCreated", function(raceId, startCoords, delaySeconds)
  local race = {
    id = raceId,
    startCoords = startCoords,
    status = RACE_STATUS_STARTING,
    dataLoaded = false,
    dataRequested = false,
    startTime = GetGameTimer() + (delaySeconds * 1000)
  }
  activeRaces[raceId] = race
end)

-- NUI Callback: Leave race
RegisterNUICallback("leaveRace", function(_, cb)
  leaveRace()
  cb("ok")
end)

-- NUI Callback: Load stats
RegisterNUICallback("LoadStats", function(data, cb)
  TriggerServerEvent("rahe-racing:server:loadStats", data)
end)

-- NUI Callback: Save racing alias
RegisterNUICallback("SaveRacingAlias", function(data, cb)
  TriggerServerEvent("rahe-racing:server:saveRacingAlias", data.racingAlias)
end)

-- NUI Callback: Delete track
RegisterNUICallback("DeleteTrack", function(data, cb)
  TriggerServerEvent("rahe-racing:server:deleteTrack", data.selectedRaceId)
end)

-- NUI Callback: Search track
RegisterNUICallback("SearchTrack", function(data, cb)
  TriggerServerEvent("rahe-racing:server:searchTrack", data)
  cb("ok")
end)

-- NUI Callback: Search user track
RegisterNUICallback("SearchUserTrack", function(data, cb)
  TriggerServerEvent("rahe-racing:server:searchUserTrack", data)
end)

-- Event: Receive leaderboard
RegisterNetEvent("rahe-racing:client:receiveSortedLeaderboard")
AddEventHandler("rahe-racing:client:receiveSortedLeaderboard", function(leaderboard, playerPos, total, first, second, third)
  SendNUIMessage({
    action = "updateLeaderboard",
    leaderboard = leaderboard,
    playerPosition = playerPos,
    totalParticipants = total,
    first = first,
    second = second,
    third = third
  })
end)

-- Event: Load stats
RegisterNetEvent("rahe-racing:client:loadStats")
AddEventHandler("rahe-racing:client:loadStats", function(stats)
  SendNUIMessage({ action = "loadStats", stats = stats })
end)

-- Event: Refresh tracks
RegisterNetEvent("rahe-racing:client:refreshTracks")
AddEventHandler("rahe-racing:client:refreshTracks", function(tracks)
  SendNUIMessage({ action = "refreshTracks", tracks = tracks })
end)

-- Event: Refresh user tracks
RegisterNetEvent("rahe-racing:client:refreshUserTracks")
AddEventHandler("rahe-racing:client:refreshUserTracks", function(tracks)
  SendNUIMessage({ action = "refreshUserTracks", tracks = tracks })
end)

-- Event: Remove race
RegisterNetEvent("rahe-racing:removeRace_cl")
AddEventHandler("rahe-racing:removeRace_cl", function(raceId)
  if playerRaceStatus.raceId == raceId then
    cleanupRace()
    playerRaceStatus.raceId = 0
    playerRaceStatus.checkpointNumber = 0
    playerRaceStatus.state = PLAYER_STATE_IDLE
  end
  activeRaces[raceId] = nil
end)

-- 3D Text drawing utility
function Draw3DText(x, y, z, text)
  local onScreen, _x, _y = World3dToScreen2d(x, y, z)
  if onScreen then
    local camCoords = GetGameplayCamCoords()
    local dist = #(camCoords - vector3(x, y, z))
    local scale = 1 / dist * 1.8 * (1 / GetGameplayCamFov()) * 100
    SetTextScale(scale, scale)
    SetTextFont(clConfig.textFont)
    SetTextProportional(1)
    SetTextColour(255, 255, 255, 255)
    SetTextDropShadow(0, 0, 0, 0, 255)
    SetTextEdge(4, 0, 0, 0, 255)
    SetTextEntry("STRING")
    SetTextCentre(1)
    AddTextComponentString(text)
    DrawText(_x, _y)
  end
end

-- 2D Text drawing utility
function Draw2DText(x, y, text, scale)
  SetTextFont(clConfig.textFont)
  SetTextProportional(7)
  SetTextScale(scale, scale)
  SetTextColour(255, 255, 255, 255)
  SetTextDropShadow(0, 0, 0, 0, 255)
  SetTextEdge(4, 0, 0, 0, 255)
  SetTextEntry("STRING")
  AddTextComponentString(text)
  DrawText(x, y)
end

-- Utility: Notify player (assumed function, not in provided code)
function notifyPlayer(message)
  -- Implementation for chat notification or similar
  TriggerEvent('chat:addMessage', { args = { 'Racing', message } })
end

-- Utility: Send NUI notification (assumed)
function sendNuiNotification(type, message)
  -- Send to NUI for toast/error display
  SendNUIMessage({ action = "notification", type = type, message = message })
end