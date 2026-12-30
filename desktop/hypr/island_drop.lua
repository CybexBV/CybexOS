-- Cybex OS Settings drips out of the clock's island and goes back into it. The
-- shell draws that (Common/IslandDrop.qml): the real window lies under the
-- shape, in its place from the start, and shows through it. Hyprland only has to
-- leave out what would give that place away: the border, the shadow, the blur
-- and its own way of opening windows.
--
--   require("island_drop").begin()   "ready" once a window that opens comes bare
--   require("island_drop").place()   "DP-1 720 331 1120 817", from that screen's
--                                    corner, or "" when it isn't in sight
--   require("island_drop").landed()  the window is itself again
--
-- A shell that stops halfway may not leave the window bare: it is itself again
-- after LONGEST milliseconds whatever happens. Wherever animations are off
-- begin() says "", and the window opens as any other.
local M = {}

local TITLE = "Cybex OS Settings"
local LONGEST = 4000

local previous = rawget(_G, "__cybexos_island_drop")
if previous and previous.timer then previous.timer:set_enabled(false) end
-- `bare` while the window is under the shape, `ours` once it came out by one.
local state = { rule = nil, timer = nil, bare = false, ours = false }
_G.__cybexos_island_drop = state

local function window()
  for _, entry in ipairs(hl.get_windows()) do
    if entry.initial_title == TITLE and entry.mapped then return entry end
  end
  return nil
end

function M.is(entry) return entry ~= nil and entry.initial_title == TITLE end
function M.bare(entry) return state.bare and M.is(entry) end

local function dress()
  if state.timer then state.timer:set_enabled(false) end
  state.timer, state.bare = nil, false
  if state.rule then state.rule:set_enabled(false) end
end

function M.begin()
  local ok, animated = pcall(hl.get_config, "animations.enabled")
  if ok and animated == false then return "" end
  if state.timer then state.timer:set_enabled(false) end
  if state.rule then
    state.rule:set_enabled(true)
  else
    state.rule = hl.window_rule({
      name = "island-drop",
      match = { initial_title = "^" .. TITLE .. "$" },
      no_anim = true, no_shadow = true, no_blur = true, border_size = 0,
    })
  end
  state.bare = true
  state.timer = hl.timer(dress, { type = "oneshot", timeout = LONGEST })
  return "ready"
end

function M.place()
  local entry = window()
  if not entry or entry.hidden or entry.visible == false or entry.fullscreen ~= 0 then return "" end
  -- On a workspace nobody looks at it is still "visible".
  if entry.workspace and entry.workspace.active == false then return "" end
  local monitor = entry.monitor
  if type(monitor) ~= "userdata" and type(monitor) ~= "table" or not monitor.name then return "" end
  return ("%s %d %d %d %d"):format(monitor.name, math.floor(entry.at.x - monitor.x + 0.5), math.floor(entry.at.y - monitor.y + 0.5),
    math.floor(entry.size.x + 0.5), math.floor(entry.size.y + 0.5))
end

function M.landed()
  local was = state.bare
  dress()
  local entry = window()
  state.ours = entry ~= nil
  -- The light other windows get as they open (window_light.lua).
  if was and entry then
    local light = package.loaded["window_light"]
    if type(light) == "table" then pcall(light.opened, entry) end
  end
  return "ready"
end

-- Closing the window in use: the shell closes this one itself, so that it goes
-- back into the island. Only when the running shell has shown it can.
function M.close()
  if state.ours and M.is(hl.get_active_window()) then
    hl.dispatch(hl.dsp.event("cybexos-settings-close"))
  else
    hl.dispatch(hl.dsp.window.close())
  end
end

return M
