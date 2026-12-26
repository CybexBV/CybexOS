# A real app with a working folder, through the packaged helper and a fresh
# login. Reuse the desktop fixture's Hyprland session and geometry helpers.
{ pkgs, module }:
let session = import ./motion-session.nix { inherit pkgs module; };
in pkgs.testers.runNixOSTest (session.over {
  name = "cybexos-desktop-sessions";
  globalTimeout = 600;
  script = ''
    def desktops(*args):
        return json.loads(user("systemd-run --user -q --pipe --wait --collect /run/current-system/sw/bin/cybexos-sessions " + shlex.join(args)))

    def terminal():
        return [w for w in hypr("clients") if w["class"] == "kitty"]

    def saved():
        return json.loads(user("cat /home/tester/.local/state/cybexos/sessions.json"))["sessions"]["My desk"]["windows"]

    assert desktops("list")["sessions"] == []
    user("mkdir /home/tester/Project")
    lua('require("workspaces").focus_id(3); require("workspaces").set_layout(3, "floating")')
    start("kitty --directory /home/tester/Project", "kitty")
    assert wait(lambda: client("kitty")["floating"])
    time.sleep(2)
    lua('wm.place("kitty", 135, 120, 640, 408)')
    time.sleep(1)
    original = box("kitty")
    first = desktops("save", "--", "My desk")
    assert first["sessions"][0]["windows"] == 1 and not first["startup"], first
    entry = saved()[0]
    assert entry["cwd"] == "/home/tester/Project" and entry["workspace"] == 3, entry
    assert entry["layout"] == "floating", entry
    lua('require("workspaces").move_id(wm.window("kitty").address, 1)')
    assert wait(lambda: client("kitty")["workspace"]["id"] == 1)
    reply = desktops("restore", "My desk")
    assert reply["reused"] == 1 and not reply["skipped"], reply
    assert wait(lambda: client("kitty")["workspace"]["id"] == 3 and near(original, box("kitty"), 5)), terminal()
    assert len(terminal()) == 1
    assert desktops("startup", "My desk")["startup"] == "My desk"

    machine.shutdown()
    machine.start()
    machine.wait_for_unit("display-manager.service")
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} systemctl --user is-active quickshell.service", timeout=180)
    machine.wait_until_succeeds(f"runuser -u tester -- env {session} cybexos-runtime ipc welcome status", timeout=180)
    unit = "cybexos-restore-desktop.service"
    try:
        machine.wait_until_succeeds(f"runuser -u tester -- env {session} systemctl --user is-active {unit}", timeout=30)
        assert wait(lambda: client("kitty") and client("kitty")["workspace"]["id"] == 3, 60), terminal()
        assert wait(lambda: near(original, box("kitty"), 5)), terminal()
        assert len(terminal()) == 1 and client("kitty")["floating"]
        desktops("replace", "My desk")
        assert saved()[0]["cwd"] == "/home/tester/Project", saved()
        assert not desktops("remove", "My desk")["startup"]
        assert len(terminal()) == 1
    finally:
        machine.log(machine.succeed(f"journalctl -b _SYSTEMD_USER_UNIT={unit} --no-pager"))
  '';
})
