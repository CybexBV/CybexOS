# The login screen (desktop/sddm) in SDDM's own Qt 6 greeter, with the Qt
# modules a machine gives it (nix/modules/desktop.nix): the theme, and its
# preview of the states test mode can't reach (login-screen-preview.qml:
# a refused password, Caps Lock, three accounts with their list open, the
# power buttons, Dutch), load without a QML error or warning. Off screen, in
# the greeter's test mode, which has no daemon to log in with: the
# splash-handoff VM test logs in through the login screen.
#   nix build .#checks.x86_64-linux.login-screen
{ pkgs, theme }:
let
  greeter = pkgs.kdePackages.sddm.override { extraPackages = [ theme ]; };
  fonts = pkgs.makeFontsConf {
    fontDirectories = [ (pkgs.callPackage ../packages/space-grotesk.nix { }) pkgs.jetbrains-mono ];
  };
in
pkgs.runCommand "cybexos-login-screen" {
  nativeBuildInputs = [ greeter pkgs.util-linux ];
  FONTCONFIG_FILE = fonts;
} ''
  export HOME=$TMPDIR/home XDG_RUNTIME_DIR=$TMPDIR/run QT_QPA_PLATFORM=offscreen
  mkdir -p "$HOME"
  mkdir -m 700 "$XDG_RUNTIME_DIR"

  # The greeter logs to the journal unless its standard error is a
  # terminal, so `script` gives it one. It runs until it is stopped.
  load() {
    local name=$1 dir=$2 status=0
    SHELL=${pkgs.runtimeShell} script -qefc "timeout 10 sddm-greeter-qt6 --test-mode --theme $dir" "$name.log" > /dev/null || status=$?
    cat "$name.log"
    if [ "$status" != 124 ]; then
      echo "$name: the greeter stopped by itself (status $status)"
      exit 1
    fi
    grep -q 'Adding view for' "$name.log" || { echo "$name: the greeter drew nothing"; exit 1; }
    # QML's errors and warnings name the file: file://<theme>/Main.qml:12: ...
    if grep -F "file://$dir/" "$name.log" | grep -v '^Loading file://' || grep -q 'Fallback to embedded theme' "$name.log"; then
      echo "$name: the theme has QML errors or warnings"
      exit 1
    fi
  }

  load theme ${theme}/${theme.themeDirectory}

  cp -r ${theme}/${theme.themeDirectory} preview
  chmod -R u+w preview
  cp ${./login-screen-preview.qml} preview/Preview.qml
  sed -i 's/^MainScript=.*/MainScript=Preview.qml/' preview/metadata.desktop
  load preview "$PWD/preview"

  touch $out
''
