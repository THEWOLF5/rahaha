-- RAHE Racing Server.lua (Deobfuscated)
-- This script manages server-side race logic: creation, joining, countdowns, finishing, leaderboards, competitions, ghosting, and database interactions.
-- Assumes dependencies like oxmysql, svConfig, RACE_STATUS_*, PLAYER_STATUS_* constants defined elsewhere.

local activeRaces = {}
local raceIdCounter = 0
local playerRaceStatuses = {}  -- Per-race player positions for leaderboards

-- Main race management thread: Handles countdowns, starts races, phasing, timeouts
CreateThread(function()
  while true do
    for raceId, race in pairs(activeRaces) do
      local now = GetGameTimer()
      local unfreezeTime = race.startTime - (svConfig.freezeDuration * 1000)
      if now >= unfreezeTime then
        local status = race.status
        if status == RACE_STATUS_STARTING then
          if not race.countdownStarted then
            if race.isCompetition then
              local playerCount = #race.players
              if playerCount < svConfig.minimumCompetitionParticipantAmount then
                TriggerClientEvent("rahe-racing:client:raceFinished", -1, race.raceId)
                finishRace(raceId, true)
              end
            else
              race.countdownStarted = true
              -- Notify players to start countdown
              CreateThread(function()
                for _, player in ipairs(race.players) do
                  TriggerClientEvent("rahe-racing:client:startCountdown", player.id, svConfig.freezeDuration)
                end
              end)
              -- Countdown loop
              CreateThread(function()
                for i = svConfig.freezeDuration, 0, -1 do
                  CreateThread(function()
                    for _, player in ipairs(race.players) do
                      TriggerClientEvent("rahe-racing:client:updateCountdown", player.id, i)
                    end
                  end)
                  if i == 0 then
                    if race.phasingEnabled then
                      -- Enable ghosting for all players
                      CreateThread(function()
                        for _, player in ipairs(race.players) do
                          toggleGhosting(player.id, true)
                        end
                      end)
                      local phasingDuration = svConfig.phasingDuration
                      if phasingDuration > 0 then
                        if svConfig.phasingNotification > 0 then
                          CreateThread(function()
                            Citizen.Wait(svConfig.phasingNotification * 1000)
                            for _, player in ipairs(race.players) do
                              notifyPlayer(player.id, svConfig.translations.TEXT_CHAT_NOTIFICATION_PHASING_END)
                            end
                          end)
                        end
                        -- Disable ghosting after duration
                        CreateThread(function()
                          Citizen.Wait(phasingDuration * 1000)
                          for _, player in ipairs(race.players) do
                            toggleGhosting(player.id, false)
                          end
                        end)
                      end
                    end
                    race.status = RACE_STATUS_RACING
                    TriggerClientEvent("rahe-racing:client:raceStatusChange", -1, race.raceId, RACE_STATUS_RACING)
                  end
                  Wait(1000)
                end
              end)
            end
          end
        elseif status == RACE_STATUS_RACING then
          local hasRemainingPlayers = doesRaceHaveRemainingPlayers(race)
          local timeoutReached = isRaceTimeoutReached(race)
          if not hasRemainingPlayers or timeoutReached then
            finishRace(raceId, false)
            TriggerClientEvent("rahe-racing:client:raceFinished", -1, race.raceId)
          end
        end
      end
    end
    Wait(500)
  end
end)

-- Check if race timeout has been reached
function isRaceTimeoutReached(race)
  return race.finishTime ~= 0
end

