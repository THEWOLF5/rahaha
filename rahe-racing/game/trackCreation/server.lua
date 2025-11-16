-- RAHE Racing Server Tracks.lua (Deobfuscated)
-- Manages track data: caching, creation, deletion, search, tagging (new/popular/legendary).
-- Uses oxmysql for DB; assumes svConfig, clConfig, events from main server/client.

local cachedTracks = {}  -- Full track data { id, name, checkpoints, objects, etc. }
local cachedTracksMinified = {}  -- Minified { id, name, type, creator_identifier, profile_picture }

-- SQL for full tracks (with profile pic)
local fullTracksQuery = [[
    SELECT
        brt.*,
        brus.profile_picture
    FROM ra_racing_tracks brt
	    LEFT JOIN ra_racing_user_settings brus ON brt.creator_identifier = brus.player_identifier
    WHERE is_deleted = 0
]]

-- SQL for minified tracks
local minifiedTracksQuery = [[
    SELECT
	    brt.id,
	    brt.creator_identifier,
	    brt.type,
        brt.name,
        brt.description,
        brus.profile_picture
    FROM ra_racing_tracks brt
	    LEFT JOIN ra_racing_user_settings brus ON brt.creator_identifier = brus.player_identifier
    WHERE is_deleted = 0
]]

-- Thread: Load cached tracks on resource start
CreateThread(function()
  MySQL.query(fullTracksQuery, {}, function(tracks)
    cachedTracks = tracks
  end)

  MySQL.query(minifiedTracksQuery, {}, function(minified)
    cachedTracksMinified = minified
    createTrackTags()
  end)
end)

-- Create tags: new (last 2 days), legendary (top 5 all-time), popular (top 5 last 5 days)
function createTrackTags()
  local recentTracks = MySQL.query.await("SELECT * FROM ra_racing_tracks WHERE created_at > CURRENT_TIMESTAMP() - INTERVAL 2 DAY AND is_deleted = 0")
  local allTimeTop = MySQL.query.await("SELECT track_id, COUNT(track_id) AS count FROM ra_racing_results brr INNER JOIN ra_racing_tracks brt ON brr.track_id = brt.id AND brt.is_deleted = 0 GROUP BY track_id ORDER BY COUNT DESC LIMIT 5")
  local recentTop = MySQL.query.await("SELECT track_id, COUNT(track_id) AS count FROM ra_racing_results brr INNER JOIN ra_racing_tracks brt ON brr.track_id = brt.id WHERE finished_at > CURRENT_TIMESTAMP() - INTERVAL 5 DAY AND brt.is_deleted = 0 GROUP BY track_id ORDER BY COUNT DESC LIMIT 5")

  -- Tag new tracks
  for _, track in ipairs(recentTracks) do
    local minified = getMinifiedTrackById(track.id)
    minified.newTag = true
  end

  -- Tag legendary (all-time top, skip new)
  for _, row in ipairs(allTimeTop) do
    local minified = getMinifiedTrackById(row.track_id)
    if not minified.newTag then
      minified.legendaryTag = true
    end
  end

  -- Tag popular (recent top, skip new/legendary)
  for _, row in ipairs(recentTop) do
    local minified = getMinifiedTrackById(row.track_id)
    if not minified.newTag and not minified.legendaryTag then
      minified.popularTag = true
    end
  end
end

-- Event: Finish track recording (insert new track)
RegisterNetEvent("rahe-racing:server:finishTrackRecording")
AddEventHandler("rahe-racing:server:finishTrackRecording", function(checkpoints, objects, name, description, trackType)
  local source = source
  local identifier = getPlayerIdentifier(source)

  MySQL.query("INSERT INTO ra_racing_tracks (creator_identifier, name, description, type, checkpoints, objects) VALUES (?, ?, ?, ?, ?, ?)", {
    identifier, name, description, trackType,
    json.encode(checkpoints),
    json.encode(objects)
  }, function(insertResult)
    local profileData = getProfileData(source)
    local newTrack = {
      id = insertResult.insertId,
      creator_identifier = identifier,
      name = name,
      description = description,
      type = trackType,
      checkpoints = json.encode(checkpoints),
      objects = json.encode(objects),
      newTag = true,
      profile_picture = profileData.profile_picture
    }
    table.insert(cachedTracks, newTrack)

    local newMinified = {
      id = insertResult.insertId,
      creator_identifier = identifier,
      name = name,
      description = description,
      type = trackType,
      newTag = true,
      profile_picture = profileData.profile_picture
    }
    table.insert(cachedTracksMinified, newMinified)

    createEvent(identifier, string.format(svConfig.translations.TEXT_TABLET_EVENT_NEW_TRACK, name))
    loadTracksTabData(source)
    setPlayerActiveTab(source, "tracks")
  end)
end)

