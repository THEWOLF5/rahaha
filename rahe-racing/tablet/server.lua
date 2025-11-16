-- RAHE Racing Server Initial Load & Utils.lua (Deobfuscated)
-- Handles initial data load on tablet open, shared/restriction data, tab requests, race checks, time formatting, table utils.
-- Calls tab loaders; assumes globals like playerRaceStatus, svConfig; integrates with MySQL/client events.

-- Event: Load initial data (on first open)
RegisterNetEvent("rahe-racing:server:loadInitialData")
AddEventHandler("rahe-racing:server:loadInitialData", function()
  local source = source
  createProfileIfNeeded(source)
  updateSharedData(source)
  updateRestrictionsData(source)
  loadHomeTabData(source)
  loadLeaderboardTabData(source)
  loadProfileTabData(source)
  loadRaceTabData(source)
  loadTracksTabData(source)
end)

-- Event: Tab data requested (update shared on any tab)
RegisterNetEvent("rahe-racing:server:tabDataRequested")
AddEventHandler("rahe-racing:server:tabDataRequested", function(tab)
  local source = source
  updateSharedData(source)
end)

-- Update shared data (alias + rating to client)
function updateSharedData(source)
  TriggerClientEvent("rahe-racing:client:sharedDataReceived", source, {
    alias = getPlayerRacingAlias(source),
    rating = getPlayerRating(source)
  })
end

-- Update restrictions data (permissions to client)
function updateRestrictionsData(source)
  TriggerClientEvent("rahe-racing:client:restrictionDataReceived", source, {
    isTrackCreationAllowed = canPlayerCreateTracks(source),
    isCompetitionCreationAllowed = canPlayerCreateCompetitions(source)
  })
end

-- Can player create tracks? (config: unrestricted, rating >= threshold, or whitelisted ID)
function canPlayerCreateTracks(source)
  if not svConfig.isTrackCreationRestricted then
    return true
  end

  local restrictionType = svConfig.trackRestrictionType
  if restrictionType == "RATING" then
    return getPlayerRating(source) >= svConfig.trackRestrictionRating
  elseif restrictionType == "IDENTIFIER" then
    local identifier = getPlayerIdentifier(source)
    for _, allowedId in ipairs(svConfig.trackRestrictionIdentifiers) do
      if allowedId == identifier then
        return true
      end
    end
    return false
  end
end

-- Can player create competitions? (default: rating >= 1750 or whitelisted ID)
function canPlayerCreateCompetitions(source)
  if not svConfig.isCompetitionCreationRestricted then
    return getPlayerRating(source) >= 1750
  end

  local identifier = getPlayerIdentifier(source)
  for _, allowedId in ipairs(svConfig.competitionRestrictionIdentifiers) do
    if allowedId == identifier then
      return true
    end
  end
  return false
end

-- Set player active tab (client event)
function setPlayerActiveTab(source, tab)
  TriggerClientEvent("rahe-racing:client:newActiveTab", source, tab)
end

-- Does race have remaining players? (counts racing status)
function doesRaceHaveRemainingPlayers(race)
  local count = 0
  for _, player in ipairs(race.players) do
    if player.status == PLAYER_STATUS_RACING then
      count = count + 1
    end
  end
  return count > 0
end

-- Get finished players amount
function getFinishedPlayersAmount(race)
  local count = 0
  for _, player in ipairs(race.players) do
    if player.status and player.status == PLAYER_STATE_FINISHED then
      count = count + 1
    end
  end
  return count
end

-- Group results by race_id
function getResultsSortedByRaceId(results)
  local grouped = {}
  for _, result in ipairs(results) do
    local raceId = result.race_id
    if not grouped[raceId] then
      grouped[raceId] = {}
    end
    grouped[raceId][result.position] = result.alias
  end
  return grouped
end

-- Get race time data (formatted "X hours/days/weeks ago")
function getRaceTimeData(hoursAgo)
  local data = {}
  local weeks = math.floor(hoursAgo / 168)
  local days = math.floor(hoursAgo / 24)
  local hours = hoursAgo % 24

  if weeks > 0 then
    data.timeType = 3
    local label = weeks > 1 and svConfig.translations.TIME_WEEKS_PLURAL or svConfig.translations.TIME_WEEKS_SINGULAR
    data.timeString = weeks .. " " .. label .. " " .. svConfig.translations.TEXT_TABLET_TIME_AGO
  elseif days > 0 then
    data.timeType = 2
    local label = days > 1 and svConfig.translations.TIME_DAYS_PLURAL or svConfig.translations.TIME_DAYS_SINGULAR
    data.timeString = days .. " " .. label .. " " .. svConfig.translations.TEXT_TABLET_TIME_AGO
  else
    data.timeType = 1
    local label = hours > 1 and svConfig.translations.TIME_HOURS_PLURAL or svConfig.translations.TIME_HOURS_SINGULAR
    data.timeString = hours .. " " .. label .. " " .. svConfig.translations.TEXT_TABLET_TIME_AGO
  end

  return data
end

-- Math.average (simple array avg)
math.average = function(array)
  local sum = 0
  for _, value in ipairs(array) do
    sum = sum + value
  end
  local len = #array
  return len ~= 0 and sum / len or "-"
end

-- Sort by values (checkpoint descending, distance ascending)
function sort_by_values(tbl)
  table.sort(tbl, function(a, b)
    if a.currentCheckpoint ~= b.currentCheckpoint then
      return a.currentCheckpoint > b.currentCheckpoint
    end
    return a.distanceToCheckpoint < b.distanceToCheckpoint
  end)
  return tbl
end

-- Get table length
function getTableLength(tbl)
  local count = 0
  for _ in pairs(tbl) do
    count = count + 1
  end
  return count
end

-- Get player racing alias
function getPlayerRacingAlias(source)
  local result = MySQL.query.await("SELECT alias FROM ra_racing_user_settings WHERE player_identifier = ?", { getPlayerIdentifier(source) })
  local alias = next(result)
  if not alias then
    return "-"
  end
  return result[1].alias
end

-- Format ms to time string
function getTimeFromMilliseconds(ms)
  local seconds = ms / 1000.0
  local minutes = math.floor(seconds / 60.0)
  local secs = seconds - (60.0 * minutes)
  return string.format("%02d:%06.3f", minutes, secs)
end

-- Dump table (pretty-print recursive)
function DumpTable(tbl, indent)
  if indent == nil then indent = 0 end
  local result = ""
  if type(tbl) == "table" then
    local indentStr = string.rep("    ", indent)
    result = "{\n"
    for k, v in pairs(tbl) do
      local keyStr = type(k) ~= "number" and ("\"" .. k .. "\"") or k
      result = result .. indentStr .. "[" .. keyStr .. "] = " .. DumpTable(v, indent + 1) .. ",\n"
    end
    result = string.rep("    ", indent) .. "}"
    return result
  else
    return tostring(tbl)
  end
end