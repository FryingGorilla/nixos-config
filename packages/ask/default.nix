{ writeShellApplication, symlinkJoin, runCommand, bubblewrap, curl, gawk, git, gnugrep, jq, tealdeer, util-linux }:

let
  lib = runCommand "ask-lib" { } "install -Dm644 ${./excerpt.awk} $out/excerpt.awk";
  command = name: runtimeInputs: writeShellApplication {
    inherit name runtimeInputs;
    text = ''
      ASK_LIB=${lib}
    '' + builtins.readFile (./. + "/${name}.sh");
  };
  helpdoc = command "helpdoc" [ bubblewrap gawk tealdeer util-linux ];
in
symlinkJoin {
  name = "ask";
  paths = [
    # claude, codex and systemctl come from PATH, to match the installed versions.
    (command "ask" [ curl gawk git gnugrep helpdoc jq util-linux ])
    helpdoc
  ];
}
