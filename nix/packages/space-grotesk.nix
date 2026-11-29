# Space Grotesk for the desktop, from the installer's vendored copy
# (installer/kiosk/assets/fonts; provenance and checksums in its README), so
# the welcome guide sets type in the same face as the installer. Each file is
# named on its own, so a change to the folder's other fonts doesn't rebuild it.
{ lib, runCommand }:
let font = name: ../../installer/kiosk/assets/fonts + "/${name}";
in runCommand "cybexos-space-grotesk" { } ''
  install -Dm444 ${font "SpaceGrotesk-Regular.ttf"} $out/share/fonts/truetype/SpaceGrotesk-Regular.ttf
  install -Dm444 ${font "SpaceGrotesk-Medium.ttf"} $out/share/fonts/truetype/SpaceGrotesk-Medium.ttf
  install -Dm444 ${font "SpaceGrotesk-Bold.ttf"} $out/share/fonts/truetype/SpaceGrotesk-Bold.ttf
  install -Dm444 ${font "OFL-SpaceGrotesk.txt"} $out/share/licenses/cybexos-space-grotesk/OFL.txt
''
