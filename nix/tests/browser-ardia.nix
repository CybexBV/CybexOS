# Ardia as Software installs it, chosen as the default browser, with the real
# 1Password: the parts Cybex OS adds because Ardia's own installer or its
# notes for Linux ask for them (ardia.dev/docs/linux, scripts/linux/linux-port.md
# in its repository).
#
# 1Password does not know Ardia, so its name is in
# /etc/1password/custom_allowed_browsers, and an extension with 1Password's id
# must reach the running app from Ardia. A program of the same name that a
# person could have put in their own home must still be refused, and so must
# one that is not on the list, which is what puts Ardia on it. Polkit must
# know the question Ardia asks before it shows saved passwords, and not the
# action of its own updater. Ardia must start with the GNOME keyring for its
# passwords. The guide's Claude sign-in must open in Ardia, and not in Chrome,
# which is installed too.
#
# The probe extension, the scripted Claude Code and what this VM cannot show
# (no 1Password account, no keyring, and no network in the full check) are as in
# browser-1password.nix.
{ pkgs, module }:
let
  key = "MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAnHpaUll4uWujpAdbIXOQY2WE6hk8PllsYsnoUaj5qHXwv4IB6A9pONqGaTL2KL20u6E6XVhncY6Ae6SQSBQqiIkgjPsiG0NDNsDlju/kzBnfimKFC/bpzOrqFqbhswQHifnet5uHlpG97whTzLO3ka0M5aqB9V9mD/0qVXvNgAVVnSTULH254YqpeCcAhmsKiFZSL6OrOZmCp8kZ/OeOUK9iYWYylL7VcOXVrZf10EPrlaCNXzVk7K35dPuQ7svhA0Pgju3kngB4RLa5Iojhw3IT+B5+m8pisjOSd1oKMrRmhGs7rDhF5IEtAiVxqVp7uOOMPQj3vrbMDAzf7vqLtQIDAQAB";
  probe = pkgs.linkFarm "cybexos-1password-probe" {
    "manifest.json" = pkgs.writeText "manifest.json" (builtins.toJSON {
      manifest_version = 3;
      name = "Cybex OS 1Password probe";
      version = "1";
      inherit key;
      permissions = [ "nativeMessaging" ];
      background.service_worker = "probe.js";
    });
    "probe.js" = pkgs.writeText "probe.js" ''
      const port = chrome.runtime.connectNative("com.1password.1password");
      let open = true;
      port.onDisconnect.addListener(() => {
        open = false;
        console.log("CXO-PROBE closed: " + (chrome.runtime.lastError && chrome.runtime.lastError.message));
      });
      setTimeout(() => { if (open) console.log("CXO-PROBE open"); }, 8000);
    '';
  };
  launch = pkgs.writeShellScript "cybexos-ardia-probe" ''
    exec ardia --disable-features=DisableLoadExtensionCommandLineSwitch \
      --load-extension=${probe} --enable-logging=stderr about:blank > /home/tester/ardia.log 2>&1
  '';
  # Starts 1Password's helper as a browser would, from a program named ardia
  # that belongs to the person: Python, copied into their home.
  impostor = pkgs.writeText "cybexos-impostor.py" ''
    import subprocess
    import time
    helper = subprocess.Popen(["/run/wrappers/bin/1Password-BrowserSupport",
                               "chrome-extension://aeblfdkhhhdcdjpifhhbdiojplfjncoa/"],
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    time.sleep(8)
    print("CXO-IMPOSTOR " + ("running" if helper.poll() is None else "refused"), flush=True)
    helper.kill()
  '';
  # The same program where only root can write, under a name that is not on the list.
  unlisted = pkgs.runCommand "cybexos-unlisted-browser" { } ''
    install -D -m 755 ${pkgs.python3.interpreter} $out/bin/unlisted
  '';
  claude = pkgs.writeShellScript "cybexos-claude-sign-in" ''
    state=/home/tester/claude-sign-in
    case "$*" in
      "auth status") test -e "$state/signed-in" ;;
      "auth login")
        mkdir -p "$state"
        setsid -f xdg-open "https://claude.ai/oauth/authorize?code=true" >/dev/null 2>&1
        until test -e "$state/approved"; do sleep 0.2; done
        touch "$state/signed-in" ;;
      *) exit 2 ;;
    esac
  '';
