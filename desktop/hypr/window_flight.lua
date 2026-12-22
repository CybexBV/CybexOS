-- Windows come out of the icon that was clicked, and go back into the dock
-- when they are minimized, or into the number of their workspace on the bar
-- where there is no dock. The shell says where its icons are, through
-- `hyprctl eval`; the titlebars plugin moves the window (cybexosFlight.cpp in
-- titlebars-native-057.patch). This module only remembers the places.
--
--   require("window_flight").started({ names = { "org.gnome.texteditor" },
--     prefixes = { "chrome-mail.example.com__" }, seconds = 8,
--     layer = "qs-launcher", output = "DP-1", x =, y =, size =, edge = false })
--   require("window_flight").dock("DP-1", { layer = "qs-dock", size =,
--     icons = { ["0x55d0c0de"] = { x, y } } })
--   require("window_flight").bar("DP-1", { layer = "qs-bar", size =,
--     places = { [2] = { x, y } } })
--
-- An icon is known by its middle and its size, counted from the surface of the
-- shell it is on: from its top left corner, or, for the dock and with `edge`,
-- from the middle of its lower edge, which holds still while the dock grows.
-- Hyprland knows where that surface is; the shell doesn't. Both also take
-- { x =, y =, w =, h = } in global logical coordinates, as hyprctl reports
-- windows: started() instead of the last line, dock() for each address. The bar
-- counts from its top left corner, for each workspace. Anything
-- else than that does nothing: a wrong call may never show as an error in the
-- configuration. Without the plugin, or with one that can't do this yet, and
-- wherever animations are off (Reduce motion, Power saver, Game mode), windows
-- open and minimize as Hyprland does it.
local M = {}

local MOST_STARTED, MOST_NAMES, MOST_WINDOWS, MOST_DOCKS, MOST_WORKSPACES = 6, 16, 256, 16, 128
local LONGEST_WAIT = 60 -- seconds
local FARTHEST, LARGEST = 100000, 2000 -- logical pixels

local previous = rawget(_G, "__cybexos_window_flight")
if previous then
  for _, subscription in ipairs(previous.subscriptions) do subscription:remove() end
end
-- A config reload starts empty; the shell sends its places again.
local state = { subscriptions = {}, started = {}, docks = {}, bars = {} }
_G.__cybexos_window_flight = state

-- hl.plugin.NAME creates a namespace for a plugin that isn't there, so ask the
-- native registry first.
local function native()
  for _, entry in ipairs(hl.get_loaded_plugins()) do
    if entry.name == "hyprbars" then
      local fly = hl.plugin.hyprbars.flight
      return type(fly) == "function" and fly or nil
    end
  end
  return nil
end

local function number(value, least, most)
  return type(value) == "number" and value == value and value >= least and value <= most and value or nil
end

local function place(value)
  if type(value) ~= "table" then return nil end
  local x, y = number(value.x, -FARTHEST, FARTHEST), number(value.y, -FARTHEST, FARTHEST)
  local w, h = number(value.w, 1, LARGEST), number(value.h, 1, LARGEST)
  return x and y and w and h and { x = x, y = y, w = w, h = h } or nil
end

-- The place of an icon on a surface of the shell, for as long as that is there.
local function icon(on, x, y, size, edge)
  x, y, size = number(x, -FARTHEST, FARTHEST), number(y, -FARTHEST, FARTHEST), number(size, 1, LARGEST)
  if not (x and y and size) or type(on.layer) ~= "string" or type(on.output) ~= "string" then return nil end
  local ok, found = pcall(hl.get_layers, { namespace = on.layer, monitor = on.output })
  for _, surface in ipairs(ok and type(found) == "table" and found or {}) do
    if surface.mapped ~= false then
      local left = edge and surface.x + surface.w / 2 or surface.x
      local top = edge and surface.y + surface.h or surface.y
      return place({ x = left + x - size / 2, y = top + y - size / 2, w = size, h = size })
    end
  end
  return nil
end

local function names(value)
  local list = {}
  if value == nil then return list end
  if type(value) ~= "table" then return nil end
  for index, name in ipairs(value) do
    if index > MOST_NAMES or type(name) ~= "string" or #name > 256 then return nil end
    if #name > 0 then list[#list + 1] = name:lower() end
  end
  return list
end

-- Seconds, always forward; os.time() steps with the clock.
local function now()
  local file = io.open("/proc/uptime", "r")
  local seconds = file and tonumber((file:read(64) or ""):match("^[%d.]+"))
  if file then file:close() end
  return seconds or os.time()
end

