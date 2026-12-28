local shell_cache = rawget(_G, "__cybexos_shell_json_cache") or {}

local function read_shell_json(allow_legacy)
  local home = os.getenv("HOME")
  if not home then return nil end
  local primary_key = home .. "\0primary"
  local primary = shell_cache[primary_key]
  if primary == nil then
    local file = io.open(home .. "/.config/cybexos/shell.json", "r")
    if file then
      primary = file:read("*a")
      file:close()
    else
      primary = false
    end
    shell_cache[primary_key] = primary
  end
  if primary then return primary end
  if not allow_legacy then return nil end
  local legacy_key = home .. "\0legacy"
  local legacy = shell_cache[legacy_key]
  if legacy == nil then
    local file = io.open(home .. "/.local/state/quickshell/shell-settings.json", "r")
    if file then
      legacy = file:read("*a")
      file:close()
    else
      legacy = false
    end
    shell_cache[legacy_key] = legacy
  end
  return legacy or nil
end

-- Keep compositor blur in step with the shell's persisted glass setting from
-- the first frame. Quickshell updates the named rule below at runtime; this
-- lightweight read covers compositor reloads and restarts before the shell has
-- a reason to emit a setting change. Without a stored choice glass is on, as
-- it is in the shell's defaults. High contrast turns glass off in the shell
-- (Theme.glassActive, Settings.applyGlassEffect), so it turns blur off here
-- too; reading glassEnabled alone brought blur back on every reload.
local function persisted_glass_enabled()
  local contents = read_shell_json(true)
  if not contents then return true end

  local function flag(key, default)
    local value = contents:match('[,{]%s*"' .. key .. '"%s*:%s*(%a+)')
    if value == "true" then return true end
    if value == "false" then return false end
    return default
  end
  return flag("glassEnabled", true) and not flag("highContrast", false)
end

-- Settings -> Appearance -> Pointer: hiding the pointer while typing and after
-- it rests, read the same way and for the same reason as glass above; the
-- shell applies a change through `hyprctl eval`. Only the offered idle times
-- count (Hyprland allows up to 20 seconds); anything else is off.
local function persisted_pointer()
  local contents = read_shell_json(false)
  if not contents then return false, 0 end
  local seconds = tonumber(contents:match('[,{]%s*"pointerHideIdle"%s*:%s*(%d+)'))
  local offered = { [3] = true, [10] = true, [20] = true }
  return contents:match('[,{]%s*"pointerHideTyping"%s*:%s*(%a+)') == "true",
    offered[seconds] and seconds or 0
end
local pointer_hide_typing, pointer_hide_idle = persisted_pointer()

-- Settings -> Appearance -> Pointer -> Shake to find the pointer, on unless
-- turned off. pointer_shake.lua hands it to the plugin once that is loaded.
local function persisted_pointer_shake()
  local contents = read_shell_json(false)
  return not contents or contents:match('[,{]%s*"pointerShake"%s*:%s*(%a+)') ~= "false"
end
function cybexos_pointer_shake(enabled)
  _G.__cybexos_pointer_shake = enabled == true
  local shake = package.loaded["pointer_shake"]
  if type(shake) == "table" then shake.apply() end
end
cybexos_pointer_shake(persisted_pointer_shake())

local function persisted_reduced_motion()
  local contents = read_shell_json(false)
  if not contents then return false end
  return contents:match('[,{]%s*"reducedMotion"%s*:%s*(%a+)') == "true"
end

-- Settings -> Appearance -> Optical effects, which High contrast turns off
-- too: whether opened windows get their light (window_light.lua). Read the same
-- way; the shell applies a change through `hyprctl eval`.
local function persisted_optical_effects()
  local contents = read_shell_json(false)
  if not contents then return true end
  return contents:match('[,{]%s*"opticalEffects"%s*:%s*(%a+)') ~= "false"
    and contents:match('[,{]%s*"highContrast"%s*:%s*(%a+)') ~= "true"
end
function cybexos_optical_effects(enabled) _G.__cybexos_optical_effects = enabled == true end
cybexos_optical_effects(persisted_optical_effects())

