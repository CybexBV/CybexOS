-- What helps you see where you are between tiles: a frame that goes with the
-- focus, the spot where a carried tile will land, and a handle in the gap. The
-- titlebars plugin draws them (cybexosMarks.cpp in titlebars-native-057.patch),
-- and follows the mouse for the last two by itself. This module moves the focus
-- for Super and an arrow, and says what became of it.
--
-- Only those keys show the frame: with the mouse, Alt+Tab or a window that
-- closes you know where you are, or look there already. Wherever animations are
-- off (Reduce motion, Power saver, Game mode), without the plugin, or with one
-- that can't do this yet, the focus simply moves.
local M = {}

-- hl.plugin.NAME creates a namespace for a plugin that isn't there, so ask the
-- native registry first.
local function native()
  for _, entry in ipairs(hl.get_loaded_plugins()) do
    if entry.name == "hyprbars" then
      local marks = hl.plugin.hyprbars.marks
      return type(marks) == "function" and marks or nil
    end
  end
  return nil
end

-- Nothing about a mark may keep a key from working.
local function mark(spec)
  local ok, did = pcall(function()
    local marks = native()
    return marks ~= nil and marks(spec) == true
  end)
  return ok and did
end

local function name_of(monitor) return monitor and monitor.name end

-- The window in use gives a small nudge that way: there is nothing further.
function M.nudge(direction)
  local window = hl.get_active_window()
  return window ~= nil and mark({ to = window, nudge = direction })
end

-- The native focus move, and the frame that shows where it went.
function M.focus(direction)
  local before, screen = hl.get_active_window(), name_of(hl.get_active_monitor())
  hl.dispatch(hl.dsp.focus({ direction = direction }))
  local after = hl.get_active_window()
  if not after then return end
  if before and before.address == after.address then
    if name_of(hl.get_active_monitor()) == screen then M.nudge(direction) end
  else
    mark({ from = before, to = after })
  end
end

return M
