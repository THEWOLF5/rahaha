-- RAHE Racing Client Utilities.lua (Deobfuscated)
-- Utility functions: player tracking, notifications, GUI control, table dumper.
-- Assumes NUI for menu/notifications; integrates with main client script.

local playerPed = nil
local playerPosition = vector3(0.0, 0.0, 0.0)

-- Thread: Update player ped and position every second
CreateThread(function()
  while true do  -- Original: while "playerPed" (always true)
    playerPed = PlayerPedId()
    playerPosition = GetEntityCoords(playerPed)
    Wait(1000)
  end
end)

local NOTIFICATION_TYPE_ERROR = "showError"
local NOTIFICATION_TYPE_INFO = "showInfo"

-- Event: Info notification
RegisterNetEvent("rahe-racing:client:infoNotification")
AddEventHandler("rahe-racing:client:infoNotification", function(message, duration)
  sendNuiNotification(NOTIFICATION_TYPE_INFO, message, duration)
end)

-- Event: Error notification
RegisterNetEvent("rahe-racing:client:errorNotification")
AddEventHandler("rahe-racing:client:errorNotification", function(message, duration)
  sendNuiNotification(NOTIFICATION_TYPE_ERROR, message, duration)
end)

-- Send notification to NUI
function sendNuiNotification(action, message, duration)
  if duration == nil then duration = 0 end
  SendNUIMessage({
    action = action,
    message = message,
    duration = duration
  })
end

-- NUI: Close tablet
RegisterNUICallback("closeTablet", function(_, cb)
  closeGui()
  TriggerEvent("rahe-racing:client:tabletClosed")
  cb("ok")
end)

-- Event: Hide leaderboard
RegisterNetEvent("rahe-racing:client:hideLeaderboard")
AddEventHandler("rahe-racing:client:hideLeaderboard", function()
  SendNUIMessage({ action = "hideLeaderboard" })
end)

-- Event: Switch active tab
RegisterNetEvent("rahe-racing:client:newActiveTab")
AddEventHandler("rahe-racing:client:newActiveTab", function(tab)
  SendNUIMessage({
    action = "showTab",
    tab = tab
  })
end)

local isGuiOpen = false

-- Open GUI (tablet/menu)
function openGui()
  SetNuiFocus(true, true)
  isGuiOpen = true
  SendNUIMessage({ action = "showMenu" })
end

-- Close GUI
function closeGui()
  SetNuiFocus(false, false)
  isGuiOpen = false
  SendNUIMessage({ action = "hideMenu" })
end

-- Pretty-print table (recursive with indentation)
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