-- desktop/hypr/window_space.lua against a stand-in for Hyprland: which gaps
-- each workspace ends up with, by Hyprland's own rules. It keeps one rule for
-- each selector, in the order they were first made, and later ones win.
package.path = "desktop/hypr/?.lua;" .. package.path

local assertions = 0
local function equal(actual, expected, message)
  assertions = assertions + 1
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", message, tostring(expected), tostring(actual)), 2)
  end
end

local order, rules, listeners, timers, layers, made = {}, {}, {}, {}, { {} }, 0
local gaps = { top = 10, right = 10, bottom = 10, left = 10 }
hl = {
  get_config = function(name)
    assert(name == "general.gaps_out")
    return gaps
  end,
  workspace_rule = function(rule)
    made = made + 1
    if not rules[rule.workspace] then order[#order + 1] = rule.workspace end
    local kept = { sides = rule.gaps_out, on = true }
    rules[rule.workspace] = kept
    return { set_enabled = function(_, on) kept.on = on end }
  end,
  on = function(event, action)
    listeners[event] = action
    return { remove = function() listeners[event] = nil end }
  end,
  get_layers = function(query)
    assert(query.namespace == "qs-bar")
    return layers
  end,
  timer = function(action, options)
    timers[#timers + 1] = { action = action, after = options.timeout }
  end,
}

-- What a workspace of an output gets, with so many tiled windows.
local function sides(output, id, windows)
  local found
  for _, selector in ipairs(order) do
    local from, to = selector:match("r%[(%d+)%-(%d+)%]")
    local on = selector:match("m%[([^%]]+)%]")
    local least, most = selector:match("w%[t(%d+)%-(%d+)%]")
    if rules[selector].on and on == output
        and (not from or id >= tonumber(from) and id <= tonumber(to))
        and (not least or windows >= tonumber(least) and windows <= tonumber(most)) then
      found = rules[selector].sides
    end
  end
  return found and table.concat({ found.top, found.right, found.bottom, found.left }, " ") or "none"
end

_G.__cybexos_single_window_width = { suspended = false, rules = { ["DP-1"] = { margin = 400 } } }
local space = require("window_space")

equal(space.set("DP-1", { strip = 38, edge = "top", free = { 2 } }), true, "a good request")
equal(sides("DP-1", 1, 2), "48 10 10 10", "a workspace keeps the strip")
equal(sides("DP-1", 2, 2), "10 10 10 10", "one without anything under the island doesn't")
equal(sides("DP-1", 1, 1), "48 400 10 400", "a lone window keeps its margins below the strip")
equal(sides("DP-1", 2, 1), "10 400 10 400", "and without it")
equal(sides("DP-2", 1, 2), "none", "another output is not touched")

local before = made
space.set("DP-1", { strip = 38, edge = "top", free = { 2 } })
equal(made, before, "the same again makes no rule")
space.set("DP-1", { strip = 38, edge = "top", free = {} })
equal(sides("DP-1", 2, 2), "48 10 10 10", "the strip comes back")
space.set("DP-1", { strip = 38, edge = "top", free = { 2, 5 } })
equal(sides("DP-1", 2, 2), "10 10 10 10", "and goes again")
equal(sides("DP-1", 5, 1), "10 400 10 400", "for each workspace")

space.set("DP-2", { strip = 40, edge = "bottom", free = {} })
equal(sides("DP-2", 1, 1), "10 10 50 10", "a bar at the bottom")

-- Game mode has no gaps at all, and no margins.
gaps = { top = 0, right = 0, bottom = 0, left = 0 }
_G.__cybexos_single_window_width.suspended = true
space.refresh()
equal(sides("DP-1", 1, 1), "38 0 0 0", "game mode")
equal(sides("DP-1", 2, 1), "0 0 0 0", "game mode without the strip")
gaps = { top = 10, right = 10, bottom = 10, left = 10 }
_G.__cybexos_single_window_width.suspended = false
listeners["monitor.layout_changed"]()
equal(sides("DP-1", 1, 1), "48 400 10 400", "back again")

for _, wrong in ipairs({ { strip = 0, edge = "top", free = {} }, { strip = 0 / 0, edge = "top", free = {} },
  { strip = 9000, edge = "top", free = {} }, { strip = 38, edge = "left", free = {} }, { strip = 38, edge = "top" } }) do
  equal(space.set("DP-1", wrong), false, "a request that makes no sense")
end
equal(space.set("DP-1] w[t1", { strip = 38, edge = "top", free = {} }), false, "a name that is no name")
equal(sides("DP-1", 1, 2), "48 10 10 10", "changes nothing")

-- The shell stops: its strip goes when no bar has come back in a moment.
listeners["layer.closed"]({ namespace = "other" })
equal(#timers, 0, "another layer")
listeners["layer.closed"]({ namespace = "qs-bar" })
timers[1].action()
equal(sides("DP-1", 1, 2), "48 10 10 10", "it came back")
layers = {}
timers[1].action()
equal(sides("DP-1", 1, 2), "none", "without a bar")
equal(sides("DP-1", 1, 1), "none", "nor for a lone window: looknfeel.lua's own rule counts")
equal(sides("DP-2", 1, 2), "none", "on every output")

-- Loaded again after a config reload: the old listeners are gone.
package.loaded.window_space = nil
local old = listeners["layer.closed"]
require("window_space")
equal(listeners["layer.closed"] ~= old, true, "one set of listeners")

print(string.format("window space fixtures passed (%d assertions)", assertions))