-- Finish a race: Update DB, calculate prizes, notify, cleanup
function finishRace(raceId, cancelled)
  local race = activeRaces[raceId]
  if not race then return end

  race.status = RACE_STATUS_FINISHED
  Wait(1000)

  local insertedRaceId = nil
  if race.isCompetition then
    insertedRaceId = race.insertedRaceId
    MySQL.query.await("UPDATE ra_racing_races SET participant_amount = ?, finished_at = CURRENT_TIMESTAMP() WHERE id = ?", {
      #race.players, insertedRaceId
    })
    loadCompetitions()
  else
    insertedRaceId = MySQL.insert.await("INSERT INTO ra_racing_races (started_by_identifier, track_id, participant_amount, is_competition, finished_at, lap_amount, vehicle_class) VALUES (?, ?, ?, ?, CURRENT_TIMESTAMP(), ?, ?)", {
      race.startedByIdentifier, race.track.id, #race.players, race.isCompetition, race.laps, race.class
    })
  end

  local lastPosition = getLastFinishedPlayerPosition(race)
  local results = {}

  if not cancelled then
    for _, player in ipairs(race.players) do
      local prizeMoney = 0
      local playerResult = player.result
      if not playerResult then
        -- DNF
        playerResult = {
          finishPosition = lastPosition + 1,
          vehicleModel = "DNF",
          vehicleModelLabel = "DNF",
          finishTime = 7200000,
          finishTimeString = "DNF",
          bestTime = 7200000,
          bestTimeString = "DNF"
        }
        player.result = playerResult
      end

      if race.isCompetition then
        if playerResult.finishPosition == 1 then
          createEvent(player.identifier, string.format(svConfig.translations.TEXT_TABLET_EVENT_COMPETITION_WON, race.track.name))
        end
        if playerResult.finishPosition ~= lastPosition + 1 then
          prizeMoney = calculatePrizeMoney(playerResult.finishPosition, #race.players, race.prizeMoney)
        else
          prizeMoney = svConfig.competitionDnfPrizeMoney
        end
        CreateThread(function()
          givePlayerMoney(player.id, prizeMoney)
          notifyPlayer(player.id, string.format(svConfig.translations.TEXT_CHAT_NOTIFICATION_FINISHED_RACE, prizeMoney))
        end)
      end

      table.insert(results, {
        insertedRaceId, race.track.id, player.identifier, playerResult.finishPosition, prizeMoney,
        playerResult.vehicleModel, playerResult.vehicleModelLabel,
        (playerResult.vehicleModel ~= "DNF" and getVehicleClassFromHash(playerResult.vehicleModel)) or "DNF",
        playerResult.finishTime, playerResult.finishTimeString,
        playerResult.bestTime, playerResult.bestTimeString
      })
    end
  end

  Wait(1000)
  if #results > 0 then
    local query = "INSERT INTO ra_racing_results (race_id, track_id, player_identifier, position, prize_money, vehicle_model, vehicle_model_name, vehicle_class, total_time, total_time_string, best_time, best_time_string) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
    exports.oxmysql:prepare(query, results, function()
      if race.isCompetition then
        TriggerEvent("rahe-racing:server:calculateRatings", insertedRaceId, race.players)
      end
    end)
  end

  Wait(10000)
  activeRaces[raceId] = nil
end

-- Event: Player finished race (disable ghosting)
AddEventHandler("rahe-racing:server:playerFinishedRace", function(source)
  toggleGhosting(source, false)
end)

-- Event: Player left race (disable ghosting)
AddEventHandler("rahe-racing:server:playerLeftRace", function(source)
  toggleGhosting(source, false)
end)

-- Toggle ghosting for a player
function toggleGhosting(playerId, enable)
  local player = Player(playerId)
  local currentGhosting = player.state.ghosting
  if currentGhosting == enable then return end
  player.state:set("ghosting", enable, true)
end

-- Calculate prize money based on position
function calculatePrizeMoney(position, totalPlayers, totalPrize)
  local base = 1.15
  local floor = math.floor
  local adjusted = (base - 1) * totalPrize * (base ^ (totalPlayers - position))
  local denominator = (base ^ totalPlayers) - 1
  return floor(adjusted / denominator)
end

-- Get last finished position
function getLastFinishedPlayerPosition(race)
  local maxPos = 0
  for _, player in ipairs(race.players) do
    local result = player.result
    if result and maxPos < result.finishPosition then
      maxPos = result.finishPosition
    end
  end
  return maxPos
end

-- Event: Race created (normal or competition)
RegisterNetEvent("rahe-racing:server:raceCreated")
AddEventHandler("rahe-racing:server:raceCreated", function(data)
  local source = source
  if data.raceType ~= "NORMAL" then
    generateCompetition(data)
  else
    createRace(source, data)
  end
end)

-- Create a normal race
function createRace(playerId, data)
  raceIdCounter = raceIdCounter + 1
  local track = getTrackById(data.trackId)
  local checkpoints = json.decode(track.checkpoints)
  local laps = tonumber(data.lapAmount)
  local endTime = data.endTime * 1000
  local startCoords = vector3(checkpoints[1].coords.x, checkpoints[1].coords.y, checkpoints[1].coords.z)

  local race = {
    raceId = raceIdCounter,
    startedBy = playerId,
    status = RACE_STATUS_STARTING,
    startedByIdentifier = getPlayerIdentifier(playerId),
    countdownStarted = false,
    phasingEnabled = svConfig.phasingEnabled and svConfig.phasingMode == "ALL",
    players = {},
    class = data.selectedClass,
    type = data.trackType,
    track = {
      id = track.id,
      name = track.name,
      objects = track.objects,
      checkpoints = checkpoints,
      laps = laps
    },
    isCompetition = 0,
    startTime = GetGameTimer() + (data.startTime * 1000),
    startCoords = startCoords,
    finishTimeout = endTime,
    originalCheckpointAmount = #checkpoints,
    laps = laps,
    playerAliases = {},
    participationFee = tonumber(data.participationFee),
    finishTime = 0,
    finishedPlayers = 0,
    finishResults = {},
    first = "", second = "", third = ""
  }

  -- Duplicate checkpoints for circuit laps
  if data.trackType == "CIRCUIT" then
    local origCheckpoints = json.decode(track.checkpoints)
    for i = 2, laps do
      for _, cp in ipairs(origCheckpoints) do
        table.insert(race.track.checkpoints, cp)
      end
    end
    table.insert(race.track.checkpoints, origCheckpoints[1])
  end

  activeRaces[race.raceId] = race
  playerRaceStatuses[race.raceId] = {}
  TriggerClientEvent("rahe-racing:client:newRaceCreated", -1, race.raceId, startCoords, data.startTime)
end

-- Create competition race (from DB)
function createCompetitionRace(competitionData)
  raceIdCounter = raceIdCounter + 1
  local track = getTrackById(competitionData.track_id)
  local checkpoints = json.decode(track.checkpoints)
  local laps = tonumber(competitionData.lap_amount)
  local finishTimeout = 300000  -- 5 min default
  local startCoords = vector3(checkpoints[1].coords.x, checkpoints[1].coords.y, checkpoints[1].coords.z)

  local race = {
    raceId = raceIdCounter,
    insertedRaceId = competitionData.race_id,
    status = RACE_STATUS_STARTING,
    startedByIdentifier = 0,
    countdownStarted = false,
    phasingEnabled = svConfig.phasingEnabled and svConfig.phasingMode == "ALL",
    players = {},
    class = competitionData.vehicle_class,
    type = track.type,
    track = {
      id = track.id,
      name = track.name,
      objects = track.objects,
      checkpoints = checkpoints,
      laps = laps
    },
    isCompetition = 1,
    prizeMoney = competitionData.prize_money,
    startTime = GetGameTimer() + 60000,  -- 1 min delay
    startCoords = startCoords,
    finishTimeout = finishTimeout,
    originalCheckpointAmount = #checkpoints,
    laps = laps,
    playerAliases = {},
    participationFee = 0,
    finishTime = 0,
    finishedPlayers = 0,
    finishResults = {},
    first = "", second = "", third = ""
  }

  -- Duplicate for circuit
  if track.type == "CIRCUIT" then
    local origCheckpoints = json.decode(track.checkpoints)
    for i = 2, laps do
      for _, cp in ipairs(origCheckpoints) do
        table.insert(race.track.checkpoints, cp)
      end
    end
    table.insert(race.track.checkpoints, origCheckpoints[1])
  end

  activeRaces[race.raceId] = race
  playerRaceStatuses[race.raceId] = {}
  TriggerClientEvent("rahe-racing:client:newRaceCreated", -1, race.raceId, startCoords, 60)
end

-- Event: Request race info (send to client)
RegisterNetEvent("rahe-racing:server:raceInfoRequested")
AddEventHandler("rahe-racing:server:raceInfoRequested", function(raceId)
  local source = source
  local race = activeRaces[raceId]
  TriggerClientEvent("rahe-racing:client:raceInfoReceived", source, raceId, race.info or race)
end)

-- Event: Player requests to join race
RegisterNetEvent("rahe-racing:server:raceJoinRequested")
AddEventHandler("rahe-racing:server:raceJoinRequested", function(raceId, vehicleModel)
  local source = source
  local identifier = getPlayerIdentifier(source)
  local race = activeRaces[raceId]

  -- Check fee
  local fee = race.participationFee
  if fee > 0 then
    local money = getPlayerMoney(source)
    if money < fee then
      notifyPlayer(source, svConfig.translations.TEXT_CHAT_NOTIFICATION_NOT_ENOUGH_MONEY)
      return
    end
  end

  -- Check class
  local raceClass = race.class
  if raceClass ~= "" then
    local vehicleClass = getVehicleClassFromHash(vehicleModel)
    if vehicleClass ~= raceClass then
      notifyPlayer(source, svConfig.translations.TEXT_CHAT_NOTIFICATION_WRONG_CLASS)
      return
    end
  end

  -- Check rating
  local rating = getPlayerRating(source)
  if rating == "ERROR" then
    notifyPlayer(source, svConfig.translations.TEXT_CHAT_NOTIFICATION_NOT_IDENTIFIER)
    return
  end

  -- Check countdown
  if race.countdownStarted then
    notifyPlayer(source, svConfig.translations.TEXT_CHAT_NOTIFICATION_COUNTDOWN_STARTED)
    return
  end

  -- Check duplicate join
  for _, player in ipairs(race.players) do
    if player.identifier == identifier then return end
  end

  -- Deduct fee
  if fee > 0 then
    removePlayerMoney(source, fee)
  end

  -- Add player
  local playerData = {
    id = source,
    identifier = identifier,
    alias = getPlayerRacingAlias(source),
    status = PLAYER_STATUS_JOINED,
    rating = rating,
    result = nil
  }
  table.insert(race.players, playerData)
  race.playerAliases[source] = getPlayerRacingAlias(source)
  TriggerClientEvent("rahe-racing:client:raceJoined", source, raceId)
end)

-- Event: Player finished race
RegisterNetEvent("rahe-racing:server:playerFinishedRace")
AddEventHandler("rahe-racing:server:playerFinishedRace", function(raceId, bestLapTime, vehicleModel, vehicleName)
  local source = source
  local race = activeRaces[raceId]
  local alias = getPlayerRacingAlias(source)
  local now = GetGameTimer()
  local totalTime = now - race.startTime

  if race.type == "SPRINT" then
    bestLapTime = totalTime
  end

  local totalTimeString = getTimeFromMilliseconds(totalTime)
  local finishedCount = getFinishedPlayersAmount(race) + 1
  setPlayerRaceResult(race, totalTime, totalTimeString, finishedCount, source, bestLapTime, getTimeFromMilliseconds(bestLapTime), vehicleModel, vehicleName)

  -- Notify all players
  for _, player in ipairs(race.players) do
    if player.id == source then
      notifyPlayer(player.id, string.format(svConfig.translations.TEXT_CHAT_NOTIFICATION_YOU_FINISHED, totalTimeString))
    else
      notifyPlayer(player.id, string.format(svConfig.translations.TEXT_CHAT_NOTIFICATION_OTHER_FINISHED, alias, totalTimeString))
    end
  end

  -- Handle prizes for first
  if finishedCount == 1 then
    race.finishTime = now
    local totalFee = race.participationFee * #race.players
    if totalFee > 0 then
      givePlayerMoney(source, totalFee)
      notifyPlayer(source, string.format(svConfig.translations.TEXT_CHAT_NOTIFICATION_FINISHED_RACE_AS_WINNER, totalFee))
    end
    race.first = alias
  elseif finishedCount == 2 then
    race.second = alias
  elseif finishedCount == 3 then
    race.third = alias
  end

  TriggerClientEvent("rahe-racing:client:hideLeaderboard", source)
end)

-- Set player result in race
function setPlayerRaceResult(race, finishTime, finishTimeString, position, playerId, bestTime, bestTimeString, vehicleModel, vehicleModelLabel)
  local result = {
    bestTime = bestTime,
    bestTimeString = bestTimeString,
    finishTime = finishTime,
    finishTimeString = finishTimeString,
    finishPosition = position,
    vehicleModel = vehicleModel,
    vehicleModelLabel = vehicleModelLabel
  }

  for _, player in ipairs(race.players) do
    if player.id == playerId then
      player.status = PLAYER_STATUS_FINISHED
      player.result = result
      break
    end
  end
end

-- Event: Player left race
RegisterNetEvent("rahe-racing:server:playerLeftRace")
AddEventHandler("rahe-racing:server:playerLeftRace", function(raceId)
  local source = source
  local race = activeRaces[raceId]
  if not race then return end

  for _, player in ipairs(race.players) do
    if player.id == source then
      player.status = PLAYER_STATUS_EXITED
      break
    end
  end
end)

-- Event: Receive player race status (for leaderboard)
RegisterNetEvent("rahe-racing:server:receivePlayerRaceStatus")
AddEventHandler("rahe-racing:server:receivePlayerRaceStatus", function(raceId, checkpointNum, distToCp)
  local source = source
  local status = { currentCheckpoint = checkpointNum, distanceToCheckpoint = distToCp }
  local statuses = playerRaceStatuses[raceId]
  if statuses then
    statuses[source] = status
  end
end)

-- Leaderboard update thread: Sort and send positions every 2s
CreateThread(function()
  while true do
    for raceId, race in pairs(activeRaces) do
      local statuses = playerRaceStatuses[raceId]
      local sortedPlayers = {}
      if next(statuses) then
        -- Sort by distance to checkpoint (closest first)
        for playerId, status in pairs(statuses) do
          table.insert(sortedPlayers, {
            cid = playerId,
            alias = race.playerAliases[playerId],
            currentCheckpoint = status.currentCheckpoint,
            distanceToCheckpoint = status.distanceToCheckpoint
          })
        end
        sort_by_values(sortedPlayers)  -- Assumed sort function by distance

        local positions = {}
        for pos, data in pairs(sortedPlayers) do
          positions[data.cid] = pos
        end

        for _, player in pairs(race.players) do
          local result = player.result
          if not result and player.status ~= PLAYER_STATUS_EXITED then
            TriggerClientEvent("rahe-racing:client:receiveSortedLeaderboard", player.id, sortedPlayers, positions[player.id], getTableLength(race.playerAliases), race.first, race.second, race.third)
          end
        end
      end
    end
    Wait(2000)
  end
end)

-- Helper: Check if race has remaining active players
function doesRaceHaveRemainingPlayers(race)
  -- Implementation: Check if all players finished or exited
  for _, player in ipairs(race.players) do
    if player.status == PLAYER_STATUS_RACING then return true end
  end
  return false
end

-- Helper: Get number of finished players
function getFinishedPlayersAmount(race)
  local count = 0
  for _, player in ipairs(race.players) do
    if player.result then count = count + 1 end
  end
  return count
end

-- Helper: Get table length
function getTableLength(tbl)
  local count = 0
  for _ in pairs(tbl) do count = count + 1 end
  return count
end

-- Helper: Sort table by values (assumed for leaderboards, sorts ascending by distanceToCheckpoint)
function sort_by_values(tbl)
  table.sort(tbl, function(a, b) return a.distanceToCheckpoint < b.distanceToCheckpoint end)
end

-- Helper: Get time string from ms
function getTimeFromMilliseconds(ms)
  local seconds = ms / 1000
  local minutes = math.floor(seconds / 60)
  local secs = seconds % 60
  return string.format("%d:%05.2f", minutes, secs)
end

-- Other helpers (assumed defined elsewhere):
-- generateCompetition(data) - Loads from DB and calls createCompetitionRace
-- loadCompetitions() - Refreshes active competitions
-- getTrackById(id) - DB query for track
-- getPlayerIdentifier(player) - Gets license/identifier
-- getPlayerMoney(player) - Gets cash/bank
-- removePlayerMoney(player, amount)
-- givePlayerMoney(player, amount)
-- notifyPlayer(player, message) - Chat or notification
-- getPlayerRating(player) - From DB
-- getPlayerRacingAlias(player) - From DB/state
-- getVehicleClassFromHash(hash) - GTA vehicle class
-- createEvent(identifier, message) - Discord webhook or log