-- RAHE Racing Client Profile Changes.lua (Deobfuscated)
-- NUI callbacks for updating racing alias (name) and profile picture.
-- Triggers server events; assumes NUI data structure { name/picture }.

-- NUI: Change racing alias
RegisterNUICallback("changeName", function(data, cb)
  TriggerServerEvent("rahe-racing:server:nameChanged", data.name)
  cb("ok")
end)

-- NUI: Change profile picture
RegisterNUICallback("changePicture", function(data, cb)
  TriggerServerEvent("rahe-racing:server:pictureChanged", data.picture)
  cb("ok")
end)