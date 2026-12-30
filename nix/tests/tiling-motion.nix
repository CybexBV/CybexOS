# How tiles move (the Tiled and Scrolling layouts), in a real Hyprland session:
# the frame that goes with the focus, the spot where a carried tile will land
# and the handle in a gap (tiling-marks.py); tiles that push each other, trade
# places or come along to another workspace (tiling-moves.py); the tabs of a
# window group (tiling-tabs.py); minimized windows that go into the bar
# (tiling-bar.py); and fingers on the row of Scrolling (tiling-fingers.py).
# What they show must be where Hyprland puts the windows, everything must end
# where it would have without them, leave nothing on the screen, and survive
# windows that close and a plugin that is unloaded halfway. The desktop it runs
# in is motion-session.nix, whose functions the parts use; each part starts on
# an empty workspace 1, Tiled, and leaves it so.
#
# Two checks run them, `half` 1 and 2, side by side. The parts judge movements
# that the processor draws, so on a busy host one of them now and then misses.
# In one test that ran all five again, and most full checks between
# 2026-12-22 and 2026-12-25 met it; now only its own half runs again.
#
# While you work on one part, that part alone takes half the time:
#   nix build .#checks.x86_64-linux.tiling-motion.only.tabs.driver
{ pkgs, module, half }:
let
  session = import ./motion-session.nix { inherit pkgs module; };
  fingers = pkgs.writeShellScript "cybexos-motion-fingers" ''
    exec ${pkgs.python3.withPackages (packages: [ packages.evdev ])}/bin/python3 -B ${./fingers.py} "$@"
  '';
  fullBar = pkgs.writeShellScript "cybexos-motion-full-bar" ''
    file=$HOME/.config/cybexos/shell.json
    ${pkgs.jq}/bin/jq '.v = 37 | .barStyle = "hug"' "$file" > "$file.new" && mv "$file.new" "$file"
  '';
  parts = {
    marks = ./tiling-marks.py;
    moves = ./tiling-moves.py;
    tabs = ./tiling-tabs.py;
    bar = ./tiling-bar.py;
    fingers = ./tiling-fingers.py;
  };
  halves = [ [ "marks" "tabs" ] [ "bar" "fingers" "moves" ] ];
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 900;
  test = parts: pkgs.testers.runNixOSTest (session.over {
    name = "cybexos-tiling-motion${pkgs.lib.optionalString (half > 1) "-${toString half}"}";
    inherit globalTimeout;
    script = ''
      # The guide's own notifications leave first.
      time.sleep(8)
      move(1240, 780, 0.5)
      FINGERS = "${fingers}"
      FULL_BAR = "${fullBar}"

      def fresh(layout="dwindle"):
          """Workspace 1, empty, in that layout, and the pointer in its corner:
          a new tile goes to the side the pointer is on. Without blur: drawn by
          the processor it holds Hyprland up for half a second at a time."""
          for window in hypr("clients"):
              lua(f'hl.dispatch(hl.dsp.window.close({{ window = "address:{window["address"]}" }}))')
          assert wait(lambda: not hypr("clients"), 15), hypr("clients")
          lua(f'require("workspaces").focus_id(1); require("workspaces").set_layout(1, "{layout}")')
          lua("hl.config({ decoration = { blur = { enabled = false } } })")
          away(0.8)

      fresh()
    '' + pkgs.lib.concatMapStrings builtins.readFile (pkgs.lib.attrValues parts);
  });
in
# Every part is in a half: one that is added and forgotten here must not go unrun.
assert pkgs.lib.sort (a: b: a < b) (pkgs.lib.concatLists halves) == pkgs.lib.attrNames parts;
test (pkgs.lib.getAttrs (pkgs.lib.elemAt halves (half - 1)) parts) // { only = pkgs.lib.mapAttrs (name: part: test { ${name} = part; }) parts; }
