-- The room windows leave for the clock's island. The island is a small thing in
-- the middle of an edge, so a strip along that whole edge is mostly empty. The
-- shell reserves nothing for it any more; the gaps below keep the strip free
-- instead, on each workspace apart. Where nothing would lie under the island,
-- windows get that room and the island sits over their edge like a notch
-- (desktop/quickshell/Bar/IslandSpace.qml decides that).
--
--   require("window_space").set("DP-1", { strip = 38, edge = "top", free = { 2, 5 } })
--   require("window_space").set("DP-1")
--
-- `strip` is what the bar reserved before, and `free` are the workspaces that
-- don't need it. Everything else stays as it was: the configured gaps, the
-- margins of a lone window on a large screen (looknfeel.lua) and game mode,
-- which has no gaps at all. When the shell stops, the strip goes too.
local M = {}

local MOST_WORKSPACES, LARGEST = 64, 400
local LAYER = "qs-bar"

local previous = rawget(_G, "__cybexos_window_space")
if previous then
  for _, subscription in ipairs(previous.subscriptions) do subscription:remove() end
end
-- A config reload starts empty; the shell sends it again.
local state = { outputs = {}, kept = {}, subscriptions = {} }
_G.__cybexos_window_space = state

local function gaps()
  local value = hl.get_config("general.gaps_out")
  if type(value) == "number" then return { top = value, right = value, bottom = value, left = value } end
  if type(value) ~= "table" then return { top = 10, right = 10, bottom = 10, left = 10 } end
  return { top = tonumber(value.top) or 10, right = tonumber(value.right) or 10,
    bottom = tonumber(value.bottom) or 10, left = tonumber(value.left) or 10 }
end

-- What a lone window keeps free on both sides, or nil.
local function margin(name)
  local policy = rawget(_G, "__cybexos_single_window_width")
  local entry = policy and not policy.suspended and policy.rules[name]
  return entry and entry.margin or nil
end

-- Hyprland keeps one rule for each selector, in the order they were first made,
-- and later ones win: the strip for the whole output, then what a lone window
-- has there, and after those the workspaces that go without it. looknfeel.lua's
-- own rule says w[t1]; the same words here would replace it.
local function rule(output, selector, sides)
  local signature = table.concat({ sides.top, sides.right, sides.bottom, sides.left }, " ")
  local entry = output.rules[selector]
  if not entry or entry.signature ~= signature then
    entry = { signature = signature, handle = hl.workspace_rule({ workspace = selector, gaps_out = sides }) }
    output.rules[selector] = entry
    entry.on = true
  end
  if not entry.on then entry.handle:set_enabled(true) end
  entry.on, entry.wanted = true, true
end

local function rules(output, selector, base, strip, side)
  local all = { top = base.top, right = base.right, bottom = base.bottom, left = base.left }
  all[output.edge] = all[output.edge] + strip
  rule(output, selector, all)
  if side then
    local lone = { top = 10, right = side, bottom = 10, left = side }
    lone[output.edge] = lone[output.edge] + strip
    rule(output, selector .. " w[t1-1]", lone)
  end
end

local function sweep(output)
  for _, entry in pairs(output.rules) do
    if entry.on and not entry.wanted then
      entry.handle:set_enabled(false)
      entry.on = false
    end
    entry.wanted = false
  end
end

local function apply(name)
  local output = state.outputs[name]
  if not output then return end
  local base, side = gaps(), margin(name)
  rules(output, "m[" .. name .. "]", base, output.strip, side)
  for _, id in ipairs(output.free) do
    rules(output, "r[" .. id .. "-" .. id .. "] m[" .. name .. "]", base, 0, side)
  end
  sweep(output)
end

function M.set(name, wanted)
  if type(name) ~= "string" or not name:match("^[%w%-_%.]+$") then return false end
  if type(wanted) ~= "table" then
    if state.outputs[name] then sweep(state.outputs[name]) end
    state.kept[name] = state.outputs[name] or state.kept[name]
    state.outputs[name] = nil
    return true
  end
  local strip = wanted.strip
  if type(strip) ~= "number" or strip ~= strip or strip < 1 or strip > LARGEST
      or wanted.edge ~= "top" and wanted.edge ~= "bottom" or type(wanted.free) ~= "table" then return false end
  local free = {}
  for _, id in ipairs(wanted.free) do
    if type(id) == "number" and id == math.floor(id) and id > 0 and #free < MOST_WORKSPACES then
      free[#free + 1] = id
    end
  end
  -- Rules stay where they were made, so one that comes back is the same one.
  local output = state.outputs[name] or state.kept[name] or { rules = {} }
  output.strip, output.edge, output.free = math.floor(strip + 0.5), wanted.edge, free
  state.outputs[name] = output
  apply(name)
  return true
end

-- After a change that is not the shell's: game mode, another screen or scale.
function M.refresh()
  for name in pairs(state.outputs) do apply(name) end
end

local function listen(event, action)
  local ok, subscription = pcall(hl.on, event, action)
  if ok and subscription then table.insert(state.subscriptions, subscription) end
end

listen("monitor.layout_changed", M.refresh)
-- The shell stopped, or its bar left this screen: without a bar there is
-- nothing to leave room for. A restart brings it back within a moment.
listen("layer.closed", function(layer)
  if layer and layer.namespace ~= LAYER then return end
  hl.timer(function()
    for name in pairs(state.outputs) do
      local ok, found = pcall(hl.get_layers, { namespace = LAYER, monitor = name })
      if ok and type(found) == "table" and #found == 0 then M.set(name) end
    end
  end, { type = "oneshot", timeout = 1500 })
end)

return M
