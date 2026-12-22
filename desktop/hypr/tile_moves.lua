-- Tiles that move together. A new one comes in from the side and pushes its
-- neighbour aside, and is pushed out again when it closes; a window you take
-- to another workspace stays in view (M.move in workspaces.lua); and
-- Super+Shift+arrow trades places with the next tile. The titlebars plugin
-- draws it (cybexosMoves.cpp in titlebars-native-057.patch); this module only
-- says when. Without the plugin, or with one that can't do this yet, and
-- wherever animations are off (Reduce motion, Power saver, Game mode), windows
-- open, close and move as Hyprland does it. The keys work the same.
local M = {}

local DIRECTIONS = { left = { "x", -1 }, right = { "x", 1 }, up = { "y", -1 }, down = { "y", 1 } }

local previous = rawget(_G, "__cybexos_tile_moves")
if previous then
  for _, subscription in ipairs(previous.subscriptions) do subscription:remove() end
end
local state = { subscriptions = {} }
_G.__cybexos_tile_moves = state

-- hl.plugin.NAME creates a namespace for a plugin that isn't there, so ask the
-- native registry first.
local function native()
  for _, entry in ipairs(hl.get_loaded_plugins()) do
    if entry.name == "hyprbars" then
      local move = hl.plugin.hyprbars.moves
      return type(move) == "function" and move or nil
    end
  end
  return nil
end

local function ask(window, how)
  local move = window and native()
  if not move then return false end
  local ok, did = pcall(move, { window = window, how = how })
  return ok and did == true
end

-- window_flight.lua listens before this: a window that grows out of its icon
-- isn't pushed as well. The plugin leaves out what isn't a tile.
function M.opened(window) return ask(window, "in") end

-- It is still there, and so is the place of its neighbours.
function M.closing(window) return ask(window, "out") end

-- The window was moved to another workspace of its display, which is shown now.
function M.along(window) return ask(window, "along") end

-- The scrolling layout trades places without a look at the strip: what you hold
-- may end beyond the edge of the screen.
local function in_view(window)
  local workspace = window.workspace
  if workspace and workspace.tiled_layout == "scrolling" then
    pcall(hl.dispatch, hl.dsp.layout("fit_into_view"))
  end
end

-- Whether a tile lies further that way at all. Which one it is, Hyprland says,
-- as it does for Super+arrow; but asked in vain it reports a problem.
local function further(window, direction)
  local axis, sign = DIRECTIONS[direction][1], DIRECTIONS[direction][2]
  local across = axis == "x" and "y" or "x"
  local at, size = window.at, window.size
  if not (at and size) then return true end
  for _, other in ipairs(hl.get_windows()) do
    local place, extent = other.at, other.size
    if other.address ~= window.address and other.mapped ~= false and not other.hidden and not other.floating and place and extent
        and (place[axis] + extent[axis] / 2 - at[axis] - size[axis] / 2) * sign > 0
        and math.min(place[across] + extent[across], at[across] + size[across]) > math.max(place[across], at[across])
        and other.workspace and other.workspace.active ~= false then
      return true
    end
  end
  return false
end

function M.swap(direction)
  if not DIRECTIONS[direction] then return false end
  local window = hl.get_active_window()
  if not window or window.floating or (window.fullscreen or 0) ~= 0 then return false end
  local result = further(window, direction) and hl.dispatch(hl.dsp.window.swap({ direction = direction, window = window }))
  if not result or type(result) == "table" and result.ok == false then
    local marks = package.loaded["tile_marks"]
    local nudge = type(marks) == "table" and marks.nudge
    if type(nudge) == "function" then pcall(nudge, direction) end
    return false
  end
  in_view(window)
  ask(window, "over")
  return true
end

state.subscriptions[1] = hl.on("window.open", M.opened)
state.subscriptions[2] = hl.on("window.close", M.closing)

return M
