-- RAHE Racing Server Leaderboard & Ratings.lua (Deobfuscated)
-- Handles leaderboard tab data, player stats, rating tiers, elo updates, and caching.
-- Integrates with MySQL for user settings/results; assumes svConfig for labels.

local leaderboardTab = "leaderboard"
local userDataCache = {}  -- Cached {player_identifier, alias, rating}

-- Event: Request tab data
RegisterNetEvent("rahe-racing:server:tabDataRequested")
AddEventHandler("rahe-racing:server:tabDataRequested", function(tab)
  local source = source
  if tab == leaderboardTab then
    loadLeaderboardTabData(source)
  end
end)

-- Load leaderboard tab data
function loadLeaderboardTabData(source)
  local data = {}
  data.leaderboardEntries = getLeaderboard()

  TriggerClientEvent("rahe-racing:client:tabDataReceived", source, leaderboardTab, data)
end

-- Get player stats (latest pos, days ago, total races)
function getPlayerStats(source)
  local identifier = getPlayerIdentifier(source)
  local latest = MySQL.query.await("SELECT position, TIMESTAMPDIFF(DAY, finished_at, CURRENT_TIMESTAMP()) AS days_ago FROM ra_racing_results WHERE player_identifier = ? ORDER BY finished_at DESC LIMIT 1", { identifier })[1]
  local total = MySQL.query.await("SELECT SUM(1) AS count FROM ra_racing_results WHERE player_identifier = ?", { identifier })[1]

  return {
    latestPosition = latest and latest.position or "-",
    lastRace = latest and latest.days_ago or "-",
    totalRaces = total and total.count or "-"
  }
end

-- SQL for leaderboard base data
local leaderboardBaseQuery = [[
    SELECT
        t.*
    FROM
    (SELECT
        brres.player_identifier,
        brres.position,
        brrac.is_competition
    FROM ra_racing_results brres
         LEFT JOIN ra_racing_tracks tr ON tr.id = brres.track_id
         LEFT JOIN ra_racing_races brrac ON brrac.id = brres.race_id) t
]]

-- Get full leaderboard: Joins users, aggregates races/positions, adds labels
function getLeaderboard()
  local users = MySQL.query.await("SELECT * FROM ra_racing_user_settings ORDER BY rating DESC", {})
  local results = MySQL.query.await(leaderboardBaseQuery, {})

  local playerAggregates = {}
  for _, result in ipairs(results) do
    local identifier = result.player_identifier
    if not playerAggregates[identifier] then
      playerAggregates[identifier] = {
        normalRaces = 0,
        competitionRaces = 0,
        positions = {}
      }
    end
    if result.is_competition == 1 then
      playerAggregates[identifier].competitionRaces = playerAggregates[identifier].competitionRaces + 1
    else
      playerAggregates[identifier].normalRaces = playerAggregates[identifier].normalRaces + 1
    end
    table.insert(playerAggregates[identifier].positions, result.position)
  end

  local leaderboard = {}
  for _, user in ipairs(users) do
    local identifier = user.player_identifier
    local aggregates = playerAggregates[identifier]
    user.ratingLevelLabel = getRatingLevelLabel(user.rating)

    if aggregates and next(aggregates.positions) then
      user.competitionRaces = aggregates.competitionRaces
      user.normalRaces = aggregates.normalRaces
      user.avgPosition = string.format("%.1f", math.average(aggregates.positions))
      table.insert(leaderboard, user)
    end
  end

  return leaderboard
end

-- Get rating tier label
function getRatingLevelLabel(rating)
  if rating >= 2100 then
    return svConfig.translations.TEXT_TABLET_DRIVER_LEVEL_2100
  elseif rating >= 2000 then
    return svConfig.translations.TEXT_TABLET_DRIVER_LEVEL_2000
  elseif rating >= 1850 then
    return svConfig.translations.TEXT_TABLET_DRIVER_LEVEL_1850
  elseif rating >= 1750 then
    return svConfig.translations.TEXT_TABLET_DRIVER_LEVEL_1750
  elseif rating >= 1600 then
    return svConfig.translations.TEXT_TABLET_DRIVER_LEVEL_1600
  elseif rating >= 1500 then
    return svConfig.translations.TEXT_TABLET_DRIVER_LEVEL_1500
  elseif rating >= 1400 then
    return svConfig.translations.TEXT_TABLET_DRIVER_LEVEL_1400
  else
    return svConfig.translations.TEXT_TABLET_DRIVER_LEVEL_1
  end
end

-- Get player rating from cache
function getPlayerRating(source)
  local identifier = getPlayerIdentifier(source)
  for _, user in ipairs(userDataCache) do
    if user.player_identifier == identifier then
      return user.rating
    end
  end
  return "ERROR"
end

-- Event: Ratings updated (post-race elo changes)
AddEventHandler("rahe-racing:server:ratingsUpdated", function(raceId, players)
  for _, player in ipairs(players) do
    local eloChange = player.eloChange
    if eloChange ~= 0 then
      MySQL.query.await("UPDATE ra_racing_results SET rating_gain = ? WHERE race_id = ? AND player_identifier = ?", {
        eloChange, raceId, player.name  -- Note: player.name likely identifier
      })
    end

    -- Check for tier up
    local tierThreshold = nil
    if player.eloPre < 1500 and player.eloPost >= 1500 then tierThreshold = 1500
    elseif player.eloPre < 1600 and player.eloPost >= 1600 then tierThreshold = 1600
    elseif player.eloPre < 1700 and player.eloPost >= 1700 then tierThreshold = 1700
    elseif player.eloPre < 1800 and player.eloPost >= 1800 then tierThreshold = 1800
    elseif player.eloPre < 1900 and player.eloPost >= 1900 then tierThreshold = 1900
    elseif player.eloPre < 2000 and player.eloPost >= 2000 then tierThreshold = 2000
    end

    if tierThreshold then
      createEvent(player.name, string.format(svConfig.translations.TEXT_TABLET_EVENT_NEW_RATING_TIER, tierThreshold))
    end
  end

  updateUserDataCache()
end)

-- Thread: Initial cache load
CreateThread(function()
  updateUserDataCache()
end)

-- Update user data cache
function updateUserDataCache()
  userDataCache = MySQL.query.await("SELECT player_identifier, alias, rating FROM ra_racing_user_settings", {})
end

-- Other helpers (assumed):
-- getPlayerIdentifier(source) - License/hex
-- math.average(table) - Custom avg func (sum / #table)
-- createEvent(identifier, text) - Log/discord