{ ... }:
let data = builtins.fromJSON (builtins.readFile ./app-pins.json);
in {
  assertions = [{ assertion = data.schema == 1; message = "Unsupported machine app-pins declaration"; }];
  cybexos.apps.pins = data.pins;
}
