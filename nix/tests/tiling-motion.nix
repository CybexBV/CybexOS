# How tiles move (the Tiled and Scrolling layouts), in a real Hyprland session:
# the frame that goes with the focus, the spot where a carried tile will land
# and the handle in a gap (tiling-marks.py); tiles that push each other, trade
# places or come along to another workspace (tiling-moves.py); and the tabs of
# a window group (tiling-tabs.py). What they show must be where Hyprland puts
# the windows, everything must end where it would have without them, leave
# nothing on the screen, and survive windows that close and a plugin that is
# unloaded halfway. The desktop it runs in is motion-session.nix, whose
# functions the parts use; each part starts on an empty workspace 1, Tiled, and
# leaves it so.
{ pkgs, module }:
let session = import ./motion-session.nix { inherit pkgs module; };
in pkgs.testers.runNixOSTest (session.over {
  name = "cybexos-tiling-motion";
  # A hang fails here, not after the driver's hour (and its retry): about
  # three times this test's run in the full check, at least 10 minutes.
  globalTimeout = 1200;
  script = ''
    # The guide's own notifications leave first.
    time.sleep(8)
    move(1240, 780, 0.5)

    def fresh(layout="dwindle"):
        """Workspace 1, empty, in that layout, without blur: drawn by the
        processor it holds Hyprland up for half a second at a time."""
        for window in hypr("clients"):
            lua(f'hl.dispatch(hl.dsp.window.close({{ window = "address:{window["address"]}" }}))')
        assert wait(lambda: not hypr("clients"), 15), hypr("clients")
        lua(f'require("workspaces").focus_id(1); require("workspaces").set_layout(1, "{layout}")')
        lua("hl.config({ decoration = { blur = { enabled = false } } })")
        time.sleep(0.8)

    fresh()
  '' + builtins.readFile ./tiling-marks.py + builtins.readFile ./tiling-moves.py + builtins.readFile ./tiling-tabs.py;
})