hl.config({
  general = {
    gaps_in = 5,
    gaps_out = 10,
    gaps_workspaces = 24,
    border_size = 1,
    layout = "dwindle",
    -- Super and an arrow stop at the last window that way (it gives a nudge,
    -- tile_marks.lua) instead of jumping to one somewhere else. A monitor on
    -- that side still takes the focus.
    no_focus_fallback = true,
    -- The colours in this table are the system theme's for the default dark
    -- appearance (theme_hyprland.py); the theme below replaces them.
    col = { active_border = "rgb(6b6e76)", inactive_border = "rgb(2a2e37)" },
  },
  cursor = { no_hardware_cursors = false, hide_on_key_press = pointer_hide_typing,
             inactive_timeout = pointer_hide_idle },
  decoration = {
    -- Match Quickshell's Theme.hugCornerSize (16 px) with the same circular
    -- corner curve as HugCorner.qml (rounding_power = 2.0).
    rounding = 16,
    rounding_power = 2.0,
    -- Whisper-light dimming separates active foreground focus from background
    -- windows without dulling readability; media apps opt out with no_dim.
    dim_inactive = true,
    dim_strength = 0.06,
    dim_around = 0.28,
    dim_special = 0.22,
    -- One Dual Kawase pass keeps 5K@120Hz workspace animations locked at
    -- 120 FPS while preserving rich frosted Liquid Glass vibrancy.
    blur = {
      enabled = true, size = 8, passes = 1, new_optimizations = true,
      ignore_opacity = true, vibrancy = 0.36, vibrancy_darkness = 0.08,
      noise = 0.013, contrast = 1.04, brightness = 0.98, popups = true,
    },
    shadow = {
      enabled = true, range = 36, render_power = 3, offset = { 0, 8 },
      color = "rgba(000000a8)", color_inactive = "rgba(00000052)",
    },
  },
  animations = { enabled = true },
  -- SDDM owns crash recovery: a new desktop requires a new authenticated login.
  -- Hyprland's random splash line (one reads "Segmentation fault (core
  -- dumped)") shows wherever no wallpaper covers the background, as in the
  -- image's installation-only session. The background is black, like the
  -- boot splash before it, for the moment before the early wallpaper fades
  -- in (early_wallpaper.lua); the shell's wallpaper then takes its place.
  misc = { force_default_wallpaper = 0, disable_hyprland_logo = true, disable_splash_rendering = true,
           focus_on_activate = false, disable_watchdog_warning = true, background_color = "rgb(000000)",
           animate_manual_resizes = true },
  -- Cybex OS brings Hyprland's updates with its own release notes: no
  -- "what's new" window after an update and no donation window twice a year.
  ecosystem = { no_update_news = true, no_donation_nag = true },
  xwayland = {
    force_zero_scaling = false,
  },
  group = {
    col = {
      border_active = "rgb(52b4ff)", border_inactive = "rgb(2a2e37)",
      border_locked_active = "rgb(ff8fa0)", border_locked_inactive = "rgb(2a2e37)",
    },
    groupbar = {
      font_family = "Inter",
      font_size = 11,
      font_weight_active = 600,
      font_weight_inactive = 500,
      height = 24,
      indicator_height = 0,
      gradients = true,
      gradient_rounding = 8,
      gradient_rounding_power = 2.0,
      gradient_round_only_edges = false,
      rounding = 8,
      rounding_power = 2.0,
      round_only_edges = false,
      gaps_in = 4,
      gaps_out = 4,
      text_padding = 8,
      blur = true,
      col = {
        active = "rgba(52b4ffe0)", inactive = "rgba(1e2432c7)",
        locked_active = "rgba(ff8fa0e0)", locked_inactive = "rgba(1e2432c7)",
      },
      text_color = "rgb(0f1219)", text_color_inactive = "rgb(c2cad8)",
      text_color_locked_active = "rgb(0f1219)", text_color_locked_inactive = "rgb(c2cad8)",
    },
  },
  dwindle = { preserve_split = true, split_width_multiplier = 1.0 },
  -- The strip has two ends, too.
  scrolling = { wrap_focus = false },
})

