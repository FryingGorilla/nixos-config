{ writeShellApplication, writeText, symlinkJoin, runCommand, bubblewrap, coreutils, curl, gawk, git, gnugrep, jq, tealdeer, util-linux, localUrl }:

let
  lib = runCommand "ask-lib" { } "install -Dm644 ${./excerpt.awk} $out/excerpt.awk";
  models = writeText "models.json" (builtins.toJSON (import ./models.nix));
  command = name: runtimeInputs: writeShellApplication {
    inherit name runtimeInputs;
    text = ''
      export ASK_LIB=${lib}
      export ASK_URL="''${ASK_URL:-${localUrl}}"
      export ASK_MODELS="''${ASK_MODELS:-${models}}"
    '' + builtins.readFile (./. + "/${name}.sh");
  };
  helpdoc = command "helpdoc" [ bubblewrap gawk tealdeer util-linux ];
  ask-models = command "ask-models" [ coreutils curl gawk gnugrep jq ];
in
symlinkJoin {
  name = "ask";
  paths = [
    # claude, codex and systemctl come from PATH, to match the installed versions.
    (command "ask" [ ask-models coreutils curl gawk git gnugrep helpdoc jq util-linux ])
    (command "commit-message" [ ask-models coreutils curl gawk git gnugrep jq ])
    ask-models
    helpdoc
  ];
}
