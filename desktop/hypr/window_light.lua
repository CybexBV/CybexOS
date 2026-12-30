-- The light on a window's edge: one runs round a window as it opens, with a
-- soft glow outside it once it is in its place, and the edge breathes twice in
-- amber when a window that isn't in use asks for attention. The titlebars
-- plugin draws both (cybexosLight.cpp in titlebars-native-057.patch) for one to
-- two seconds and repaints only the edge while it does; at rest it costs
-- nothing. This module only decides when.
--
-- Off with Settings -> Appearance -> Optical effects or High contrast
-- (cybexos_optical_effects in looknfeel.lua), and wherever animations are:
-- Reduce motion, Power saver and Game mode. Without the plugin, or with one
-- that has no light yet, windows simply open without it.
local M = {}

local ATTENTION = "rgba(ffc266ff)"
local QUIET_SECONDS = 4 -- between two calls for attention of one window
local SMALLEST = { x = 160, y = 90 } -- a splash or a small prompt stays plain

local previous = rawget(_G, "__cybexos_window_light")
if previous then
  for _, subscription in ipairs(previous.subscriptions) do subscription:remove() end
end
local state = { subscriptions = {}, asked = {} }
_G.__cybexos_window_light = state

-- hl.plugin.NAME creates a namespace for a plugin that isn't there, so ask the
-- native registry first.
local function light()
  for _, entry in ipairs(hl.get_loaded_plugins()) do
    if entry.name == "hyprbars" then
      local play = hl.plugin.hyprbars.light
      return type(play) == "function" and play or nil
    end
  end
  return nil
end

-- The first colour of a border as { r, g, b }; hl.get_config gives a gradient
-- as { colors = { "0xAARRGGBB", ... } }.
local function config_color(key, fallback)
  local ok, value = pcall(hl.get_config, key)
  local color = ok and type(value) == "table" and type(value.colors) == "table" and tostring(value.colors[1]) or ""
  local r, g, b = color:match("^0x%x%x(%x%x)(%x%x)(%x%x)$")
  if not r then return fallback end
  return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) }
end

local function rgba(color, alpha)
  return ("rgba(%02x%02x%02x%02x)"):format(color[1], color[2], color[3], alpha)
end

-- The accent of the system theme (the border of a window group carries it),
-- brighter for the light on a dark desktop. The neutral border tells which.
function M.colors()
  local accent = config_color("group.col.border_active", { 0x52, 0xb4, 0xff })
  local border = config_color("general.col.inactive_border", { 0x2a, 0x2e, 0x37 })
  local edge = accent
  if border[1] + border[2] + border[3] < 384 then
    edge = {}
    for i = 1, 3 do edge[i] = math.floor(accent[i] + (255 - accent[i]) * 0.36 + 0.5) end
  end
  return rgba(edge, 255), rgba(accent, 67)
end

local function suits(window)
  local size = window and window.mapped and not window.hidden and window.size
  return size and size.x >= SMALLEST.x and size.y >= SMALLEST.y
end

function M.opened(window)
  if rawget(_G, "__cybexos_optical_effects") == false or not suits(window) then return false end
  -- One that comes out of the clock's island gets it as it arrives.
  local drop = package.loaded["island_drop"]
  if type(drop) == "table" and drop.bare(window) then return false end
  local play = light()
  if not play then return false end
  local edge, glow = M.colors()
  return play({ window = window, effect = "open", edge = edge, glow = glow })
end

function M.asked(window)
  if rawget(_G, "__cybexos_optical_effects") == false or not suits(window) or window.active then return false end
  local play = light()
  if not play then return false end
  local now = os.time()
  for address, time in pairs(state.asked) do
    if now - time >= QUIET_SECONDS then state.asked[address] = nil end
  end
  if state.asked[window.address] then return false end
  state.asked[window.address] = now
  return play({ window = window, effect = "attention", edge = ATTENTION })
end

state.subscriptions[1] = hl.on("window.open", M.opened)
state.subscriptions[2] = hl.on("window.urgent", function(window)
  -- An app that is about to be focused is marked urgent first. Look again in
  -- a moment: only a window left waiting needs you.
  hl.timer(function() M.asked(window) end, { type = "oneshot", timeout = 80 })
end)

return M