-- Capability-gated Hyprland 0.57+ predictive render scheduling.
-- Older 0.56 compositors skip this cleanly without recording config errors.
-- `render.new_render_scheduling` predicts VBlank deadlines so 5K@120Hz
-- dual-tile displays stay locked at 120 FPS instead of dropping frames.
local function has_config(key)
  if type(hl.get_config) ~= "function" then return false end
  local ok, value = pcall(hl.get_config, key)
  return ok and value ~= nil
end

if has_config("render.new_render_scheduling") then
  hl.config({ render = { new_render_scheduling = true } })
end

-- The system theme. The shell renders its colours into
-- ~/.local/state/cybexos/theme/hyprland.lua, a data-only table of the keys
-- below, and it is applied over the vendor colours above. That file is state
-- the shell rewrites, so nothing in it may stop the compositor from starting:
-- a missing file keeps the vendor colours, every file is loaded in an empty
-- environment and checked key by key, and a damaged one is ignored. Diagnose
-- one with
--   hyprctl repl 'return __cybexos_system_theme.error'
-- A theme change reaches a running compositor through
--   hyprctl eval 'cybexos_system_theme(PATH)'
-- rather than a config reload, which would also re-read glass and display
-- state the shell changes at runtime. user.lua loads after this and keeps
-- winning: a key whose live value is no longer the one the theme last applied
-- was set by someone else, and a live change leaves it alone until the next
-- config reload.
local system_theme = rawget(_G, "__cybexos_system_theme") or {}
_G.__cybexos_system_theme = system_theme
local THEME_KEYS = {
  "general.col.active_border", "general.col.inactive_border",
  "decoration.shadow.color", "decoration.shadow.color_inactive",
  "group.col.border_active", "group.col.border_inactive",
  "group.col.border_locked_active", "group.col.border_locked_inactive",
  "group.groupbar.col.active", "group.groupbar.col.inactive",
  "group.groupbar.col.locked_active", "group.groupbar.col.locked_inactive",
  "group.groupbar.text_color", "group.groupbar.text_color_inactive",
  "group.groupbar.text_color_locked_active", "group.groupbar.text_color_locked_inactive",
}
local THEME_MAX_BYTES = 65536

local function system_theme_path()
  local state = os.getenv("XDG_STATE_HOME")
  if not state or state == "" then
    local home = os.getenv("HOME")
    if not home then return nil end
    state = home .. "/.local/state"
  end
  return state .. "/cybexos/theme/hyprland.lua"
end

-- {dotted key = colour} for the theme keys a file sets, nil when there is no
-- file, or an error. Keys this version does not know are ignored, so a newer
-- renderer never makes an older compositor config drop the whole theme.
local function read_system_theme(path)
  local file, reason, code = io.open(path, "r")
  if not file then
    if code == 2 then return nil end
    error(reason, 0)
  end
  local text = file:read(THEME_MAX_BYTES + 1)
  file:close()
  if not text or #text > THEME_MAX_BYTES then
    error(path .. ": empty or too large", 0)
  end
  local chunk, syntax = load(text, "=" .. path, "t", {})
  if not chunk then error(syntax, 0) end
  local data = chunk()
  if type(data) ~= "table" then error(path .. ": does not return a table", 0) end
  local values = {}
  for _, key in ipairs(THEME_KEYS) do
    local node = data
    for part in key:gmatch("[^.]+") do
      if type(node) ~= "table" then node = nil break end
      node = node[part]
    end
    if node ~= nil then
      if type(node) ~= "string" or not (node:match("^rgb%(%x%x%x%x%x%x%)$")
          or node:match("^rgba%(%x%x%x%x%x%x%x%x%)$")) then
        error(path .. ": " .. key .. " is not rgb(rrggbb) or rgba(rrggbbaa)", 0)
      end
      values[key] = node
    end
  end
  return values
end

