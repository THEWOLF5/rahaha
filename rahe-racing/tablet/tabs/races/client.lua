-- RAHE Racing Client Races Tab NUI.lua (Deobfuscated)
-- NUI callbacks for races tab: Switching filters (all/user) and searching tracks.
-- Triggers server events for data refresh; assumes NUI data { status/allRaces, text }.

-- NUI: Switch races tab (all vs. user)
RegisterNUICallback("racesTabSwitch", function(data, cb)
  TriggerServerEvent("rahe-racing:server:filteredRacesRequested", data.status)
  cb("ok")
end)

-- NUI: Search races
RegisterNUICallback("searchRace", function(data, cb)
  TriggerServerEvent("rahe-racing:server:raceSearchSubmitted", data.text, data.allRaces)
  cb("ok")
end)