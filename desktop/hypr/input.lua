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

local function persisted_scroll_factor()
  local contents = read_shell_json(true)
  if not contents then return 1.0 end

  local value = tonumber(contents:match('"scrollFactor"%s*:%s*([%d%.]+)'))
  if value and value >= 0.2 and value <= 2.0 then return value end
  return 1.0
end

-- Saved input preferences reuse the release's option defaults.
_G.__cybexos_vendor_keyboard_options = "compose:caps,lv3:ralt_switch"

hl.config({
  input = {
    kb_layout = "us",
    kb_variant = "",
    -- Keep left Alt available to applications (for example Codex Alt+Up).
    kb_options = _G.__cybexos_vendor_keyboard_options,
    follow_mouse = 1,
    natural_scroll = true,
    repeat_rate = 40,
    repeat_delay = 250,
    -- Forcing Num Lock while rebuilding a keymap can emit modifiers before
    -- prebuilt Hyprland has replaced its keymap fd, disconnecting clients
    -- when the active layout is removed. Do not force it during reloads.
    numlock_by_default = false,
    touchpad = {
      natural_scroll = true,
      disable_while_typing = true,
      tap_to_click = true,
      scroll_factor = persisted_scroll_factor(),
    },
  },
  gestures = {
    workspace_swipe_distance = 220,
    workspace_swipe_cancel_ratio = 0.25,
    workspace_swipe_min_speed_to_force = 15,
    workspace_swipe_direction_lock = true,
    workspace_swipe_direction_lock_threshold = 10,
    workspace_swipe_create_new = true,
  },
})

-- Touchpad gestures: three fingers sideways switch workspace, three fingers
-- up open the overview and three down close it. Four fingers sideways pull the
-- row of windows along in the Scrolling layout and do nothing in the others.
-- Settings -> Touchpad can turn the workspace swipe off
-- through input_preferences.lua, which calls _G.__cybexos_gestures.remove().
--
-- Hyprland rejects a gesture that an earlier one overshadows, so a personal
-- gesture in user.lua on the same fingers and direction would otherwise show
-- a configuration error. While the configuration loads, hl.gesture first
-- retires any Cybex OS gesture the new one overlaps: user.lua keeps winning,
-- as it does for every other setting. Each reload starts a fresh Lua state,
-- so this wrapper never stacks.
local gestures = { active = {} }
_G.__cybexos_gestures = gestures
local add_gesture = hl.gesture
local SWIPE_DIRECTIONS = {
  left = { left = true }, l = { left = true },
  right = { right = true }, r = { right = true },
  up = { up = true }, u = { up = true }, top = { up = true }, t = { up = true },
  down = { down = true }, d = { down = true }, bottom = { down = true }, b = { down = true },
  horizontal = { left = true, right = true }, horiz = { left = true, right = true },
  vertical = { up = true, down = true }, vert = { up = true, down = true },
  swipe = { left = true, right = true, up = true, down = true },
}

local function swipe_directions(direction)
  return type(direction) == "string" and SWIPE_DIRECTIONS[direction:lower()] or nil
end

local function overlaps(first, second)
  for direction in pairs(first) do
    if second[direction] then return true end
  end
  return false
end

local function same_directions(first, second)
  for direction in pairs(first) do
    if not second[direction] then return false end
  end
  for direction in pairs(second) do
    if not first[direction] then return false end
  end
  return true
end

local function unset(entry)
  add_gesture({ fingers = entry.fingers, direction = entry.direction, action = "unset" })
end

-- Retires the named Cybex OS gesture; false when it is not registered.
function gestures.remove(name)
  for index, entry in ipairs(gestures.active) do
    if entry.name == name then
      table.remove(gestures.active, index)
      unset(entry)
      return true
    end
  end
  return false
end

if type(add_gesture) == "function" then
  hl.gesture = function(spec)
    local wanted = type(spec) == "table" and (spec.mods == nil or spec.mods == "")
      and swipe_directions(spec.direction)
    if wanted then
      for index = #gestures.active, 1, -1 do
        local entry = gestures.active[index]
        local ours = swipe_directions(entry.direction)
        if entry.fingers == spec.fingers then
          if spec.action == "unset" then
            -- Hyprland removes only an exact match; the caller's own unset
            -- retires ours, so it must not be unset twice.
            if same_directions(ours, wanted) then table.remove(gestures.active, index) end
          elseif overlaps(ours, wanted) then
            table.remove(gestures.active, index)
            unset(entry)
          end
        end
      end
    end
    return add_gesture(spec)
  end

  local home = os.getenv("HOME") or ""
  local function vendor_gesture(name, spec)
    add_gesture(spec)
    gestures.active[#gestures.active + 1] = { name = name, fingers = spec.fingers, direction = spec.direction }
  end
  vendor_gesture("workspace", { fingers = 3, direction = "horizontal", action = "workspace" })
  -- The titlebars plugin keeps the row right under the fingers and lets it go
  -- on at their speed (cybexosStrip.cpp). An older Hyprland has no such gesture.
  local major, minor = tostring(type(hl.version) == "function" and hl.version() or ""):match("^v?(%d+)%.(%d+)")
  if major and (tonumber(major) > 0 or tonumber(minor) >= 57) then
    vendor_gesture("row", { fingers = 4, direction = "horizontal", action = "scroll_move" })
  end
  -- The overview goes with the fingers. The shell draws that and decides what
  -- happens when they let go (Common/Overview.qml); this only tells it what
  -- they do, over Hyprland's event socket.
  local function overview_swipe(way)
    local function tell(...) hl.dispatch(hl.dsp.event("cybexos-overview " .. string.format(...))) end
    return {
      start = function() tell("%s", way) end,
      update = function(event)
        if event.delta then tell("move %.2f %d", event.delta.y, math.floor(event.time_ms or 0)) end
      end,
      finish = function(event)
        tell("%s %d", event.cancelled and "cancel" or "end", math.floor(event.time_ms or 0))
      end,
    }
  end
  vendor_gesture("overview", { fingers = 3, direction = "up", action = overview_swipe("up") })
  vendor_gesture("overview-close", { fingers = 3, direction = "down", action = overview_swipe("down") })
end
