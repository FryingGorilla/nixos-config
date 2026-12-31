{ writeShellApplication, curl, jq }:

writeShellApplication {
  name = "avalon-model";
  runtimeInputs = [ curl jq ];
  text = builtins.readFile ./avalon-model.sh;
}
