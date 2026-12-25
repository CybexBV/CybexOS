# Claude Code and Codex from an account's own copy (nix/modules/agent-tools.nix,
# lifecycle/cybexos/tools.py) in a real system. The copies are the makers' own
# downloads, unpatched as `cybex update tools` unpacks them, so they must start
# through nix-ld: also from a systemd user service, which has no session's
# environment, and Codex's voice helper too. Root gets the system's copy. The
# timer's service, the choice and a rollback work without a password and
# without a network. A real download is tests/nixos/test_tools.py's part, with
# the makers' hosts played by the test.
#   scripts/vm-test agent-tools
{ pkgs, module }:
let
  shipped = pkgs.callPackage ../packages/agent-tools {};
  # What the updater leaves behind, under a version no release has yet.
  downloads = pkgs.runCommand "cybexos-agent-tools-downloads" { nativeBuildInputs = [ pkgs.zstd ]; } ''
    mkdir -p $out/codex/versions/999.0.0 $out/claude-code/versions/999.0.0
    tar -xzf ${shipped.codex.shipped.src} -C $out/codex/versions/999.0.0
    zstd -dq ${shipped.claude-code.shipped.src} -o $out/claude-code/versions/999.0.0/claude
    chmod 755 $out/claude-code/versions/999.0.0/claude
    for tool in codex claude-code; do
      echo 999.0.0 > $out/$tool/current
      echo '{"schema":1,"versions":["999.0.0"],"refused":[],"work":"","failed":null}' > $out/$tool/record.json
    done
  '';
