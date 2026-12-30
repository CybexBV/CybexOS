-- Cybex OS Settings and Software drip out of the clock's island and go back into
-- it. The shell draws that (Common/IslandDrop.qml): the real window lies under
-- the shape, in its place from the start, and shows through it. Hyprland only has
-- to leave out what would give that place away: the border, the shadow, the blur
-- and its own way of opening windows. The border turns clear and keeps its
-- width: a tile without one is a little larger, and its window would be laid
-- out anew as it lands.
--
--   require("island_drop").begin(title)   "ready" once that window opens bare.
--                                         As it opens the shell gets the event
--                                         "cybexos-place TITLE|PLACE"
--   require("island_drop").place(title)   "DP-1 720 331 1120 817", from that
--                                         screen's corner, or "" when it isn't
--                                         in sight
--   require("island_drop").landed(title)  that window is itself again
--
-- A shell that stops halfway may not leave a window bare: it is itself again
-- after LONGEST milliseconds whatever happens. Wherever animations are off
-- begin() says "", and the window opens as any other.
local M = {}

local TITLES = { ["Cybex OS Settings"] = "island-drop-settings", ["Cybex OS Software"] = "island-drop-software" }
local LONGEST = 4000

local previous = rawget(_G, "__cybexos_island_drop")
if previous then
  if previous.timer then previous.timer:set_enabled(false) end
  if previous.subscription then previous.subscription:remove() end
end
-- `bare` is the title of the window under the shape, `ours` has those that came
-- out by one.
local state = { rules = {}, timer = nil, bare = nil, ours = {} }
_G.__cybexos_island_drop = state

local function window(title)
  for _, entry in ipairs(hl.get_windows()) do
    if entry.initial_title == title and entry.mapped then return entry end
  end
  return nil
end

function M.bare(entry) return state.bare ~= nil and entry ~= nil and entry.initial_title == state.bare end

local function dress()
  if state.timer then state.timer:set_enabled(false) end
  local rule = state.bare and state.rules[state.bare]
  state.timer, state.bare = nil, nil
  if rule then rule:set_enabled(false) end
end

function M.begin(title)
  local name = TITLES[title]
  local ok, animated = pcall(hl.get_config, "animations.enabled")
  if not name or ok and animated == false then return "" end
  dress()
  if state.rules[title] then
    state.rules[title]:set_enabled(true)
  else
    state.rules[title] = hl.window_rule({
      name = name,
      match = { initial_title = "^" .. title .. "$" },
      no_anim = true, no_shadow = true, no_blur = true, border_color = "rgba(00000000)",
    })
  end
  state.bare = title
  state.timer = hl.timer(dress, { type = "oneshot", timeout = LONGEST })
  return "ready"
end

local function where(entry)
  if not entry or entry.hidden or entry.fullscreen ~= 0 then return "" end
  -- On a workspace nobody looks at it is still "visible".
  if entry.workspace and entry.workspace.active == false then return "" end
  local monitor = entry.monitor
  if type(monitor) ~= "userdata" and type(monitor) ~= "table" or not monitor.name then return "" end
  return ("%s %d %d %d %d"):format(monitor.name, math.floor(entry.at.x - monitor.x + 0.5), math.floor(entry.at.y - monitor.y + 0.5),
    math.floor(entry.size.x + 0.5), math.floor(entry.size.y + 0.5))
end

function M.place(title)
  local entry = window(title)
  return entry and entry.visible ~= false and where(entry) or ""
end

-- It has its place by now, floated or tiled (workspaces.lua comes first), and is
-- not "visible" before its first frame.
function M.opened(entry)
  if M.bare(entry) then hl.dispatch(hl.dsp.event("cybexos-place " .. state.bare .. "|" .. where(entry))) end
end

function M.landed(title)
  local was = state.bare == title
  if was then dress() end
  local entry = TITLES[title] and window(title)
  if entry then state.ours[title] = true else state.ours[title or ""] = nil end
  -- The light other windows get as they open (window_light.lua).
  if was and entry then
    local light = package.loaded["window_light"]
    if type(light) == "table" then pcall(light.opened, entry) end
  end
  return "ready"
end

-- Closing the window in use: the shell closes these itself, so that they go
-- back into the island. Only when the running shell has shown it can.
function M.close()
  local entry = next(state.ours) and hl.get_active_window()
  if entry and state.ours[entry.initial_title] then
    hl.dispatch(hl.dsp.event("cybexos-close " .. entry.initial_title))
  else
    hl.dispatch(hl.dsp.window.close())
  end
end

state.subscription = hl.on("window.open", M.opened)

return M
