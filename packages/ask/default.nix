{ writeShellApplication, curl, git, jq }:

writeShellApplication {
  name = "ask";
  # claude, codex and systemctl come from PATH, to match the installed versions.
  runtimeInputs = [ curl git jq ];
  text = builtins.readFile ./ask.sh;
}
