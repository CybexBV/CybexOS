return {
  developer_tools = os.getenv("CYBEXOS_DEVELOPER_TOOLS") ~= "0",
  assistant = os.getenv("CYBEXOS_ASSISTANT") ~= "0",
  proprietary_apps = os.getenv("CYBEXOS_PROPRIETARY_APPS") == "1",
  xps_2026 = os.getenv("CYBEXOS_XPS_2026") == "1",
}