local function forget(moment)
  local kept = {}
  for _, record in ipairs(state.started) do
    if record.till > moment then kept[#kept + 1] = record end
  end
  state.started = kept
end

local function shares(a, b)
  for _, one in ipairs(a) do
    for _, other in ipairs(b) do if one == other then return true end end
  end
  return false
end

-- An app was started from an icon there: the first window that opens soon, and
-- goes by one of these names, grows out of it.
function M.started(spec)
  if type(spec) ~= "table" then return false end
  local from = spec.layer and icon(spec, spec.x, spec.y, spec.size, spec.edge == true) or place(spec)
  local exact, prefixes = names(spec.names), names(spec.prefixes)
  local seconds = number(spec.seconds == nil and 8 or spec.seconds, 0.1, LONGEST_WAIT)
  if not from or not exact or not prefixes or not seconds or #exact + #prefixes == 0 then return false end
  local moment = now()
  forget(moment)
  for index = #state.started, 1, -1 do
    local record = state.started[index]
    if shares(record.names, exact) or shares(record.prefixes, prefixes) then table.remove(state.started, index) end
  end
  if #state.started >= MOST_STARTED then table.remove(state.started, 1) end
  state.started[#state.started + 1] = { names = exact, prefixes = prefixes, from = from, till = moment + seconds }
  return true
end

-- Where the dock on that output shows each window's app now; it replaces what
-- was there. Without windows there is no dock.
function M.dock(output, windows)
  if type(output) ~= "string" or #output == 0 or #output > 128 then return false end
  if windows ~= nil and type(windows) ~= "table" then return false end
  local layer, size = nil, nil
  if windows and windows.layer ~= nil then
    layer, size, windows = windows.layer, number(windows.size, 1, LARGEST), windows.icons
    if type(layer) ~= "string" or type(windows) ~= "table" or not size and next(windows) then return false end
  end
  -- Where on the surface; where that is, is asked when a window goes there.
  local function on_surface(value)
    local x, y = type(value) == "table" and number(value[1], -FARTHEST, FARTHEST), type(value) == "table" and number(value[2], -FARTHEST, FARTHEST)
    return x and y and { layer = layer, output = output, x = x, y = y, size = size } or nil
  end
  local places, count = {}, 0
  for address, value in pairs(windows or {}) do
    local spot = type(address) == "string" and #address <= 18 and address:match("^0x%x+$")
      and (layer and on_surface(value) or not layer and place(value))
    if spot then
      count = count + 1
      if count > MOST_WINDOWS then return false end
      places[address:lower()] = spot
    end
  end
  state.docks[output] = nil
  if count == 0 then return true end
  local docks = 0
  for _ in pairs(state.docks) do docks = docks + 1 end
  if docks >= MOST_DOCKS then return false end
  state.docks[output] = places
  return true
end

-- Where the bar on that output shows each workspace now; it replaces what was
-- there. Without places there is no bar.
function M.bar(output, spec)
  if type(output) ~= "string" or #output == 0 or #output > 128 then return false end
  if spec ~= nil and type(spec) ~= "table" then return false end
  spec = spec or {}
  local places, size = spec.places, number(spec.size, 1, LARGEST)
  if places ~= nil and (type(places) ~= "table" or type(spec.layer) ~= "string" or not size) then return false end
  local spots, count = {}, 0
  for id, value in pairs(places or {}) do
    local x = type(value) == "table" and number(value[1], -FARTHEST, FARTHEST)
    local y = type(value) == "table" and number(value[2], -FARTHEST, FARTHEST)
    if math.type(id) == "integer" and x and y then
      count = count + 1
      if count > MOST_WORKSPACES then return false end
      spots[id] = { layer = spec.layer, output = output, x = x, y = y, size = size }
    end
  end
  state.bars[output] = nil
  if count == 0 then return true end
  local bars = 0
  for _ in pairs(state.bars) do bars = bars + 1 end
  if bars >= MOST_DOCKS then return false end
  state.bars[output] = spots
  return true
end

function M.place(window)
  local output = window and window.monitor
  output = type(output) == "string" and output or output and output.name
  if not output then return nil end
  local dock = state.docks[output]
  if dock then
    local spot = type(window.address) == "string" and dock[window.address:lower()]
    if spot and spot.layer then return icon(spot, spot.x, spot.y, spot.size, true) end
    return spot or nil
  end
  local bar, workspace = state.bars[output], window.workspace
  local spot = bar and workspace and bar[workspace.id]
  return spot and icon(spot, spot.x, spot.y, spot.size, false) or nil
end

local function fly(window, how, from)
  local move = native()
  if not move then return false end
  local ok, flew = pcall(move, { window = window, how = how, x = from and from.x, y = from and from.y,
    w = from and from.w, h = from and from.h })
  return ok and flew == true
end

function M.opened(window)
  if #state.started == 0 or not window then return false end
  forget(now())
  local class, first = tostring(window.class or ""):lower(), tostring(window.initial_class or ""):lower()
  for index, record in ipairs(state.started) do
    local known = false
    for _, name in ipairs(record.names) do known = known or name == class or name == first end
    for _, prefix in ipairs(record.prefixes) do
      known = known or class:sub(1, #prefix) == prefix or first:sub(1, #prefix) == prefix
    end
    if known then
      table.remove(state.started, index)
      return fly(window, "open", record.from)
    end
  end
  return false
end

-- workspaces.lua minimizes between these two: the first takes the window's
-- picture and sends it off, the second keeps the window from fading as well.
function M.leaves(window)
  local spot = M.place(window)
  return spot ~= nil and fly(window, "leave", spot)
end

function M.left(window) return fly(window, "gone") end

function M.returns(window)
  local spot = M.place(window)
  return spot ~= nil and fly(window, "restore", spot)
end

state.subscriptions[1] = hl.on("window.open", M.opened)
state.subscriptions[2] = hl.on("monitor.removed", function(monitor)
  local name = monitor and monitor.name
  if name then state.docks[name], state.bars[name] = nil, nil end
end)

return M
