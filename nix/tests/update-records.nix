# Reading update history and build logs without a password (docs/updates.md):
# in the administrator's own active session, `cybex update history` and
# `cybex update log` run their root helper through pkexec without a prompt,
# so the assistant's research doesn't ask again for every command. The update steps
# that install nothing (prepare, keep a trial boot, discard) run the routine
# helper the same way, so Software Update asks once per update, to install it.
# Installing and other changes still ask, each with the Polkit action of its
# own job, and an account outside wheel is refused.
{ pkgs, module }:
pkgs.testers.runNixOSTest {
  name = "cybexos-update-records";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 600;
  nodes.machine = { ... }: {
    imports = [ module ];
    cybexos = {
      enable = true; primaryUser = "tester";
      features = { proprietary = false; steam = false; docker = false; };
    };
    users.users.tester.initialPassword = "qualification-only";
    users.users.other = { isNormalUser = true; initialPassword = "qualification-only"; };
    # A local, active login session, as at the computer: SDDM holds the
    # first console, so the test logs in on the second one.
    services.getty.autologinUser = "tester";
    networking.hostName = "machine";
    system.stateVersion = "26.05";
    virtualisation = { memorySize = 4096; cores = 4; qemu.options = [ "-no-user-config" ]; };
  };
  testScript = ''
    import json

    tx = "0123456789abcdef0123456789abcdef"
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.succeed(
        f"install -d -m 0700 /var/lib/cybexos/transactions/{tx}",
        f"echo '{json.dumps({'id': tx, 'scope': 'local'})}' > /var/lib/cybexos/transactions/{tx}/deployment.json",
        f"echo 'private module diagnostics' > /var/lib/cybexos/transactions/{tx}/build.log",
    )
    # pkexec runs exactly the helper the Polkit action names.
    helper = machine.succeed("realpath /run/current-system/sw/bin/cybexos-update-records").strip()
    machine.succeed(f"pkaction --action-id org.cybexos.update-records --verbose | grep -F 'org.freedesktop.policykit.exec.path -> {helper}'")
    routine = machine.succeed("realpath /run/current-system/sw/bin/cybexos-update-routine").strip()
    machine.succeed(f"pkaction --action-id org.cybexos.update-routine --verbose | grep -F 'org.freedesktop.policykit.exec.path -> {routine}'")

    # Every job of cybexos-request has an action that names it, so the
    # password box says what happens, in the session's language.
    request = machine.succeed("realpath /run/current-system/sw/bin/cybexos-request").strip()
    for job in ${builtins.toJSON (builtins.attrNames (import ../modules/request-jobs.nix))}:
        action = machine.succeed(f"pkaction --action-id org.cybexos.request.{job} --verbose")
        assert f"org.freedesktop.policykit.exec.path -> {request}" in action, action
        assert f"org.freedesktop.policykit.exec.argv1 -> {job}" in action, action
        assert action.count("auth_admin") == 3 and "auth_admin_keep" not in action, action

    # Commands typed in the session itself, whatever the login shell is. No
    # Polkit agent runs there: a request that needs a password fails.
    machine.succeed("systemctl start getty@tty2.service")
    # SDDM holds the first console, and its greeter switches there as it
    # starts, which can be just after a switch away (the 1.0.46 check saw it
    # 0.1 s later). Wait for the greeter, then switch until the session on
    # the second console is the active one.
    machine.wait_until_succeeds("loginctl list-sessions --no-legend | grep -q ' sddm '", timeout=120)
    machine.wait_until_succeeds("chvt 2 && loginctl show-user tester -p State --value | grep -qx active", timeout=120)
    probe = "\n".join([
        "out=/tmp/probe",
        "cybex update history --json > $out/history.json 2> $out/history.err",
        f"cybex update log {tx} > $out/log.txt 2> $out/log.err",
        f"cybex update log {tx[:8]} > $out/short.txt 2> $out/short.err",
        "pkcheck --action-id org.cybexos.update-records --process $$; echo $? > $out/read.rc",
        "pkcheck --action-id org.cybexos.passwordless-sudo --process $$; echo $? > $out/change.rc",
        "pkcheck --action-id org.cybexos.update-routine --process $$; echo $? > $out/routine.rc",
        # Without a terminal pkexec has no text prompt to fall back on.
        # Installing asks for the password: with no agent it is refused.
        f"setsid -w cybex update apply {tx} {'f' * 64} --json > $out/apply.json 2> $out/apply.err < /dev/null; echo $? > $out/apply.rc",
        # The same request with a terminal: pkexec's own text prompt says which
        # action was chosen. An empty password is refused.
        f"(sleep 5; echo; sleep 5) | script -qec \"cybex update apply {tx} {'f' * 64} --json\" $out/asked.txt > /dev/null 2>&1",
        # Keeping a trial boot asks none. The worker then finds no trial boot.
        "setsid -w cybex update confirm --json > $out/confirm.json 2> $out/confirm.err < /dev/null",
        "touch $out/done",
    ])
    machine.succeed(f"echo '{probe}' > /tmp/probe.sh", "install -d -o tester /tmp/probe")
    machine.send_chars("sh /tmp/probe.sh\n")
    machine.wait_for_file("/tmp/probe/done")

    records = json.loads(machine.succeed("cat /tmp/probe/history.json"))
    assert [record["id"] for record in records] == [tx], (records, machine.succeed("cat /tmp/probe/history.err"))
    assert "private module diagnostics" in machine.succeed("cat /tmp/probe/log.txt"), machine.succeed("cat /tmp/probe/log.err")
    # A short ID reads the history first, then the log: still no prompt.
    assert "private module diagnostics" in machine.succeed("cat /tmp/probe/short.txt"), machine.succeed("cat /tmp/probe/short.err")
    assert machine.succeed("cat /tmp/probe/read.rc").strip() == "0"
    # Changing the system still needs the administrator password.
    assert machine.succeed("cat /tmp/probe/change.rc").strip() != "0"

    assert machine.succeed("cat /tmp/probe/routine.rc").strip() == "0"
    assert machine.succeed("cat /tmp/probe/apply.rc").strip() != "0", machine.succeed("cat /tmp/probe/apply.json")
    asked = machine.succeed("cat /tmp/probe/asked.txt")
    assert "org.cybexos.request.apply" in asked and "install the prepared update or system change" in asked, asked
    confirmed = json.loads(machine.succeed("cat /tmp/probe/confirm.json") or "{}")
    assert confirmed.get("accepted") is True, machine.succeed("cat /tmp/probe/confirm.err")
    # The refused install queued nothing: the latest request is the confirmation.
    latest = json.loads(machine.succeed("cat /var/lib/cybexos/update-request.json"))
    assert latest["id"] == confirmed["requestId"], latest
    request = json.loads(machine.succeed(f"cat /var/lib/cybexos/request-status/{latest['id']}.json"))
    assert request["action"] == "confirm", request

    # Someone outside wheel reads nothing and prepares nothing.
    machine.fail("runuser -u other -- cybex update history --json")
    machine.fail("runuser -u other -- cybex update log " + tx)
    machine.fail("runuser -u other -- cybex update stage both --json")
  '';
}