local function apply_system_theme(values)
  local config, any = {}, false
  for key, value in pairs(values) do
    local node, parts = config, {}
    for part in key:gmatch("[^.]+") do parts[#parts + 1] = part end
    for i = 1, #parts - 1 do
      node[parts[i]] = node[parts[i]] or {}
      node = node[parts[i]]
    end
    node[parts[#parts]] = value
    any = true
  end
  if any then hl.config(config) end
end

-- What each key holds now, comparable across calls: hl.get_config returns a
-- colour as "0xAARRGGBB" and a gradient as { colors = {...}, angle = n }.
local function system_theme_snapshot()
  local snapshot = {}
  if type(hl.get_config) ~= "function" then return snapshot end
  for _, key in ipairs(THEME_KEYS) do
    local ok, value = pcall(hl.get_config, key)
    if ok and type(value) == "table" then
      local colors = {}
      for i, color in ipairs(type(value.colors) == "table" and value.colors or {}) do
        colors[i] = tostring(color)
      end
      value = table.concat(colors, " ") .. " " .. tostring(value.angle)
    end
    snapshot[key] = ok and tostring(value) or nil
  end
  return snapshot
end

function cybexos_system_theme(path)
  local values = read_system_theme(path)
  if not values then error(path .. ": no such file", 0) end
  local applied, current, owned = system_theme.applied or {}, system_theme_snapshot(), {}
  for key, value in pairs(values) do
    if applied[key] == nil or applied[key] == current[key] then owned[key] = value end
  end
  apply_system_theme(owned)
  local after = system_theme_snapshot()
  for key in pairs(owned) do applied[key] = after[key] end
  system_theme.applied = applied
  system_theme.error = nil
end

system_theme.error = nil
local theme_path = system_theme_path()
if theme_path then
  local theme_ok, theme_values = pcall(read_system_theme, theme_path)
  if theme_ok and theme_values then
    theme_ok, theme_values = pcall(apply_system_theme, theme_values)
  end
  if not theme_ok then system_theme.error = tostring(theme_values) end
end
-- The baseline a live change compares against, taken before user.lua runs.
system_theme.applied = system_theme_snapshot()

-- How things move. Windows and workspaces hang on one spring: press again while
-- a window still moves and it goes on from where it is at the speed it has,
-- also when it turns back (the titlebars plugin gives that speed its
-- direction, cybexosMotion.cpp). It arrives in about 0.45 seconds and passes
-- its place by less than 2 pixels. Hyprland has springs from 0.57 on; an older
-- one keeps the curves windows had before.
--
-- Everything else takes one of the six lengths the shell uses too (tenths of a
-- second here):
--   quick 0.9   brief 1.4   steady 2.1   calm 3.2   slow 4.8   grand 7.2
-- What leaves is brief, what comes or changes is steady, and the border and
-- the zoom, which the eye follows, are calm.
local BRIEF, STEADY, CALM, SLOW = 1.4, 2.1, 3.2, 4.8
local major, minor = tostring(type(hl.version) == "function" and hl.version() or ""):match("^v?(%d+)%.(%d+)")
local springs = major ~= nil and (tonumber(major) > 0 or tonumber(minor) >= 57)
if springs then
  hl.curve("cybexWindow", { type = "spring", mass = 1, stiffness = 320, damping = 32 })
else
  hl.curve("easeOutQuint", { type = "bezier", points = { { 0.23, 1.0 }, { 0.32, 1.0 } } })
end
local function moves(leaf, style, speed, bezier)
  hl.animation(springs and { leaf = leaf, enabled = true, speed = 1, spring = "cybexWindow", style = style }
    or { leaf = leaf, enabled = true, speed = speed, bezier = bezier, style = style })
end
hl.curve("almostLinear", { type = "bezier", points = { { 0.5, 0.5 }, { 0.75, 1.0 } } })
hl.curve("cybexEnter", { type = "bezier", points = { { 0.05, 0.7 }, { 0.1, 1.0 } } })
hl.curve("cybexSpring", { type = "bezier", points = { { 0.16, 1.04 }, { 0.30, 1.0 } } })
hl.curve("cybexGlide", { type = "bezier", points = { { 0.22, 0.88 }, { 0.36, 1.0 } } })
hl.curve("cybexExit", { type = "bezier", points = { { 0.36, 0.0 }, { 0.80, 1.0 } } })
moves("windows", nil, SLOW, "easeOutQuint")
moves("windowsIn", "popin 87%", SLOW, "easeOutQuint")
moves("windowsMove", nil, SLOW, "easeOutQuint")
moves("workspaces", "slide", CALM, "cybexGlide")
moves("specialWorkspace", "slidevert", CALM, "cybexGlide")
hl.animation({ leaf = "windowsOut", enabled = true, speed = BRIEF, bezier = "linear", style = "popin 87%" })
hl.animation({ leaf = "border", enabled = true, speed = CALM, bezier = "cybexEnter" })
-- The border is one flat colour, so turning its gradient would repaint every
-- opened and focused window for nearly a second with nothing to see.
hl.animation({ leaf = "borderangle", enabled = false })
hl.animation({ leaf = "fade", enabled = true, speed = STEADY, bezier = "cybexEnter" })
hl.animation({ leaf = "fadeIn", enabled = true, speed = STEADY, bezier = "almostLinear" })
hl.animation({ leaf = "fadeOut", enabled = true, speed = BRIEF, bezier = "almostLinear" })
hl.animation({ leaf = "fadeSwitch", enabled = true, speed = STEADY, bezier = "cybexGlide" })
hl.animation({ leaf = "fadeShadow", enabled = true, speed = STEADY, bezier = "cybexGlide" })
hl.animation({ leaf = "fadeDim", enabled = true, speed = STEADY, bezier = "cybexGlide" })
hl.animation({ leaf = "layersIn", enabled = true, speed = STEADY, bezier = "cybexSpring", style = "popin 92%" })
hl.animation({ leaf = "layersOut", enabled = true, speed = BRIEF, bezier = "cybexExit", style = "fade" })
hl.animation({ leaf = "fadeLayersIn", enabled = true, speed = STEADY, bezier = "cybexEnter" })
hl.animation({ leaf = "fadeLayersOut", enabled = true, speed = BRIEF, bezier = "cybexExit" })
hl.animation({ leaf = "fadePopupsIn", enabled = true, speed = STEADY, bezier = "cybexEnter" })
hl.animation({ leaf = "fadePopupsOut", enabled = true, speed = BRIEF, bezier = "cybexExit" })
hl.animation({ leaf = "zoomFactor", enabled = true, speed = CALM, bezier = "cybexGlide" })
-- A display comes up at its real size. Hyprland zooms each new output in from
-- twice its size, from its first frames on, which the early wallpaper would
-- show as the whole desktop shrinking into place just as the boot splash
-- leaves; the shell's Reduce motion can't reach it either.
hl.animation({ leaf = "monitorAdded", enabled = false })

-- Quickshell surfaces resize and remap as views open. Keep those operations
-- instantaneous so the menubar itself never replays a layer animation.
hl.layer_rule({
  name = "quickshell-no-animation",
  match = { namespace = [[^(qs-(bar|bar-popout|launcher|notifications|osd|shortcuts|wallpaper|overview|switcher|capture-studio|dock|dock-menu|assistant|screen-corners|welcome|welcome-resume|dictation|dictation-offer|dictation-history|network-overlay|password|webcam|polkit|recovery|cover)|omarchy-(keyboard-panel|keyboard-panel-dismiss|speed-test))$]] },
  no_anim = true,
})

-- The early wallpaper (swaybg, early_wallpaper.lua) fades in over the black
-- background and only fades: never a slide or pop-in, whatever the layer
-- animations are set to. It stays beneath the shell's wallpaper whichever
-- maps first (Hyprland draws a higher order earlier), and goes once the
-- shell's identical picture is on top of it, so its fade out is never seen.
hl.layer_rule({
  name = "early-wallpaper",
  match = { namespace = "^wallpaper$" },
  animation = "fade",
  order = 1,
})

-- The screenshot overlay (Omasnap) appears and leaves at once. It stays
-- visible to screen capture: hiding it would black out its whole layer in
-- captures, and a scrolling capture records the screen through it.
hl.layer_rule({
  name = "omasnap-no-animation",
  match = { namespace = "^omasnap$" },
  no_anim = true,
})

-- Blur behind the glass. The wallpaper layer is deliberately absent: it is
-- opaque and at the bottom, so blurring it would only cost a pass. So is the
-- window overview: its backdrop is the wallpaper, and a blur behind live
-- window captures would be recomputed on every frame.
--
-- Blur is applied per pixel of the *surface*, and each of these spans more
-- than the shape it draws: the menubar's layer runs past the slab to leave room
-- for tooltips, a panel's runs past the card. Anything drawn into that margin
-- gets blurred along with the shape, at the full size of the layer — which is
-- why none of these surfaces carries a drop shadow any more. Glass over a real
-- blur already reads as floating; a shadow into the margin read as a haze band.
--
-- So ignore_alpha only has to skip pixels nothing was drawn on. Every surface
-- that must blur is well clear of it: the menubar's glass is 0.52, a panel's
-- 0.72, the full-screen scrims 0.42.
-- Intentionally global: Settings.qml reaches this stable handle through
-- `hyprctl eval` so switching glass never has to remap a layer surface.
quickshell_blur_rule = hl.layer_rule({
  name = "quickshell-blur",
  enabled = persisted_glass_enabled(),
  match = { namespace = [[^qs-(bar|bar-popout|launcher|notifications|osd|shortcuts|dock|dock-menu|assistant|switcher|capture-studio|dictation-offer|dictation-history|network-overlay|password|polkit)$]] },
  blur = true,
  ignore_alpha = 0.1,
})

-- Power saver keeps blur to one pass and disables
-- animations. Quickshell calls cybexos_power_saver() through `hyprctl eval`
-- when it starts, whenever the power profile changes, and after every config
-- reload: Hyprland 0.56 rebuilds the Lua state on a reload, so _G does not
-- survive it and the shell sends the saver again (Settings.compositorReloaded).
-- What the saver replaced is read live, so switching it off later restores
-- what was there before, including an override from user.lua.
local power_saver = rawget(_G, "__cybexos_power_saver") or {}
_G.__cybexos_power_saver = power_saver
local power_saver_config = { decoration = { blur = { passes = 1 } }, animations = { enabled = false } }
-- Game mode and Reduced motion (below) also hold animations off. One shared
-- hold table tracks every active holder so whichever turns off last restores
-- the pre-override `animations.enabled` (including any user.lua override).
local game_mode = { error = nil }
_G.__cybexos_game_mode = game_mode
local anim_holds = rawget(_G, "__cybexos_anim_holds")
  or { power_saver = false, game_mode = false, reduced_motion = false, restore = nil }
_G.__cybexos_anim_holds = anim_holds

local function any_anim_hold()
  return anim_holds.power_saver or anim_holds.game_mode or anim_holds.reduced_motion
end

local function set_anim_hold(key, enabled)
  if enabled then
    if not any_anim_hold() then
      anim_holds.restore = hl.get_config("animations.enabled")
    end
    anim_holds[key] = true
    return false
  end
  anim_holds[key] = false
  if any_anim_hold() then
    return nil
  end
  local prev = anim_holds.restore
  anim_holds.restore = nil
  return prev
end

function cybexos_reduced_motion(enabled)
  if enabled and not anim_holds.reduced_motion then
    set_anim_hold("reduced_motion", true)
    hl.config({ animations = { enabled = false } })
  elseif not enabled and anim_holds.reduced_motion then
    local restored = set_anim_hold("reduced_motion", false)
    if restored ~= nil then
      hl.config({ animations = { enabled = restored } })
    end
  end
end

if persisted_reduced_motion() then
  hl.on("config.reloaded", function()
    cybexos_reduced_motion(true)
  end)
  if not any_anim_hold() then
    anim_holds.restore = true
  end
  anim_holds.reduced_motion = true
  hl.config({ animations = { enabled = false } })
end

function cybexos_power_saver(enabled)
  if enabled and not power_saver.restore then
    local restore = {
      passes = hl.get_config("decoration.blur.passes"),
    }
    set_anim_hold("power_saver", true)
    hl.config(power_saver_config)
    power_saver.restore = restore
  elseif not enabled and power_saver.restore then
    local restored_anim = set_anim_hold("power_saver", false)
    local patch = { decoration = { blur = { passes = power_saver.restore.passes } } }
    if restored_anim ~= nil then
      patch.animations = { enabled = restored_anim }
    end
    hl.config(patch)
    power_saver.restore = nil
  end
end

if power_saver.restore then hl.config(power_saver_config) end

hl.window_rule({ match = { title = [[^Cybex OS Settings$]] }, float = true, center = true })
hl.window_rule({ match = { title = [[^Software Update$]] }, float = true, center = true })
-- The shell's own windows are as round as its panels (Theme.appWindowRadius).
hl.window_rule({ match = { title = [[^(Cybex OS Settings|Cybex OS Software|Software Update)$]] }, rounding = 24 })
hl.window_rule({ match = { class = [[xdg-desktop-portal-gtk]] }, float = true, dim_around = true })
-- GNOME Online Accounts' sign-in dialog, opened by Settings
-- (cybexos-goa-account): small and floating in the top-right corner, so it
-- neither fills an empty workspace nor covers the browser page it opens.
hl.window_rule({ match = { class = [[^cybexos-online-accounts$]] }, float = true, move = "monitor_w-window_w-24 72" })
-- Folio's Open and Save dialogs, for every app that asks the portal: a
-- window of their own (not attached to the app), so float and centre them
-- at the size Folio opens them, over whatever asked.
hl.window_rule({ match = { class = [[^folio-chooser$]] }, float = true, center = true, size = { 875, 600 }, dim_around = true })
-- A lone tiled window uses 70% of an external display's logical width.
-- Laptop displays and workspaces with multiple tiled windows keep normal gaps.
local previous = rawget(_G, "__cybexos_single_window_width")
if previous then
  previous.subscription:remove()
  for _, entry in pairs(previous.rules) do entry.rule:set_enabled(false) end
end
local policy = { rules = {}, suspended = false }
_G.__cybexos_single_window_width = policy

-- Game mode turns every gap off, these margins included.
function policy.suspend(value)
  policy.suspended = value
  for _, entry in pairs(policy.rules) do entry.rule:set_enabled(not value) end
end

local function update_single_window_width()
  local connected = {}
  for _, monitor in ipairs(hl.get_monitors()) do
    if not monitor.name:match("^eDP%-") and not monitor.name:match("^LVDS%-")
        and not monitor.is_mirror then
      connected[monitor.name] = true
      local rotated = monitor.transform % 2 == 1
      local width = (rotated and monitor.height or monitor.width) / monitor.scale
      local margin = math.floor(width * 0.15 + 0.5)
      local entry = policy.rules[monitor.name]
      if not entry or entry.margin ~= margin then
        if entry then entry.rule:set_enabled(false) end
        policy.rules[monitor.name] = {
          margin = margin,
          rule = hl.workspace_rule({
            workspace = "m[" .. monitor.name .. "] w[t1]",
            gaps_out = { top = 10, right = margin, bottom = 10, left = margin },
          }),
        }
        if policy.suspended then policy.rules[monitor.name].rule:set_enabled(false) end
      end
    end
  end
  for name, entry in pairs(policy.rules) do
    if not connected[name] then
      entry.rule:set_enabled(false)
      policy.rules[name] = nil
    end
  end
end

policy.subscription = hl.on("monitor.layout_changed", update_single_window_width)
update_single_window_width()

-- Game mode (the game-mode helper; docs/keyboard-shortcuts.md) turns animations,
-- blur, shadows, window rounding and gaps off for games, and the helper holds
-- idle locking off. `game-mode on|off` calls cybexos_game_mode() through
-- `hyprctl eval`; what it replaced is kept here and put back exactly.
--
-- A config reload starts a fresh Lua state with every value back at its
-- configured default, so the helper's state file is what carries game mode
-- across one: when $XDG_RUNTIME_DIR/cybexos/game-mode.json is on for this
-- compositor instance, game mode is applied again once the whole
-- configuration, user.lua included, has loaded, and turning it off then
-- restores the reloaded values. A new login is a new instance, so a file left
-- behind never applies there. The file is data the helper writes: two fields
-- are matched in it and nothing in it is evaluated. Diagnose with
--   hyprctl repl 'return __cybexos_game_mode.error'
local GAME_MODE_KEYS = {
  "animations.enabled", "decoration.blur.enabled", "decoration.shadow.enabled",
  "decoration.rounding", "general.gaps_in", "general.gaps_out",
}
local GAME_MODE_VALUES = {
  ["animations.enabled"] = false, ["decoration.blur.enabled"] = false,
  ["decoration.shadow.enabled"] = false, ["decoration.rounding"] = 0,
  ["general.gaps_in"] = 0, ["general.gaps_out"] = 0,
}
local GAME_MODE_MAX_BYTES = 4096

local function nested_config(values)
  local config = {}
  for _, key in ipairs(GAME_MODE_KEYS) do
    if values[key] ~= nil then
      local node, parts = config, {}
      for part in key:gmatch("[^.]+") do parts[#parts + 1] = part end
      for i = 1, #parts - 1 do
        node[parts[i]] = node[parts[i]] or {}
        node = node[parts[i]]
      end
      node[parts[#parts]] = values[key]
    end
  end
  return config
end

function cybexos_game_mode(enabled)
  if enabled and not game_mode.restore then
    local restore = {}
    for _, key in ipairs(GAME_MODE_KEYS) do
      if key ~= "animations.enabled" then restore[key] = hl.get_config(key) end
    end
    set_anim_hold("game_mode", true)
    hl.config(nested_config(GAME_MODE_VALUES))
    game_mode.restore = restore
    policy.suspend(true)
  elseif not enabled and game_mode.restore then
    local restored = {}
    for key, val in pairs(game_mode.restore) do restored[key] = val end
    local restored_anim = set_anim_hold("game_mode", false)
    if restored_anim ~= nil then
      restored["animations.enabled"] = restored_anim
    end
    hl.config(nested_config(restored))
    game_mode.restore = nil
    policy.suspend(false)
  end
  game_mode.error = nil
  return game_mode.restore ~= nil
end

local function game_mode_requested()
  local runtime = os.getenv("XDG_RUNTIME_DIR")
  local instance = os.getenv("HYPRLAND_INSTANCE_SIGNATURE")
  if not runtime or runtime == "" or not instance or instance == "" then return false end
  local file = io.open(runtime .. "/cybexos/game-mode.json", "r")
  if not file then return false end
  local text = file:read(GAME_MODE_MAX_BYTES + 1)
  file:close()
  if not text or #text > GAME_MODE_MAX_BYTES then return false end
  return text:match('[,{]%s*"active"%s*:%s*(%a+)') == "true"
    and text:match('[,{]%s*"instance"%s*:%s*"([^"\\]*)"') == instance
end

if game_mode_requested() then
  hl.on("config.reloaded", function()
    local ok, failure = pcall(cybexos_game_mode, true)
    if not ok then game_mode.error = tostring(failure) end
  end)
end

hl.window_rule({ match = { class = [[.*]] }, suppress_event = "maximize" })
hl.window_rule({ match = { class = [[.*]] }, opacity = "1.0 1.0" })
-- Tiled windows sit in a 10 px grid; drop shadows belong to floating windows
-- so shadows never bleed across tiled gaps.
hl.window_rule({ name = "tiled-no-shadow", match = { float = false }, no_shadow = true })
hl.window_rule({ match = { class = [[1[pP]assword]] }, float = true, center = true, size = { 875, 600 }, no_screen_share = true, dim_around = true })
-- Folio's Space preview.
hl.window_rule({ match = { class = [[^folio-preview$]] }, float = true, center = true, size = "monitor_w*0.6 monitor_h*0.7" })
hl.window_rule({ match = { class = [[(localsend_app|org\.localsend\.localsend_app)]] }, float = true, center = true, size = { 875, 600 } })
hl.window_rule({ match = { class = [[org\.gnome\.Calculator]] }, float = true })
hl.window_rule({ match = { class = [[(imv|mpv)]] }, float = true, center = true })
hl.window_rule({ match = { class = [[(google-chrome|brave-(browser|origin))]], title = [[^Notification.*]] }, float = true, no_initial_focus = true, pin = true })
hl.window_rule({ match = { class = [[(vlc|mpv|imv|zoom)]] }, opacity = "1 1", no_dim = true })
