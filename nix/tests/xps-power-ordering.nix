# Check the real packaged services and generated LPMd override without starting
# hardware daemons. Targets and D-Bus are isolated from the build host. Also
# check that LPMd's policies are Intel's but for Panther Lake's low-power mode.
{ nixpkgs, pkgs, module ? null, system ? "x86_64-linux", xpsConfig ? null }:
let
  config = if xpsConfig != null then xpsConfig else (nixpkgs.lib.nixosSystem {
    inherit system;
    modules = [ module ./machine.nix {
      cybexos.hardware.xps = { enable = true; sku = "0DB9"; camera = false; };
    } ];
  }).config;
  lpmd = nixpkgs.lib.findFirst (p: nixpkgs.lib.getName p == "intel-lpmd") null config.systemd.packages;
  service = config.systemd.services.intel_lpmd;
in pkgs.runCommand "cybexos-xps-power-ordering" {
  nativeBuildInputs = [ pkgs.systemd ];
} ''
  mkdir units
  cp ${lpmd}/lib/systemd/system/intel_lpmd.service units/
  cp ${config.services.power-profiles-daemon.package}/lib/systemd/system/power-profiles-daemon.service units/
  cp ${config.services.upower.package}/etc/systemd/system/upower.service units/
  mkdir units/intel_lpmd.service.d
  cp ${config.systemd.units."intel_lpmd.service".unit}/intel_lpmd.service units/intel_lpmd.service.d/overrides.conf
  if grep -qE '^After=.*(multi-user|display-manager|network-online)\.target' units/power-profiles-daemon.service; then
    echo "power-profiles-daemon.service still waits on multi-user, display-manager or network-online"
    exit 1
  fi

  for target in basic sysinit shutdown; do
    printf '[Unit]\nDefaultDependencies=no\n' > "units/$target.target"
  done
  cat > units/multi-user.target <<'EOF'
  [Unit]
  Requires=basic.target
  After=basic.target
  EOF
  cat > units/graphical.target <<'EOF'
  [Unit]
  Requires=multi-user.target
  Wants=display-manager.target
  After=multi-user.target display-manager.target
  EOF
  cat > units/display-manager.target <<'EOF'
  [Unit]
  After=multi-user.target
  EOF
  cat > units/dbus.service <<EOF
  [Service]
  ExecStart=${pkgs.coreutils}/bin/true
  EOF
  cat > units/dbus.socket <<'EOF'
  [Socket]
  ListenStream=/run/dbus/system_bus_socket
  EOF

  # Materialize the NixOS activation links for PPD and LPMd.
  for target in ${nixpkgs.lib.escapeShellArgs config.systemd.services.power-profiles-daemon.wantedBy}; do
    mkdir -p "units/$target.wants"
    ln -s ../power-profiles-daemon.service "units/$target.wants/"
  done
  test -L units/graphical.target.wants/power-profiles-daemon.service
  for target in ${nixpkgs.lib.escapeShellArgs service.wantedBy}; do
    mkdir -p "units/$target.wants"
    ln -s ../intel_lpmd.service "units/$target.wants/"
  done
  # Verification uses the same target ordering rules in either scope. User
  # scope keeps systemd 262's manager scratch directory inside the sandbox;
  # system scope unconditionally tries to create /run/systemd, even with --root.
  export SYSTEMD_UNIT_PATH="$PWD/units"
  export XDG_RUNTIME_DIR="$PWD/runtime"
  mkdir -m 700 "$XDG_RUNTIME_DIR"
  verify() {
    systemd-analyze --user verify --man=no graphical.target
  }
  verify > fixed.log 2>&1 || { cat fixed.log; exit 1; }
  if grep -qi 'ordering cycle' fixed.log; then
    cat fixed.log
    exit 1
  fi

  # Keeping LPMd in graphical.target also stays cycle-free against stock
  # upstream PPD (which keeps After=multi-user.target); moving LPMd back to
  # multi-user.target reproduces the old cycle (negative control).
  install -m 0644 ${pkgs.power-profiles-daemon}/lib/systemd/system/power-profiles-daemon.service units/power-profiles-daemon.service
  verify > upstream.log 2>&1 || { cat upstream.log; exit 1; }
  if grep -qi 'ordering cycle' upstream.log; then
    cat upstream.log
    exit 1
  fi
  rm units/*.target.wants/intel_lpmd.service
  mkdir -p units/multi-user.target.wants
  ln -s ../intel_lpmd.service units/multi-user.target.wants/
  verify > old.log 2>&1 || true
  grep -i 'ordering cycle' old.log

  # The policies are Intel's files. Only the Panther Lake one differs, in its
  # three low-power switches; Performance keeps low-power mode off.
  stock=${lpmd}/share/intel-lpmd
  policies=${config.environment.etc."intel_lpmd".source}
  diff -r -x intel_lpmd_config_F6_M204.xml "$stock" "$policies"
  diff "$stock/intel_lpmd_config_F6_M204.xml" "$policies/intel_lpmd_config_F6_M204.xml" > policy.diff || true
  grep '^[<>]' policy.diff | tr -d ' \t' > changed
  cat > expected <<'EOF'
  <<Mode>-1</Mode>
  ><Mode>0</Mode>
  <<BalancedDef>-1</BalancedDef>
  ><BalancedDef>0</BalancedDef>
  <<PowersaverDef>-1</PowersaverDef>
  ><PowersaverDef>0</PowersaverDef>
  EOF
  diff expected changed
  grep -q '<PerformanceDef>-1</PerformanceDef>' "$policies/intel_lpmd_config_F6_M204.xml"
  touch "$out"
''
