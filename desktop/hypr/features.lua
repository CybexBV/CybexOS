local function env_flag(name)
  local value = os.getenv(name)
  if value ~= nil then return value end
  -- Arch sessions started before cybexos-session imported environment.d may
  -- not have CYBEXOS_XPS_2026 in Hyprland's own environment yet; read the
  -- managed hardware environment drop-in as a fallback.
  local file = io.open("/etc/environment.d/91-cybexos-hardware.conf", "r")
  if not file then return nil end
  local prefix = name .. "="
  for line in file:lines() do
    if line:sub(1, #prefix) == prefix then
      file:close()
      return line:sub(#prefix + 1):gsub("\r$", "")
    end
  end
  file:close()
  return nil
end

return {
  developer_tools = os.getenv("CYBEXOS_DEVELOPER_TOOLS") ~= "0",
  assistant = os.getenv("CYBEXOS_ASSISTANT") ~= "0",
  proprietary_apps = os.getenv("CYBEXOS_PROPRIETARY_APPS") == "1",
  xps_2026 = env_flag("CYBEXOS_XPS_2026") == "1",
}
