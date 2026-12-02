-- The early wallpaper: the person's wallpaper from Hyprland's first frames
-- until the shell's own is on screen.
--
-- Hyprland draws nothing but its black background until a client draws over
-- it, and the shell takes seconds to load after login (4.6 s on the first
-- boot after an update). autostart.lua calls start() as Hyprland renders its
-- first frame: swaybg, one small program with no configuration file, shows
-- the picture the system theme last exported (tokens.json's `wallpaper`,
-- Common/SystemTheme.qml) on every output, scaled to fill it as the shell
-- does, over the theme's base colour. It fades in (looknfeel.lua). Without a
-- picture it can show (no tokens yet, a missing file, a video or any other
-- file the shell's wallpaper doesn't draw) it shows the base colour alone,
-- which is also what the shell's wallpaper falls back to (shell.qml).
--
-- It records its process and this compositor in
-- $XDG_RUNTIME_DIR/cybexos/early-wallpaper. The shell
-- (Common/EarlyWallpaper.qml) draws nothing over it until its own picture is
-- ready and then stops it. hyprland.start fires once per compositor, so a
-- configuration reload or a shell restart never starts a second one.
local data = require("workspace_state")

local M = {}

-- Common/Theme.qml's darkBackground: a fresh installation's base colour.
M.DEFAULT_COLOR = "#1a1917"
-- What the shell's wallpaper folder offers (Common/Wallpaper.qml).
M.PICTURES = { jpg = true, jpeg = true, png = true, webp = true }
M.MAX_PATH = 4096

function M.tokens_path()
  local override = os.getenv("CYBEXOS_THEME_STATE_DIR")
  if override and override ~= "" then return override .. "/tokens.json" end
  local state = os.getenv("XDG_STATE_HOME")
  if not state or state == "" then
    local home = os.getenv("HOME")
    if not home then return nil end
    state = home .. "/.local/state"
  end
  return state .. "/cybexos/theme/tokens.json"
end

-- The tokens' base colour and wallpaper path; a malformed file is ignored as
-- a whole, as the other targets of the system theme do.
local function validate(document)
  assert(data.object(document) and document.v == 1 and data.object(document.colors))
  local color = document.colors.background
  assert(type(color) == "string" and color:match("^#%x%x%x%x%x%x$"))
  local wallpaper = document.wallpaper
  if not (data.string(wallpaper, M.MAX_PATH) and wallpaper:sub(1, 1) == "/") then wallpaper = nil end
  return { color = color:lower(), wallpaper = wallpaper }
end

-- A picture the shell draws too: one of its formats, and a file that can be
-- read. Anything else shows the colour alone rather than a picture the shell
-- would then replace with that colour.
function M.picture(path)
  if not path then return nil end
  local extension = path:match("%.([%w]+)$")
  if not extension or not M.PICTURES[extension:lower()] then return nil end
  local file = io.open(path, "rb")
  if not file then return nil end
  local first = file:read(1)
  file:close()
  return first and path or nil
end

-- The colour and the picture (or nil) to show.
function M.choose(path)
  local tokens = data.read(path or M.tokens_path(), validate)
  if not tokens then return M.DEFAULT_COLOR, nil end
  return tokens.color, M.picture(tokens.wallpaper)
end

local function quote(value)
  return "'" .. (value:gsub("'", "'\\''")) .. "'"
end

-- The shell command Hyprland runs. It writes the marker before swaybg
-- replaces it under the same process id, and starts nothing when swaybg is
-- not installed or the marker can't be written: the shell would then never
-- stop it, or wait on one that isn't there.
function M.command(color, picture)
  local swaybg = "swaybg -o '*' -c " .. quote(color)
  if picture then swaybg = swaybg .. " -m fill -i " .. quote(picture) end
  return table.concat({
    "command -v swaybg >/dev/null || exit 0",
    'dir="${XDG_RUNTIME_DIR:?}/cybexos"',
    'mkdir -p -m 0700 "$dir" || exit 0',
    'printf \'%s %s\\n\' "$$" "$HYPRLAND_INSTANCE_SIGNATURE" > "$dir/early-wallpaper" || exit 0',
    "exec " .. swaybg,
  }, "\n")
end

function M.start()
  hl.exec_cmd(M.command(M.choose()))
end

return M