-- Event: Delete track
RegisterNetEvent("rahe-racing:server:deleteTrack")
AddEventHandler("rahe-racing:server:deleteTrack", function(trackId)
  local source = source
  exports.oxmysql:execute("DELETE FROM ra_racing_tracks WHERE id = @id", { id = trackId }, function()
    -- Refresh client lists
    TriggerClientEvent("rahe-racing:client:refreshTracks", source, getAllRaces(source))
    TriggerClientEvent("rahe-racing:client:refreshUserTracks", source, getUserTracks(source))
  end)
end)

-- Event: Search tracks
RegisterNetEvent("rahe-racing:server:searchTrack")
AddEventHandler("rahe-racing:server:searchTrack", function(data)
  local source = source
  local tracks, total = searchTracks(data.trackName)
  TriggerClientEvent("rahe-racing:client:refreshTracks", source, tracks, total)
end)

-- Event: Search user tracks
RegisterNetEvent("rahe-racing:server:searchUserTrack")
AddEventHandler("rahe-racing:server:searchUserTrack", function(data)
  local source = source
  local tracks, total = searchUserTracks(data.trackName)
  TriggerClientEvent("rahe-racing:client:refreshUserTracks", source, tracks, total)
end)

-- Get full track by ID (cache or query)
function getTrackById(id)
  for _, track in pairs(cachedTracks) do
    if track.id == tonumber(id) then return track end
  end

  local track = MySQL.query.await("SELECT * FROM ra_racing_tracks WHERE id = ?", { id })
  table.insert(cachedTracks, track)
  return track
end

-- Get minified track by ID (cache only)
function getMinifiedTrackById(id)
  for _, track in pairs(cachedTracksMinified) do
    if track.id == tonumber(id) then return track end
  end
  return nil
end

-- Search all tracks by name
function searchTracks(name)
  local query = [[
    SELECT DISTINCT race_tracks.*,
    ifnull(users.racing_alias, users.name) AS creatorName
    FROM race_tracks LEFT JOIN users ON users.hex_id = race_tracks.creator WHERE race_tracks.name LIKE @name
  ]]
  local params = { ["@name"] = "%" .. name .. "%" }
  local results = exports.oxmysql:executeSync(query, params)
  return results or {}
end

-- Search user tracks by name
function searchUserTracks(name, source)  -- Note: source not used in query; assume per-player
  local query = [[
    SELECT DISTINCT
        race_tracks.*,
        ifnull(users.racing_alias, users.name) AS creatorName
        FROM race_tracks LEFT JOIN users ON users.hex_id = race_tracks.creator WHERE creator = @creator AND race_tracks.name LIKE @name
  ]]
  local params = {
    ["@creator"] = GetPlayerIdentifier(source, 0),
    ["@name"] = "%" .. name .. "%"
  }
  local results = exports.oxmysql:executeSync(query, params)
  return results or {}
end

-- Get user tracks (all by creator)
function getUserTracks(source)
  local query = [[
    SELECT DISTINCT race_tracks.*,
    ifnull(users.racing_alias, users.name) AS creatorName FROM race_tracks LEFT JOIN users ON users.hex_id = race_tracks.creator WHERE creator = @creator
  ]]
  local params = { ["@creator"] = GetPlayerIdentifier(source, 0) }
  local results = exports.oxmysql:executeSync(query, params)
  return results or {}
end

-- Helper: Get all races (assumed function, not in snippet)
function getAllRaces(source)
  -- Likely returns cachedTracksMinified or similar; stub
  return cachedTracksMinified, #cachedTracksMinified
end

-- Other helpers (assumed):
-- getProfileData(source) - Returns { profile_picture }
-- createEvent(identifier, message) - Discord/log
-- loadTracksTabData(source) - Client refresh
-- setPlayerActiveTab(source, tab) - NUI state