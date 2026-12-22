-- Shake the mouse to find the pointer: it grows for a moment, then shrinks
-- back. The titlebars plugin watches the movement and draws the large pointer
-- (cybexosShake.cpp in titlebars-native-057.patch); at rest it does nothing.
-- This module only sets it up.
--
-- Off with Settings -> Appearance -> Pointer -> Shake to find the pointer
-- (cybexos_pointer_shake in looknfeel.lua), and wherever animations are:
-- Reduce motion, Power saver and Game mode. Without the plugin, or with one
-- that can't do this yet, nothing happens.
local M = {}

-- What counts as a shake and how the pointer answers. Try other numbers in a
-- running session, until the next config reload, with
--   hyprctl eval 'local s = require("pointer_shake"); s.tuning.swing = 60; s.apply()'
M.tuning = {
  turns = 4,     -- changes of direction, sideways or up and down, ...
  within = 650,  -- ... in this many milliseconds, ...
  swing = 40,    -- ... each after moving at least this far (logical pixels)
  size = 3.6,    -- how many times larger the pointer gets
  grow = 170,    -- milliseconds to get there
  hold = 320,    -- milliseconds it stays after the last change of direction
  shrink = 260,  -- milliseconds back to normal
}

-- hl.plugin.NAME creates a namespace for a plugin that isn't there, so ask the
-- native registry first.
local function native()
  for _, entry in ipairs(hl.get_loaded_plugins()) do
    if entry.name == "hyprbars" then
      local shake = hl.plugin.hyprbars.pointer_shake
      return type(shake) == "function" and shake or nil
    end
  end
  return nil
end

function M.apply()
  local shake = native()
  if not shake then return false end
  local spec = { enabled = rawget(_G, "__cybexos_pointer_shake") ~= false }
  for key, value in pairs(M.tuning) do spec[key] = value end
  shake(spec)
  return spec.enabled
end

M.apply()

return M
