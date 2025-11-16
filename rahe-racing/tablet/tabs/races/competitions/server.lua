-- RAHE Racing Server Competitions.lua (Deobfuscated)
-- Manages automated competition generation: Daily scheduling, random tracks/classes, prizes, Discord notifications.
-- Queries DB for active comps; assumes svConfig for timings/weights; integrates with races table.

local plannedCompetitions = {}
local competitionsGenerated = nil  -- Flag for daily gen

-- Thread: Load active competitions on start
CreateThread(function()
  loadCompetitions()
end)

-- Load planned competitions from DB
function loadCompetitions()
  plannedCompetitions = MySQL.query.await([[
    SELECT brr.id AS race_id, brr.track_id, brr.started_by_identifier, brr.is_competition, brr.prize_money, brr.start_time, brr.vehicle_class, brr.lap_amount, brt.*, 0 AS is_started, DATE_FORMAT(brr.start_time, '%H:%i') AS start_time_string, brus.alias FROM ra_racing_races brr LEFT JOIN ra_racing_tracks brt ON brr.track_id = brt.id LEFT JOIN ra_racing_user_settings brus ON brr.started_by_identifier = brus.player_identifier WHERE brr.is_competition = 1 AND brr.finished_at IS NULL ORDER BY brr.start_time ASC
  ]], {})
end

-- Thread: Generate competitions daily at configured hour
CreateThread(function()
  while true do
    local currentHour = tonumber(os.date("%H", os.time()))
    if currentHour == svConfig.competitionGenerationHour and not competitionsGenerated then
      competitionsGenerated = true
      generateCompetitions()
    end
    Wait(60000)  -- 1 min
  end
end)

-- Generate competitions for the day
function generateCompetitions()
  Wait(1000)  -- Delay

  local startHour = svConfig.competitionHour
  local startMinute = svConfig.competitionMinute
  local currentTime = os.time()
  local randomTracks = getRandomTracksForCompetition()

  local compSchedule = {}
  for i, trackData in ipairs(randomTracks) do
    table.insert(compSchedule, {
      trackName = trackData.trackName,
      description = trackData.trackDescription,
      laps = trackData.laps,
      class = trackData.class,
      time = string.format("%d:%.2d", startHour, startMinute),
      type = trackData.type
    })

    -- Schedule insert
    local scheduleTime = string.format("%s %d:%.2d:00", os.date("%Y-%m-%d", currentTime), startHour, startMinute)
    local prizeMoney = trackData.timePlanned * math.random(svConfig.competitionMinMoneyPerMinute, svConfig.competitionMaxMoneyPerMinute)
    MySQL.query.await("INSERT INTO ra_racing_races (track_id, started_by_identifier, is_competition, prize_money, start_time, lap_amount, vehicle_class) VALUES (?, ?, ?, ?, ?, ?, ?)", {
      trackData.trackId, 0, 1, prizeMoney, scheduleTime, trackData.laps, trackData.class
    })

    -- Calculate next time with break
    local breakMinutes = getBreakTimeForDuration(trackData.timePlanned, trackData.class, randomTracks[i + 1])
    local nextMinute = startMinute + trackData.timePlanned + breakMinutes
    startMinute = nextMinute

    if startMinute >= 60 then
      local extraHours = math.floor(startMinute / 60)
      startHour = startHour + extraHours
      startMinute = startMinute - (60 * extraHours)
    end

    if startHour >= 24 then
      startHour = startHour - 24
      currentTime = currentTime + 86400  -- Next day
    end
  end

  sendDiscordNotifications(compSchedule)
  loadCompetitions()
end

-- Get break time based on duration/class
function getBreakTimeForDuration(duration, class, nextTrack)
  local baseBreak = nil
  if duration < 10 then baseBreak = 10
  elseif duration < 20 then baseBreak = 12
  elseif duration < 30 then baseBreak = 16
  else baseBreak = 21
  end

  if nextTrack and class ~= nextTrack.class then
    baseBreak = baseBreak + 3
  end

  return baseBreak
end

