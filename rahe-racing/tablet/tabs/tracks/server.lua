-- RAHE Racing Server Tracks Tab.lua (Deobfuscated)
-- Handles tracks tab data: Loading all/user tracks, filtering, search, info/details, preview, location waypoint, deletion (soft).
-- Uses cachedTracksMinified for quick loads; queries for details/stats.

local tracksTab = "tracks"

-- Event: Request tab data
RegisterNetEvent("rahe-racing:server:tabDataRequested")
AddEventHandler("rahe-racing:server:tabDataRequested", function(tab)
  local source = source
  if tab == tracksTab then
    loadTracksTabData(source)
  end
end)

-- Load tracks tab data (all minified)
function loadTracksTabData(source)
  local data = { tracks = cachedTracksMinified }
  TriggerClientEvent("rahe-racing:client:tabDataReceived", source, tracksTab, data)
end

-- Event: Filtered tracks requested (all vs. user)
RegisterNetEvent("rahe-racing:server:filteredTracksRequested")
AddEventHandler("rahe-racing:server:filteredTracksRequested", function(status)
  local source = source
  if status then
    loadTracksTabData(source)
    return
  end

  local identifier = getPlayerIdentifier(source)
  local userTracks = {}
  for _, track in ipairs(cachedTracksMinified) do
    if track.creator_identifier == identifier then
      table.insert(userTracks, track)
    end
  end

  local data = { tracks = userTracks }
  TriggerClientEvent("rahe-racing:client:tabDataReceived", source, tracksTab, data)
end)

-- SQL for track best times/leaderboard
local trackBestTimesQuery = [[
  SELECT
    brr.best_time,
	brr.best_time_string,
	brr.player_identifier,
	brus.alias,
	brus.profile_picture,
	brr.vehicle_model_name,
	brr.vehicle_class,
	DATE_FORMAT(brr.finished_at, '%d.%m.%Y') AS finished_at
FROM (SELECT id, MIN(best_time) AS best_time, player_identifier FROM ra_racing_results WHERE track_id = ? AND best_time != 7200000 GROUP BY player_identifier) t
	LEFT JOIN ra_racing_results brr ON brr.best_time = t.best_time
	LEFT JOIN ra_racing_user_settings brus ON brus.player_identifier = brr.player_identifier
ORDER BY brr.best_time ASC
]]

-- SQL for race count on track
local trackRaceCountQuery = "SELECT COUNT(id) AS race_count FROM ra_racing_races WHERE track_id = ?"

-- SQL for all results on track
local trackResultsQuery = "SELECT * FROM ra_racing_results WHERE track_id = ?"

-- SQL for unique participants on track
local trackParticipantsQuery = "SELECT 1 FROM ra_racing_results WHERE track_id = ? GROUP BY player_identifier"

-- Event: Load track info
RegisterNetEvent("rahe-racing:server:loadTrackInfo")
AddEventHandler("rahe-racing:server:loadTrackInfo", function(trackId)
  local source = source
  local track = getTrackById(trackId)
  local bestTimes = MySQL.query.await(trackBestTimesQuery, { trackId })
  local raceCount = MySQL.query.await(trackRaceCountQuery, { trackId })[1]
  local allResults = MySQL.query.await(trackResultsQuery, { trackId })
  local uniqueParticipants = MySQL.query.await(trackParticipantsQuery, { trackId })

  local finishedCount = 0
  for _, result in ipairs(allResults) do
    if result.position ~= nil then
      finishedCount = finishedCount + 1
    end
  end

  local trackInfo = {
    id = track.id,
    name = track.name,
    description = track.description,
    creator_identifier = track.creator_identifier,
    isTrackOwner = track.creator_identifier == getPlayerIdentifier(source),
    checkpointCount = #json.decode(track.checkpoints),
    objectCount = #json.decode(track.objects),
    type = track.type,
    leaderBoard = bestTimes,
    raceCount = raceCount.race_count or 0,
    finishPercentage = #allResults > 0 and math.floor((finishedCount / #allResults) * 100) or 0,
    participants = #uniqueParticipants
  }

  TriggerClientEvent("rahe-racing:client:trackInfoLoaded", source, trackInfo)
end)

-- Event: Track search submitted
RegisterNetEvent("rahe-racing:server:trackSearchSubmitted")
AddEventHandler("rahe-racing:server:trackSearchSubmitted", function(searchText, allTracks)
  local source = source
  local identifier = getPlayerIdentifier(source)
  local filteredTracks = {}

  for _, track in ipairs(cachedTracksMinified) do
    if string.find(string.lower(track.name), string.lower(searchText)) then
      if allTracks or track.creator_identifier == identifier then
        table.insert(filteredTracks, track)
      end
    end
  end

  local data = { tracks = filteredTracks }
  TriggerClientEvent("rahe-racing:client:tabDataReceived", source, tracksTab, data)
end)

-- Event: Preview track
RegisterNetEvent("rahe-racing:server:previewTrack")
AddEventHandler("rahe-racing:server:previewTrack", function(trackId)
  local source = source
  local track = getTrackById(trackId)
  local checkpoints = json.decode(track.checkpoints)
  TriggerClientEvent("rahe-racing:client:setTrackPreview", source, checkpoints)
  TriggerClientEvent("rahe-racing:client:infoNotification", source, svConfig.translations.NOTIFICATION_TABLET_INFO_TRACK_PREVIEW, 5000)
end)

-- Event: Set track location
RegisterNetEvent("rahe-racing:server:setTrackLocation")
AddEventHandler("rahe-racing:server:setTrackLocation", function(trackId)
  local source = source
  local track = getTrackById(trackId)
  local checkpoints = json.decode(track.checkpoints)
  local startCoords = checkpoints[1].coords
  TriggerClientEvent("rahe-racing:client:setTrackStartLocation", source, startCoords)
  TriggerClientEvent("rahe-racing:client:infoNotification", source, svConfig.translations.NOTIFICATION_TABLET_INFO_TRACK_START_POINT, 5000)
end)

-- Event: Track deletion requested
RegisterNetEvent("rahe-racing:server:trackDeletionRequested")
AddEventHandler("rahe-racing:server:trackDeletionRequested", function(trackId)
  local source = source
  local track = getMinifiedTrackById(trackId)
  if track.creator_identifier ~= getPlayerIdentifier(source) then
    return
  end

  deleteTrack(trackId)
  loadTracksTabData(source)
  TriggerClientEvent("rahe-racing:client:infoNotification", source, string.format(svConfig.translations.NOTIFICATION_TABLET_INFO_TRACK_DELETED, track.name), 7000)
end)

-- Soft delete track and remove from caches
function deleteTrack(trackId)
  MySQL.query.await("UPDATE ra_racing_tracks SET is_deleted = 1 WHERE id = ?", { trackId })

  for i, track in ipairs(cachedTracks) do
    if track.id == trackId then
      table.remove(cachedTracks, i)
      break
    end
  end

  for i, track in ipairs(cachedTracksMinified) do
    if track.id == trackId then
      table.remove(cachedTracksMinified, i)
      break
    end
  end
end

-- Other helpers (assumed):
-- getPlayerIdentifier(source) - License/hex
-- getTrackById(id) / getMinifiedTrackById(id) - From tracks module
-- cachedTracksMinified - Global cache