in
pkgs.testers.runNixOSTest {
  name = "cybexos-agent-tools";
  # A hang fails here, not after the driver's hour (and its retry).
  globalTimeout = 600;
  nodes.machine = { config, ... }: {
    imports = [ module ];
    cybexos = {
      enable = true; primaryUser = "tester";
      features = { proprietary = false; steam = false; docker = false; };
    };
    # Claude Code alone, without the other proprietary applications.
    environment.systemPackages = [ config.cybexos.apps.agentTools.claude-code ];
    users.users.tester = { initialPassword = "qualification-only"; linger = true; };
    networking.hostName = "machine";
    # The makers' hosts are out of reach, also where the test VM has a network.
    networking.hosts."127.0.0.1" = [ "downloads.claude.ai" "github.com" ];
    system.stateVersion = "26.05";
    virtualisation = { memorySize = 4096; cores = 4; diskSize = 8192; qemu.options = [ "-no-user-config" ]; };
  };
  testScript = ''
    import json, shlex

    CODEX, CLAUDE = "${shipped.codex.version}", "${shipped.claude-code.version}"
    machine.start()
    machine.wait_for_unit("multi-user.target")
    # The person's own app choices, which Software's list reads.
    machine.succeed("install -d /etc/nixos/local && echo '{\"schema\": 1, \"packages\": []}' > /etc/nixos/local/software.json")
    uid = machine.succeed("id -u tester").strip()
    machine.wait_for_unit(f"user@{uid}.service")

    def service(command):
        """The command in a user service of its own, as the assistant and the timer run."""
        return machine.succeed(f"systemd-run --machine=tester@ --user --wait --pipe --quiet --collect -- /run/current-system/sw/bin/bash -c {shlex.quote(command)} 2>&1")

    def cybex(command):
        return json.loads(service(f"/run/current-system/sw/bin/cybex {command} --json"))

    def versions():
        return {row["name"]: row["version"] for row in cybex("apps list --all --source nix")["nix"]["packages"]
                if row["name"] in ("codex", "claude-code")}

    path = "PATH=/run/current-system/sw/bin; "
    assert json.loads(machine.succeed("cat /etc/cybexos/tools.json"))["tools"] == {"codex": CODEX, "claude-code": CLAUDE}
    assert service(path + "codex --version").strip() == f"codex-cli {CODEX}"
    assert versions() == {"codex": CODEX, "claude-code": CLAUDE}

    # The timer waits in the person's manager only, not in the login screen's.
    service(path + "systemctl --user is-active cybexos-tools-update.timer")
    machine.wait_until_succeeds("systemctl is-active user@$(id -u sddm).service", timeout=120)
    machine.fail("systemctl --machine=sddm@ --user is-active cybexos-tools-update.timer")

    # The account's copies: the makers' own files, nothing patched.
    machine.succeed("runuser -u tester -- mkdir -p /home/tester/.local/share/cybexos",
                    "cp -r --no-preserve=ownership,mode ${downloads} /home/tester/.local/share/cybexos/tools",
                    "cd /home/tester/.local/share/cybexos/tools && chmod 755 claude-code/versions/999.0.0/claude"
                    " && find codex -path '*/bin/*' -type f -exec chmod 755 {} +"
                    " && chmod 755 codex/versions/999.0.0/codex-path/rg codex/versions/999.0.0/codex-resources/bwrap",
                    "chown -R tester: /home/tester/.local/share/cybexos/tools")
    mine = "/home/tester/.local/share/cybexos/tools"
    for tool, version, program in (("claude-code", f"{CLAUDE} (Claude Code)", "claude"), ("codex", f"codex-cli {CODEX}", "bin/codex")):
        command = program.rsplit("/")[-1]
        assert service(path + f"env -u NIX_LD -u NIX_LD_LIBRARY_PATH {command} --version").strip() == version, tool
        # Which program that was: the launcher's own trace.
        launcher = machine.succeed(f"readlink -f /run/current-system/sw/bin/{command}").strip()
        launcher = f"{launcher.split('/bin/')[0].split('/libexec/')[0]}/libexec/{command}"
        started = f"{mine}/{tool}/versions/999.0.0/{program} --version"
        assert started in service(f"/run/current-system/sw/bin/bash -x {launcher} --version"), tool
        # T3 Code starts its tools in a sandbox that doesn't know root.
        sandbox = service(f"${pkgs.bubblewrap}/bin/bwrap --dev-bind / / /run/current-system/sw/bin/bash -x {launcher} --version")
        assert started in sandbox, sandbox
        # One file others can change, and the release's copy runs.
        machine.succeed(f"chmod o+w {mine}/{tool}/versions/999.0.0/{program}")
        assert started not in service(f"/run/current-system/sw/bin/bash -x {launcher} --version"), tool
        machine.succeed(f"chmod o-w {mine}/{tool}/versions/999.0.0/{program}")
        # Root never runs an account's copy, not even in that account's home.
        # The tools' own state goes elsewhere, so no file of root's stays behind there.
        trace = machine.succeed(f"mkdir -p /root/state && HOME=/home/tester CODEX_HOME=/root/state CLAUDE_CONFIG_DIR=/root/state bash -x {launcher} --version 2>&1")
        assert mine not in trace and version in trace, trace
        # Neither does another account.
        trace = machine.succeed(f"runuser -u nobody -- env HOME=/home/tester XDG_DATA_HOME= bash -x {launcher} --version 2>&1")
        assert "exec -- /nix/store/" in trace, trace
    # Without a loader nothing of Claude Code's own starts: it was nix-ld.
    machine.fail("runuser -u tester -- env HOME=/home/tester NIX_LD=/nonexistent claude --version")
    # Codex's voice helper is the one glibc program in its package.
    service(f"env -i {mine}/codex/versions/999.0.0/codex-resources/voice/bin/codex-voice-host </dev/null")

    # Software, the update status and the system check name what really runs.
    assert versions() == {"codex": "999.0.0", "claude-code": "999.0.0"}
    rows = {row["name"]: row for row in cybex("update status")["tools"]}
    assert all((row["installed"], row["source"], row["error"]) == ("999.0.0", "account", "") for row in rows.values()), rows
    assert rows["codex"]["shipped"] == CODEX, rows
    desktop = next(check for check in cybex("doctor")["checks"] if check["id"] == "desktop")
    assert {row["installed"] for row in desktop["facts"]["codingTools"]} == {"999.0.0"}, desktop

    # The timer's service: nobody answers here, which it records and leaves at that.
    service(path + "systemctl --user start cybexos-tools-update.service")
    journal = machine.succeed("journalctl -b --no-pager -o cat _SYSTEMD_USER_UNIT=cybexos-tools-update.service")
    assert '"state": "unreachable"' in journal, journal
    assert versions()["codex"] == "999.0.0"
    assert all(row["error"] for row in cybex("update status")["tools"])

    # The choice is the account's own, and off means off.
    assert cybex("update automatic tools off")["automatic"]["tools"] is False
    assert "off" in service(path + "cybex update tools --background --json")
    machine.fail("cybex update tools")

    # Back to the system's copy, which that version never replaces again.
    assert cybex("update tools --rollback codex") == {"name": "codex", "title": "Codex", "before": "999.0.0", "installed": CODEX, "source": "system"}
    answer = service(path + "codex --version")
    assert answer.strip() == f"codex-cli {CODEX}", answer
    assert versions() == {"codex": CODEX, "claude-code": "999.0.0"}
    machine.succeed(f"grep -F 999.0.0 {mine}/codex/record.json", f"test ! -e {mine}/codex/versions/999.0.0")
  '';
}