-- Get random tracks list for day's competitions
function getRandomTracksForCompetition()
  local totalDuration = 0
  local selectedTracks = {}
  local targetLength = svConfig.competitionTargetLength

  while totalDuration < targetLength and #selectedTracks < svConfig.maximumGeneratedCompetitions do
    local selectedClass = nil
    local selectedTrack = nil
    local attempts = 0

    -- Find valid class/track
    while not selectedTrack do
      selectedClass = getRandomClass()
      selectedTrack = getRandomTrackForClass(selectedClass)
      attempts = attempts + 1
      if attempts > 50 then
        print("Competition generation failed! Make sure you have enough results for the generator.")
        return selectedTracks
      end
    end

    local track = getTrackById(selectedTrack)
    local bestTimeMs = getTrackBestTime(track.id)
    local bestTimeMin = math.ceil((bestTimeMs / 1000) / 60)

    local laps = nil
    local plannedTime = nil
    if track.type == "SPRINT" then
      plannedTime = bestTimeMin
      laps = 1
    else
      laps = math.random(svConfig.competitionMinLaps, svConfig.competitionMaxLaps)
      plannedTime = bestTimeMin * laps
    end

    totalDuration = totalDuration + plannedTime
    table.insert(selectedTracks, {
      trackId = selectedTrack,
      trackName = track.name,
      trackDescription = track.description,
      class = selectedClass,
      type = track.type,
      timePlanned = plannedTime,
      laps = laps
    })
  end

  return selectedTracks
end

-- Get best time for track (min from results)
function getTrackBestTime(trackId)
  local result = MySQL.query.await("SELECT MIN(best_time) AS best_time FROM ra_racing_results WHERE track_id = ?", { trackId })[1]
  return result.best_time
end

-- Get random track ID for class (with results, non-DNF)
function getRandomTrackForClass(class)
  local result = MySQL.query.await([[
    SELECT DISTINCT(track_id) FROM ra_racing_results brr INNER JOIN ra_racing_tracks brt ON brr.track_id = brt.id WHERE vehicle_class = ? AND best_time != 7200000 AND is_deleted = 0 ORDER BY RAND() LIMIT 1
  ]], { class })

  local trackId = next(result)
  if not trackId then return nil end
  return result[1].track_id
end

-- Weighted random class
function getRandomClass()
  local totalWeight = 0
  for _, classData in pairs(vehicleClasses) do
    totalWeight = totalWeight + classData.luckWeight
  end

  local rand = math.random(1, totalWeight)
  for _, classData in pairs(vehicleClasses) do
    rand = rand - classData.luckWeight
    if rand <= 0 then
      return classData.class
    end
  end
end

-- Send Discord webhook for schedule
function sendDiscordNotifications(schedule)
  local webhook = svConfig.competitionNotificationWebHook
  local embed = {
    {
      color = 3447003,
      title = svConfig.translations.NOTIFICATION_DISCORD_COMPETITION_TITLE,
      description = "",
      author = {
        name = svConfig.translations.NOTIFICATION_DISCORD_COMPETITION_DESCRIPTION,
        icon_url = svConfig.competitionDiscordLogo
      },
      fields = {}
    }
  }

  for _, event in ipairs(schedule) do
    table.insert(embed[1].fields, {
      name = event.trackName .. "  (⏰ " .. event.time .. "  |  🏎️ " .. event.class .. " " .. svConfig.translations.NOTIFICATION_DISCORD_COMPETITION_CLASS .. ")",
      value = event.description
    })
  end

  PerformHttpRequest(webhook, function(err, text, headers) end, "POST", json.encode({ embeds = embed }), { ["Content-Type"] = "application/json" })
end

-- Thread: Start planned competitions when time reaches
CreateThread(function()
  while true do
    for _, comp in ipairs(plannedCompetitions) do
      local timeLeft = comp.start_time - (os.time() * 1000)
      if comp.is_started == 0 and timeLeft < 0 then
        createCompetitionRace(comp)
        comp.is_started = 1
      end
    end
    Wait(15000)  -- 15s
  end
end)

-- vehicleClasses: Weighted classes from config
local vehicleClasses = {
  { class = "S", luckWeight = svConfig.competitionChanceWeights.S },
  { class = "A", luckWeight = svConfig.competitionChanceWeights.A },
  { class = "B", luckWeight = svConfig.competitionChanceWeights.B },
  { class = "C", luckWeight = svConfig.competitionChanceWeights.C },
  { class = "D", luckWeight = svConfig.competitionChanceWeights.D }
}

-- Other helpers (assumed):
-- getTrackById(id) - From tracks module
-- createCompetitionRace(data) - From races module