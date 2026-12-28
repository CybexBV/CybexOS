# Settings -> Security -> Sudo without password (docs/sudo.md) on a booted
# Cybex OS system: the Settings bridge asks Polkit, pkexec runs the declared
# helper as root, and the real sudo stops and starts asking for the password,
# across a restart. A test-only Polkit rule answers the administrator prompt
# for the primary user; ISO qualification types the password into the
# desktop's own agent instead (scripts/qualify-installations).
#
# Then changing the password, on the same terms: the command the shell's dialog
# runs (Common/PasswordHelpers.js), with both passwords on its stdin, reaches
# the worker the Polkit action names, and the real login password changes.
{ pkgs, module }:
pkgs.testers.runNixOSTest {
  name = "cybexos-passwordless-sudo";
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
    networking.hostName = "machine";
    system.stateVersion = "26.05";
    virtualisation = { memorySize = 4096; cores = 4; qemu.options = [ "-no-user-config" ]; };
    security.polkit.extraConfig = ''
      polkit.addRule(function (action, subject) {
        if ((action.id == "org.cybexos.passwordless-sudo" || action.id == "org.cybexos.password") && subject.user == "tester")
          return polkit.Result.YES;
      });
    '';
  };
  testScript = ''
    import json, shlex

    def settings(user, request):
        # The shell's own bridge, with the clean environment a desktop gives it.
        script = machine.succeed("cybexos-runtime path quickshell").strip() + "/scripts/system-settings.py"
        command = f"echo {shlex.quote(json.dumps(request))} | runuser -u {user} -- env -i PATH=/run/wrappers/bin:/run/current-system/sw/bin python3 -B {script} passwordless-sudo"
        return json.loads(machine.succeed(command))

    def passwordless():
        return machine.execute("runuser -u tester -- sudo -n true")[0] == 0

    machine.start()
    machine.wait_for_unit("multi-user.target")
    # Off on a fresh system: sudo asks, and the declared rule directory is empty.
    snapshot = settings("tester", {"action": "snapshot"})
    assert snapshot == {"success": True, "available": True, "passwordRequired": True,
                        "enabled": False, "user": "tester"}, snapshot
    assert not passwordless()
    machine.succeed("test \"$(stat -c '%a %U' /var/lib/cybexos/passwordless-sudo)\" = '755 root'")
    machine.succeed("tail -n 2 /etc/sudoers | grep -qx '@includedir /var/lib/cybexos/passwordless-sudo'")
    # pkexec runs exactly the helper the Polkit action names.
    helper = machine.succeed("realpath /run/current-system/sw/bin/cybexos-passwordless-sudo").strip()
    machine.succeed(f"pkaction --action-id org.cybexos.passwordless-sudo --verbose | grep -F 'org.freedesktop.policykit.exec.path -> {helper}'")
    # Without an approved prompt nothing changes.
    denied = settings("other", {"action": "set-enabled", "enabled": True})
    assert not denied["success"] and "cancelled or denied" in denied["error"], denied
    assert not passwordless()

    enabled = settings("tester", {"action": "set-enabled", "enabled": True})
    assert enabled["success"] and enabled["enabled"], enabled
    assert passwordless()
    assert machine.succeed("runuser -u tester -- sudo -n id -u").strip() == "0"
    # The wheel rule's SETENV still holds, and nobody else gained anything.
    assert machine.succeed("runuser -u tester -- sudo -n CYBEX_SUDO=kept printenv CYBEX_SUDO").strip() == "kept"
    machine.fail("runuser -u other -- sudo -n true")
    machine.succeed("visudo -c")
    machine.succeed("test \"$(stat -c '%a %U' /var/lib/cybexos/passwordless-sudo/rule)\" = '440 root'")
    assert machine.succeed("ls -A /var/lib/cybexos/passwordless-sudo").split() == ["operation.lock", "rule"]

    # The choice is state, not a generation: it survives a restart.
    machine.shutdown()
    machine.start()
    machine.wait_for_unit("multi-user.target")
    assert settings("tester", {"action": "snapshot"})["enabled"]
    assert passwordless()

    disabled = settings("tester", {"action": "set-enabled", "enabled": False})
    assert disabled["success"] and not disabled["enabled"], disabled
    assert not passwordless()
    machine.succeed("test ! -e /var/lib/cybexos/passwordless-sudo/rule")

    # ---- changing the password ----
    helpers = machine.succeed("cybexos-runtime path quickshell").strip() + "/Common/PasswordHelpers.js"

    def node(call):
        code = f"const P = require({json.dumps(helpers)}); process.stdout.write(JSON.stringify({call}))"
        return json.loads(machine.succeed("${pkgs.nodejs}/bin/node -e " + shlex.quote(code)))

    def change(user, current, new):
        """What the dialog runs and says, as that user."""
        machine.succeed("cat > /tmp/request <<'EOF'\n" + node(f"P.request({json.dumps(current)}, {json.dumps(new)})") + "\nEOF")
        status, said = machine.execute(f"runuser -u {user} -- {shlex.join(node('P.command("nixos")'))} < /tmp/request 2>/dev/null")
        return node(f"P.outcome({json.dumps(said)}, {status})")

    def signs_in(password):
        return machine.execute(f"printf '%s\n' {shlex.quote(password)} | runuser -u tester -- sudo -k -S true")[0] == 0

    worker = machine.succeed("realpath /run/current-system/sw/bin/cybexos-password-worker").strip()
    machine.succeed(f"pkaction --action-id org.cybexos.password --verbose | grep -F 'org.freedesktop.policykit.exec.path -> {worker}'")
    machine.succeed("""echo '{"username": "tester", "sharedPassword": true, "encrypted": false}' > /var/lib/cybexos/installation.json""")
    old, new = "qualification-only", "harbour lights é 😀"
    refused = change("other", old, new)
    assert not refused["done"] and refused["text"] == "It wasn't allowed, so nothing was changed.", refused
    wrong = change("tester", "not this one", new)
    assert wrong["text"] == "The first one isn't the password you have now. Nothing was changed.", wrong
    assert signs_in(old) and not signs_in(new)
    changed = change("tester", old, new)
    # No keyring runs in this session, which the worker says after the change.
    assert changed["done"] or changed["text"].startswith("You have the new password now."), changed
    assert signs_in(new) and not signs_in(old)
    machine.fail("journalctl | grep -F 'harbour lights'")
  '';
}
