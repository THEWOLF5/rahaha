-- RAHE Racing Server Races Tab.lua (Deobfuscated)
-- Handles races tab data: Recent/finished races, player-specific filters, search, leaderboards.
-- Queries DB for races/results; assumes svConfig for min participants; integrates with client NUI.

local racesTab = "races"

-- Event: Request tab data
RegisterNetEvent("rahe-racing:server:tabDataRequested")
AddEventHandler("rahe-racing:server:tabDataRequested", function(tab)
  local source = source
  if tab == racesTab then
    loadRaceTabData(source)
  end
end)

-- Load races tab data
function loadRaceTabData(source)
  local data = {}
  data.races = getRaces(source)
  data.competitions = plannedCompetitions  -- Global from competitions module

  TriggerClientEvent("rahe-racing:client:tabDataReceived", source, racesTab, data)
end

-- SQL for recent finished races (with player filter, min participants)
local recentRacesQuery = [[
    SELECT * FROM (SELECT
        bra.id,
        brt.name,
        brt.description,
        bra.is_competition,
        brt.is_deleted,
        bra.finished_at,
        brus.alias AS started_by_alias,
        (SELECT COUNT(id) FROM ra_racing_results brr WHERE brr.race_id = bra.id) players_started,
        (SELECT COUNT(id) FROM ra_racing_results brr WHERE brr.race_id = bra.id AND brr.total_time != 7200000) players_finished,
        TIMESTAMPDIFF(HOUR, bra.finished_at, CURRENT_TIMESTAMP()) AS ended_hours_ago,
        brr.prize_money,
        brr.rating_gain
    FROM ra_racing_races bra
        LEFT JOIN ra_racing_tracks brt ON bra.track_id = brt.id
        LEFT JOIN ra_racing_user_settings brus ON bra.started_by_identifier = brus.player_identifier
		LEFT JOIN ra_racing_results brr ON bra.id = brr.race_id AND brr.player_identifier = ?) t
    WHERE ended_hours_ago IS NOT NULL AND (players_finished >= ? OR is_competition = 1)
    ORDER BY finished_at DESC
    LIMIT 100
]]

-- SQL for top 3 per race
local top3Query = [[
    SELECT
        brr.race_id,
        brr.position,
        brus.alias
    FROM ra_racing_results brr
	    LEFT JOIN ra_racing_user_settings brus ON brus.player_identifier = brr.player_identifier
    WHERE brr.position IN(1, 2, 3)
]]

-- SQL for player's race participations
local playerParticipationsQuery = [[
    SELECT
        brr.race_id
    FROM ra_racing_results brr WHERE brr.player_identifier = ?
]]

-- Get recent races (with enhancements)
function getRaces(source)
  local identifier = getPlayerIdentifier(source)
  local races = MySQL.query.await(recentRacesQuery, { identifier, svConfig.minimumParticipantsForRaceTab })
  local top3Results = MySQL.query.await(top3Query, {})
  local sortedTop3 = getResultsSortedByRaceId(top3Results)

  for _, race in ipairs(races) do
    race.leaderBoard = sortedTop3[race.id] or {}
    race.finishPercentage = 0
    if race.players_finished > 0 then
      race.finishPercentage = math.floor((race.players_finished / race.players_started) * 100)
    end

    if race.is_deleted == 1 then
      race.name = svConfig.translations.TEXT_TABLET_DELETED_TRACK_TITLE
      race.description = svConfig.translations.TEXT_TABLET_DELETED_TRACK_DESCRIPTION
      race.isDeleted = true
    end

    race.timeData = getRaceTimeData(race.ended_hours_ago)
    race.prize_money = race.prize_money or 0
    race.rating_gain = race.rating_gain or "-"
  end

  return races
end

-- Event: Filtered races requested (all vs. player)
RegisterNetEvent("rahe-racing:server:filteredRacesRequested")
AddEventHandler("rahe-racing:server:filteredRacesRequested", function(status)
  local source = source
  if status then
    loadRaceTabData(source)
    return
  end

  local data = { races = getPlayerRaces(source) }
  TriggerClientEvent("rahe-racing:client:tabDataReceived", source, racesTab, data)
end)

-- Get player's races (filter by participation)
function getPlayerRaces(source)
  local allRaces = getRaces(source)
  local participations = getPlayerRaceParticipations(source)
  local playerRaces = {}

  for _, race in ipairs(allRaces) do
    if participations[race.id] then
      table.insert(playerRaces, race)
    end
  end

  return playerRaces
end

-- Get player's race participations (race IDs)
function getPlayerRaceParticipations(source)
  local identifier = getPlayerIdentifier(source)
  local results = MySQL.query.await(playerParticipationsQuery, { identifier })
  local participations = {}

  for _, result in ipairs(results) do
    participations[result.race_id] = true
  end

  return participations
end

-- Event: Race search submitted
RegisterNetEvent("rahe-racing:server:raceSearchSubmitted")
AddEventHandler("rahe-racing:server:raceSearchSubmitted", function(searchText, allRaces)
  local source = source
  local races = allRaces and getRaces(source) or getPlayerRaces(source)
  local filteredRaces = {}

  for _, race in ipairs(races) do
    if string.find(string.lower(race.name), string.lower(searchText)) then
      table.insert(filteredRaces, race)
    end
  end

  local data = { races = filteredRaces }
  TriggerClientEvent("rahe-racing:client:tabDataReceived", source, racesTab, data)
end)

-- Sort top 3 results by race ID (assumed helper)
function getResultsSortedByRaceId(top3)
  local sorted = {}
  for _, result in ipairs(top3) do
    if not sorted[result.race_id] then sorted[result.race_id] = {} end
    table.insert(sorted[result.race_id], result)
  end
  return sorted
end

-- Get race time data (assumed helper, e.g., format hours ago)
function getRaceTimeData(hoursAgo)
  -- Stub: Return formatted string or object based on hoursAgo
  return { hours = hoursAgo }  -- Example
end

-- Other helpers (assumed):
-- getPlayerIdentifier(source) - License/hex
-- plannedCompetitions - Global from competitions module