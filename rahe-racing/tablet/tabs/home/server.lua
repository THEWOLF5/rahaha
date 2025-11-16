-- RAHE Racing Server Tabs & Events.lua (Deobfuscated)
-- Handles tab data requests (home tab), profile creation, player stats, events logging.
-- Integrates with MySQL for user settings, results, events; assumes svConfig for defaults.

local defaultTab = "home"

-- Event: Request tab data
RegisterNetEvent("rahe-racing:server:tabDataRequested")
AddEventHandler("rahe-racing:server:tabDataRequested", function(tab)
  local source = source
  createProfileIfNeeded(source)

  if tab == defaultTab then
    loadHomeTabData(source)
  end
end)

-- Load home tab data: stats + events
function loadHomeTabData(source)
  local data = {}
  data.stats = getPlayerStats(source)
  data.events = getEvents()

  TriggerClientEvent("rahe-racing:client:tabDataReceived", source, defaultTab, data)
end

-- Create profile if needed (default alias)
function createProfileIfNeeded(source)
  local alias = getPlayerRacingAlias(source)
  if alias == "-" then
    local identifier = getPlayerIdentifier(source)
    MySQL.query.await("INSERT INTO ra_racing_user_settings (player_identifier, alias) VALUES (?, ?)", {
      identifier,
      string.format(svConfig.translations.TEXT_PROFILE_DEFAULT_NAME, math.random(1000, 9999))
    })
    updateUserDataCache()
    updateSharedData(source)
  end
end

-- Get player stats: latest position, days since last race, total races
function getPlayerStats(source)
  local identifier = getPlayerIdentifier(source)
  local latest = MySQL.query.await("SELECT position, TIMESTAMPDIFF(DAY, finished_at, CURRENT_TIMESTAMP()) AS days_ago FROM ra_racing_results WHERE player_identifier = ? ORDER BY finished_at DESC LIMIT 1", { identifier })[1]
  local total = MySQL.query.await("SELECT SUM(1) AS count FROM ra_racing_results WHERE player_identifier = ?", { identifier })[1]

  return {
    latestPosition = latest.position,
    lastRace = latest.days_ago,
    totalRaces = total.count
  }
end

-- SQL for recent events (last 6, with aliases/pics/ratings)
local eventsQuery = [[
    SELECT
        bre.text,
        brus.alias,
        brus.profile_picture,
        brus.rating,
        TIMESTAMPDIFF(HOUR, bre.created_at, CURRENT_TIMESTAMP()) AS hours_ago
    FROM ra_racing_events bre
        LEFT JOIN ra_racing_user_settings brus ON bre.player_identifier = brus.player_identifier
    ORDER BY bre.created_at DESC LIMIT 6
]]

-- Get recent events
function getEvents()
  return MySQL.query.await(eventsQuery, {})
end

-- Create event log entry
function createEvent(identifier, text)
  MySQL.query.await("INSERT INTO ra_racing_events (player_identifier, text) VALUES (?, ?)", { identifier, text })
end

-- Other helpers (assumed defined elsewhere):
-- getPlayerRacingAlias(source) - From DB/state, returns "-" if unset
-- getPlayerIdentifier(source) - License/hex
-- updateUserDataCache() - Refresh global cache
-- updateSharedData(source) - Client refresh