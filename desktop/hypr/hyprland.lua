local home = assert(os.getenv("HOME"), "HOME is required")
local config_home = os.getenv("XDG_CONFIG_HOME") or (home .. "/.config")
local data_home = os.getenv("XDG_DATA_HOME") or (home .. "/.local/share")
local generated_dir = "/etc/cybexos/runtime/hypr"
local source_dir = generated_dir
local user_dir = config_home .. "/cybexos/hypr"

-- Development mode substitutes only source-controlled modules. Rendered
-- machine facts remain in the installed runtime, so selecting a checkout can
-- never make the compositor consume an unrendered Jinja template. The
-- checkout is the one cybexos-runtime accepts (dev_source.lua); any failure
-- keeps the installed modules.
local dev_ok, dev_dir = pcall(dofile, generated_dir .. "/dev_source.lua")
if dev_ok and type(dev_dir) == "function" then
  dev_ok, dev_dir = pcall(dev_dir, config_home, generated_dir)
  if dev_ok and type(dev_dir) == "string" then source_dir = dev_dir end
end

package.path = source_dir .. "/?.lua;" .. source_dir .. "/?/init.lua;"
  .. generated_dir .. "/?.lua;" .. generated_dir .. "/?/init.lua;"
  .. user_dir .. "/?.lua;" .. user_dir .. "/?/init.lua;" .. package.path

for _, module in ipairs({ "features", "monitors", "input", "input_preferences", "bindings", "keybinding_preferences", "keybinding_helpers", "keybinding_json", "looknfeel", "autostart", "early_wallpaper", "displays",
    "workspaces", "workspace_model", "workspace_state", "workspace_layouts", "window_flight", "window_light", "tile_marks", "tile_moves", "pointer_shake", "window_space" }) do
  package.loaded[module] = nil
end

-- Record independent float rules from managed configuration and user.lua.
-- Floating workspace opening rules must pass over those applications/dialogs.
-- Keep the native function across reloads instead of wrapping a wrapper.
local native_window_rule = rawget(_G, "__cybexos_native_window_rule") or hl.window_rule
_G.__cybexos_native_window_rule = native_window_rule
local window_rules = {}
hl.window_rule = function(spec)
  window_rules[#window_rules + 1] = spec
  return native_window_rule(spec)
end

require("monitors")
-- Settings -> Displays. Its saved file is user data that must never stop the
-- compositor from starting, so even an unexpected module error is contained;
-- the vendor monitor rules above then stay in effect. Diagnose one with
--   hyprctl repl 'return __cybexos_displays_error'
local displays_ok, displays_error = pcall(require, "displays")
if not displays_ok then
  _G.__cybexos_displays_error = tostring(displays_error)
end
_G.__cybexos_shell_json_cache = {}
require("input")
local input_ok, input_error = pcall(require, "input_preferences")
if not input_ok then _G.__cybexos_input_error = tostring(input_error) end
_G.__cybexos_defer_bindings_install = true
_G.__cybexos_bindings_installed = nil
local bindings_mod = require("bindings")
-- Personal shortcuts are data; deferring defaults avoids installing twice
-- when keybindings.json is present. If keybinding_preferences fails before
-- bindings are installed, vendor defaults are always restored below.
local keybindings_ok, keybindings_error = pcall(require, "keybinding_preferences")
_G.__cybexos_defer_bindings_install = nil
if rawget(_G, "__cybexos_bindings_installed") ~= true then
  bindings_mod.install()
end
if not keybindings_ok then _G.__cybexos_keybindings_error = tostring(keybindings_error) end
require("looknfeel")
_G.__cybexos_shell_json_cache = nil
require("autostart")

-- The user layer is deliberately last. It is optional and never synthesized
-- or changed by Cybex OS.
local user_entry = io.open(user_dir .. "/user.lua", "r")
if user_entry then
  user_entry:close()
  dofile(user_dir .. "/user.lua")
end

local exclusions, float_tags = { class = {}, title = {} }, {}
for _, rule in ipairs(window_rules) do
  if rule.float == true and rule.match and rule.match.tag then float_tags[rule.match.tag] = true end
end
for _, rule in ipairs(window_rules) do
  local match = rule.match or {}
  if rule.float == true or (type(rule.tag) == "string" and float_tags[rule.tag:gsub("^%+", "")]) then
    for _, key in ipairs({ "class", "title" }) do
      if type(match[key]) == "string" then exclusions[key][#exclusions[key] + 1] = "(?:" .. match[key] .. ")" end
    end
  end
end
_G.__cybexos_float_exclusions = exclusions
hl.window_rule = native_window_rule
local workspaces_ok, workspaces_error = pcall(require, "workspaces")
if not workspaces_ok then _G.__cybexos_workspaces_error = tostring(workspaces_error)
else _G.__cybexos_workspaces_error = nil end
-- Windows that come out of the icon clicked and go back into the dock. Diagnose
-- it with
--   hyprctl repl 'return __cybexos_window_flight_error'
local flight_ok, flight_error = pcall(require, "window_flight")
_G.__cybexos_window_flight_error = not flight_ok and tostring(flight_error) or nil
-- The room beside the clock's island. Diagnose it with
--   hyprctl repl 'return __cybexos_window_space_error'
local space_ok, space_error = pcall(require, "window_space")
_G.__cybexos_window_space_error = not space_ok and tostring(space_error) or nil
-- What helps you see where you are between tiles, and tiles that move together.
-- Diagnose them with
--   hyprctl repl 'return __cybexos_tile_marks_error' (or __cybexos_tile_moves_error)
local marks_ok, marks_error = pcall(require, "tile_marks")
_G.__cybexos_tile_marks_error = not marks_ok and tostring(marks_error) or nil
local moves_ok, moves_error = pcall(require, "tile_moves")
_G.__cybexos_tile_moves_error = not moves_ok and tostring(moves_error) or nil
-- The light on a window's edge. It needs the plugin the module above loads, and
-- nothing in it may keep windows from opening. Diagnose it with
--   hyprctl repl 'return __cybexos_window_light_error'
local light_ok, light_error = pcall(require, "window_light")
_G.__cybexos_window_light_error = not light_ok and tostring(light_error) or nil
-- Shaking the mouse to find the pointer, by the same plugin. Diagnose it with
--   hyprctl repl 'return __cybexos_pointer_shake_error'
local shake_ok, shake_error = pcall(require, "pointer_shake")
_G.__cybexos_pointer_shake_error = not shake_ok and tostring(shake_error) or nil

-- The existing system-theme owner remains the trigger; titlebars consume its
-- bounded JSON tokens and need no polling or compositor reload on theme edits.
if workspaces_ok and type(cybexos_system_theme) == "function" then
  local apply_theme = cybexos_system_theme
  cybexos_system_theme = function(path)
    apply_theme(path)
    require("workspaces").refresh_theme()
  end
end
