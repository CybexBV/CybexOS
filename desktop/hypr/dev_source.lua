-- The development checkout's Hyprland modules (`cybex dev enable`), or nil
-- for the installed ones.
--
-- cybexos-runtime alone decides whether a checkout is safe to run code from:
-- owned by this account, not world-writable, a git top level with the
-- desktop's entry files, named by a plain dev-source file. This asks it, so
-- the compositor and the shell always agree, and asks only when the switch
-- file exists: a normal session starts no process here.
--
-- Hyprland's SIGCHLD handler can reap the helper before pclose collects it,
-- which then reports nil,"No child processes",ECHILD (10 on Linux) even on
-- success (see workspace_state.lua). So the proof is the helper's output: one
-- absolute line naming a checkout's desktop/hypr folder that holds
-- bindings.lua. An explicit failure exit still counts as a failure.
return function(config_home, installed)
  local switch = io.open(config_home .. "/cybexos/dev-source", "r")
  if not switch then return nil end
  switch:close()
  local pipe = io.popen("cybexos-runtime path hypr-source 2>/dev/null", "r")
  if not pipe then return nil end
  local output = pipe:read(4097)
  local ok, reason, code = pipe:close()
  local completed = ok == true or (ok == nil and code == 10 and reason ~= "exit" and reason ~= "signal")
  if not completed or type(output) ~= "string" then return nil end
  local directory = output:match("^(/[^\n]+/desktop/hypr)\n$")
  -- Without a valid checkout the runtime names the installed folder.
  if not directory or directory == installed then return nil end
  local required = io.open(directory .. "/bindings.lua", "r")
  if not required then return nil end
  required:close()
  return directory
end
