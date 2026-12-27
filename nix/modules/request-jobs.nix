# What cybexos-request does, by its first argument (lifecycle/cybexos/cli.py's
# request()): the polkit action each job gets in lifecycle.nix. A terminal
# without the desktop shows these texts; the desktop's password box has its own
# for the same actions (desktop/quickshell/Common/PolkitHelpers.js), and
# tests/quickshell/polkit.test.cjs keeps the three lists equal.
{
  apply = { en = "install the prepared update or system change"; nl = "de voorbereide update of systeemwijziging installeren"; };
  automatic = { en = "change which updates install by themselves"; nl = "wijzigen welke updates vanzelf worden geïnstalleerd"; };
  channel = { en = "change the release channel"; nl = "het releasekanaal wijzigen"; };
  confirm = { en = "keep the version that is running"; nl = "de versie die nu draait behouden"; };
  discard = { en = "discard the prepared update"; nl = "de voorbereide update weggooien"; };
  maintenance-clean = { en = "free up disk space"; nl = "schijfruimte vrijmaken"; };
  maintenance-pin = { en = "change which version is kept for recovery"; nl = "wijzigen welke versie voor herstel wordt bewaard"; };
  maintenance-policy = { en = "change what is kept for recovery"; nl = "wijzigen wat voor herstel wordt bewaard"; };
  maintenance-preview = { en = "check how much disk space can be freed"; nl = "controleren hoeveel schijfruimte vrij kan komen"; };
  maintenance-resume = { en = "finish freeing up disk space"; nl = "het vrijmaken van schijfruimte afmaken"; };
  packages = { en = "change when system packages are updated"; nl = "wijzigen wanneer systeempakketten worden bijgewerkt"; };
  region = { en = "change the language and region"; nl = "de taal en regio wijzigen"; };
  retry-failed = { en = "allow a version that failed to be tried again"; nl = "een mislukte versie opnieuw laten proberen"; };
  rollback = { en = "go back to the previous version"; nl = "teruggaan naar de vorige versie"; };
  software = { en = "change the installed apps"; nl = "de geïnstalleerde apps wijzigen"; };
  stage = { en = "prepare a system change"; nl = "een systeemwijziging voorbereiden"; };
}
