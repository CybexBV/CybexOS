hl.on("hyprland.start", function()
  -- The wallpaper first, so it is on screen as soon as it can be
  -- (early_wallpaper.lua). Nothing in it may keep the session from starting.
  local ok, early = pcall(require, "early_wallpaper")
  if ok then ok, early = pcall(early.start) end
  if not ok then _G.__cybexos_early_wallpaper_error = tostring(early) end
  hl.exec_cmd("cybexos-session-start")
end)