in pkgs.testers.runNixOSTest {
  name = "cybexos-browser-ardia";
  # About three times its run; a hang fails here, not after the driver's hour.
  globalTimeout = 900;
  nodes.machine = {
    imports = [ module ];
    cybexos = { enable = true; primaryUser = "tester"; features = { proprietary = true; steam = false; docker = false; }; };
    cybexos.applications.spotify = false;
    cybexos.software.packages = [ "ardia" ];
    systemd.user.services.cybexos-assistant.environment.CYBEXOS_ASSISTANT_CLAUDE = "${claude}";
    networking.hostName = "machine";
    users.users.tester.initialPassword = "qualification-only";
    services.displayManager.autoLogin = { enable = true; user = "tester"; };
    virtualisation = {
      memorySize = 8192;
      cores = 8;
      graphics = true;
      diskSize = 4096;
      qemu.options = [ "-no-user-config" "-device virtio-vga,xres=1280,yres=800" ];
    };
    system.stateVersion = "26.05";
  };
  testScript = ''
    import json

    LOGS = "/home/tester/.config/1Password/logs"

    machine.start()
    machine.wait_for_unit("display-manager.service")
    uid = machine.succeed("id -u tester").strip()
    session = (f"XDG_RUNTIME_DIR=/run/user/{uid} HOME=/home/tester DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/{uid}/bus"
               " XDG_CURRENT_DESKTOP=Hyprland CYBEXOS_IPC_TIMEOUT=60"
               " XDG_CONFIG_DIRS=/etc/xdg XDG_DATA_DIRS=/run/current-system/sw/share")

    def user(command):
        return machine.succeed(f"runuser -u tester -- env {session} {command}")

    def welcome():
        return json.loads(user("cybexos-runtime ipc welcome status"))

    def classes():
        return {c["class"].lower() for c in json.loads(user("hyprctl -i 0 -j clients"))}

    def run(script):
        user(f"hyprctl -i 0 dispatch 'hl.dsp.exec_cmd(\"{script}\")'")

    def support():
        return machine.succeed(f"cat {LOGS}/BrowserSupport/* 2>/dev/null || true")

    machine.wait_until_succeeds(f"runuser -u tester -- env {session} systemctl --user is-active quickshell.service", timeout=600)
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} cybexos-runtime ipc welcome status", timeout=300)

    # 1Password's list: a real file, root's alone to write.
    assert machine.succeed("cat /etc/1password/custom_allowed_browsers").split() == ["ardia"]
    assert machine.succeed("stat -c '%F %U %a' /etc/1password/custom_allowed_browsers").strip() == "regular file root 644"
    assert machine.succeed("stat -c '%F %U %a' /etc/1password").strip() == "directory root 755"

    # Polkit knows Ardia's question, and nothing of its updater.
    asked = machine.succeed("pkaction --action-id dev.ardia.linux.reauthenticate --verbose")
    assert "implicit active:   auth_self" in asked and "implicit any:      no" in asked, asked
    machine.fail("pkaction --action-id dev.ardia.linux.update")

    # Chosen in the guide or Software, Ardia opens the links.
    status = json.loads(user("cybexos-apps set browser ardia.desktop"))
    assert status["roles"]["browser"]["effective"] == "ardia.desktop", status["roles"]["browser"]
    assert user("xdg-mime query default x-scheme-handler/https").strip() == "ardia.desktop"

    assert user("cybexos-runtime ipc welcome open connect").strip() == "ok"
    retry(lambda _: welcome()["connect"]["google"] == "unavailable", timeout_seconds=60)
    assert welcome()["browserWait"] == "", welcome()
    assert user("cybexos-runtime ipc welcome connect password").strip() == "ok"
    machine.wait_until_succeeds(f"grep -q 'Starting IPC listener on 1Password-BrowserSupport' {LOGS}/1Password_rCURRENT.log", timeout=180)

    # A program named ardia in someone's home is not Ardia to 1Password.
    user("install -m 755 ${pkgs.python3.interpreter} /home/tester/ardia")
    output = user("PYTHONHOME=${pkgs.python3} timeout 60 /home/tester/ardia ${impostor}")
    before = support()
    machine.log("impostor: " + output + before[-1500:])
    assert "CXO-IMPOSTOR refused" in output and "BinaryPermissions" in before, (output, before)
    # Nor is a browser that is not on the list.
    output = user("PYTHONHOME=${pkgs.python3} timeout 60 ${unlisted}/bin/unlisted ${impostor}")
    before = support()
    machine.log("unlisted: " + output + before[-1500:])
    assert "CXO-IMPOSTOR refused" in output, output
    assert "verified successfully" not in before and "Connected to the desktop app" not in before, before

    # Ardia finds 1Password's host, 1Password accepts Ardia, and the app answers.
    run("${launch}")
    try:
        machine.wait_until_succeeds("grep -aq CXO-PROBE /home/tester/ardia.log", timeout=180)
    except Exception:
        machine.screenshot("ardia-failed")
        machine.log(machine.execute("tail -n 80 /home/tester/ardia.log; ps -eo pid,args | grep -i [a]rdia | cut -c1-300")[1])
        machine.log(support()[-3000:])
        raise
    machine.screenshot("ardia")
    found = machine.succeed("grep -a CXO-PROBE /home/tester/ardia.log")
    after = support()
    machine.log(after[-2500:])
    assert "CXO-PROBE open" in found, found
    assert "verified successfully" in after and "Connected to the desktop app" in after, after
    browser = machine.succeed("ps -eo args= | grep '[/]lib/ardia/ardia '").splitlines()[0]
    assert "--password-store=gnome-libsecret" in browser and "--ozone-platform=wayland" in browser, browser
    machine.succeed("pkill -u tester -x ardia")
    machine.wait_until_fails("pgrep -u tester -x ardia", timeout=60)

    # The guide's sign-in opens Ardia, not Chrome.
    assert user("cybexos-runtime ipc welcome open connect").strip() == "ok"
    assert user("cybexos-runtime ipc welcome connect claude").strip() == "ok"
    retry(lambda _: any(name.startswith("ardia") for name in classes()), timeout_seconds=120)
    machine.sleep(10)
    machine.log("windows: " + json.dumps(user("hyprctl -i 0 -j clients")))
    machine.screenshot("sign-in")
    machine.fail("pgrep -u tester -x chrome")
    machine.succeed("ps -eo args= | grep '[/]lib/ardia/ardia .*claude.ai/oauth'")
    user("touch /home/tester/claude-sign-in/approved")
    retry(lambda _: welcome()["connect"]["assistant"] == "ready" and not welcome()["aside"], timeout_seconds=90)
    machine.screenshot("signed-in")
  '';
}
