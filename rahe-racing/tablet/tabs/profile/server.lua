-- RAHE Racing Server Profile Tab.lua (Deobfuscated)
-- Handles profile tab data loading and NUI updates for alias (name) and profile picture.
-- Validates changes (length/format), updates DB, notifies client; assumes svConfig for messages.

local profileTab = "profile"

-- Event: Request tab data
RegisterNetEvent("rahe-racing:server:tabDataRequested")
AddEventHandler("rahe-racing:server:tabDataRequested", function(tab)
  local source = source
  if tab == profileTab then
    loadProfileTabData(source)
  end
end)

-- Load profile tab data
function loadProfileTabData(source)
  local profile = getProfileData(source)
  local data = {
    name = profile.alias,
    picture = profile.profile_picture,
    date = profile.created_at
  }

  TriggerClientEvent("rahe-racing:client:tabDataReceived", source, profileTab, data)
end

-- Get profile data from DB
function getProfileData(source)
  return MySQL.query.await("SELECT alias, profile_picture, DATE_FORMAT(created_at, '%d.%m.%Y') AS created_at FROM ra_racing_user_settings WHERE player_identifier = ?", { getPlayerIdentifier(source) })[1]
end

-- Event: Name changed (validate length 3-20)
RegisterNetEvent("rahe-racing:server:nameChanged")
AddEventHandler("rahe-racing:server:nameChanged", function(newName)
  local source = source
  local nameLen = #newName
  if nameLen < 3 or nameLen > 20 then
    TriggerClientEvent("rahe-racing:client:errorNotification", source, svConfig.translations.NOTIFICATION_TABLET_ERROR_NAME_LENGTH, 5000)
    return
  end

  MySQL.query("UPDATE ra_racing_user_settings SET alias = ? WHERE player_identifier = ?", { newName, getPlayerIdentifier(source) }, function()
    TriggerClientEvent("rahe-racing:client:infoNotification", source, svConfig.translations.NOTIFICATION_TABLET_INFO_NAME_CHANGED, 5000)
    updateSharedData(source)
  end)
end)

-- Event: Picture changed (validate imgur PNG/JPG)
RegisterNetEvent("rahe-racing:server:pictureChanged")
AddEventHandler("rahe-racing:server:pictureChanged", function(newPicture)
  local source = source
  if not string.match(newPicture, "https://i%.imgur%.com/........%.png$") and not string.match(newPicture, "https://i%.imgur%.com/........%.jpg$") then
    TriggerClientEvent("rahe-racing:client:errorNotification", source, svConfig.translations.NOTIFICATION_TABLET_ERROR_PICTURE_FORMAT, 5000)
    return
  end

  MySQL.query("UPDATE ra_racing_user_settings SET profile_picture = ? WHERE player_identifier = ?", { newPicture, getPlayerIdentifier(source) }, function()
    TriggerClientEvent("rahe-racing:client:infoNotification", source, svConfig.translations.NOTIFICATION_TABLET_INFO_PICTURE_CHANGED, 5000)
    updateSharedData(source)
  end)
end)

-- Other helpers (assumed defined elsewhere):
-- getPlayerIdentifier(source) - License/hex
-- updateSharedData(source) - Refresh client cache/NUI