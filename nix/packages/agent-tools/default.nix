# The `claude` and `codex` commands. Each starts this account's own newer copy
# (cybex update tools, lifecycle/cybexos/tools.py) or else the copy this
# release ships (../claude-code, ../codex), in the same environment. The
# account's copies are the makers' unpatched downloads and start through
# nix-ld; without it (`accountCopies = false`) only the release's copy runs.
{ lib, callPackage, stdenvNoCC, makeBinaryWrapper, runtimeShell, accountCopies ? true }:
let
  launcher = { shipped, title, program }: let
    command = shipped.meta.mainProgram;
    version = lib.splitVersion shipped.version;
  in stdenvNoCC.mkDerivation {
    # Software, the update review and `cybex apps` know it by these.
    inherit (shipped) pname version;
    dontUnpack = true;
    strictDeps = true;
    nativeBuildInputs = [ makeBinaryWrapper ];
    installPhase = ''
      runHook preInstall
      mkdir -p $out/bin $out/libexec
      ${if accountCopies then ''
        substitute ${./launch.sh} $out/libexec/${command} \
          --subst-var-by shell ${runtimeShell} \
          --subst-var-by title ${lib.escapeShellArg title} \
          --subst-var-by name ${shipped.pname} \
          --subst-var-by program ${program} \
          --subst-var-by major ${lib.elemAt version 0} \
          --subst-var-by minor ${lib.elemAt version 1} \
          --subst-var-by patch ${lib.elemAt version 2} \
          --subst-var-by shipped ${lib.getExe shipped}
        chmod 755 $out/libexec/${command}
        ${if shipped ? environment
          then "makeWrapper $out/libexec/${command} $out/bin/${command} ${shipped.environment}"
          else "ln -s ../libexec/${command} $out/bin/${command}"}
      '' else ''
        ln -s ${lib.getExe shipped} $out/bin/${command}
      ''}
      if [ -d ${shipped}/share ]; then ln -s ${shipped}/share $out/share; fi
      runHook postInstall
    '';
    passthru = {
      inherit shipped;
      agentTool = shipped.pname;
      # The release's copy builds here too (nix/modules/prebuilt.nix).
      cybexosLocalBuilds = [ shipped ];
    };
    meta = {
      inherit (shipped.meta) description homepage changelog license platforms mainProgram;
    };
  };
in {
  codex = launcher { shipped = callPackage ../codex {}; title = "Codex"; program = "bin/codex"; };
  claude-code = launcher { shipped = callPackage ../claude-code {}; title = "Claude Code"; program = "claude"; };
}
