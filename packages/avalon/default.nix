{ writeShellApplication, fetchFromGitHub, coreutils, curl, gawk, gnugrep, jq, patch, python3, socat }:

let
  # The newest commit on 24 December 2026, the one that nemochonk.patch changes.
  source = fetchFromGitHub {
    owner = "Linsche";
    repo = "Avalon";
    rev = "12936734d3edf9c3495fa39f6b9c83d9c750492f";
    hash = "sha256-lye4DjGfVIyRJE07vUl10StUxVEoCappNEEujXILxZE=";
  };
in
writeShellApplication {
  name = "nemochonk";
  # docker and systemctl come from PATH, to match the running services.
  runtimeInputs = [ coreutils curl gawk gnugrep jq patch python3 socat ];
  runtimeEnv = {
    SOURCE = "${source}";
    PATCH = "${./nemochonk.patch}";
    CONTAINER = "${./container}";
    BUILD = "${./build.sh}";
    EXPERTS = "${./experts.bin}";
    SPEED = "${./speed.py}";
    # The engine is compiled by `nemochonk setup` instead of Nix, because it needs
    # this exact ROCm. It gets a new name only when one of these changes, so
    # updating nixpkgs does not compile it again.
    ENGINE_ID = builtins.substring 0 8 (builtins.hashString "sha256" (toString [
      source.rev
      (builtins.readFile ./nemochonk.patch)
      (builtins.readFile ./container/Dockerfile)
      (builtins.readFile ./container/packages.sha256)
      (builtins.readFile ./build.sh)
    ]));
    # The container has a name of its own, so a changed patch does not download
    # ROCm again.
    IMAGE_ID = builtins.substring 0 8 (builtins.hashString "sha256" (toString [
      (builtins.readFile ./container/Dockerfile)
      (builtins.readFile ./container/packages.sha256)
    ]));
    MODEL_URL = "https://huggingface.co/Abiray/NemoChonk-Nano-95B-A7B-Preview-Uncensored-GSQ-RCO-GGUF/resolve/f6c90266dd2b4d1124bef0f4a921accab38e2edb/NemoChonk-Nano-95B-A7B-Preview-Uncensored-GSQ-RCO-IQ3_XXS.gguf";
    MODEL_SHA256 = "984210d68ac0537b1e1a7c1ef5efe07e54124b26650b60ffa9a6e624167b20b9";
  };
  text = builtins.readFile ./nemochonk.sh;
}
