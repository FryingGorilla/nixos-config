{ lib, writeShellApplication, writeText, symlinkJoin, bash, bubblewrap, coreutils, nftables, openssh, passt, secVm }:

let
  command = name: runtimeInputs: env: writeShellApplication {
    inherit name runtimeInputs;
    text = lib.concatStrings (lib.mapAttrsToList (k: v: "${k}=${v}\n") env)
      + builtins.readFile (./. + "/${name}.sh");
  };
  netbox = command "netbox" [ bash nftables passt ] { };
in
symlinkJoin {
  name = "agent-sandbox";
  paths = [
    netbox
    # pi comes from PATH, to match the installed version.
    (command "pi-box" [ bubblewrap coreutils netbox ] {
      PI_BOX_MODELS = writeText "models.json" (builtins.toJSON (import ./models.nix "127.0.0.1"));
      PI_BOX_RESOLV = writeText "resolv.conf" "nameserver 9.9.9.9\nnameserver 1.1.1.1\n";
    })
    (command "sec" [ bubblewrap coreutils netbox openssh ] {
      SEC_RUNNER_DIR = "${secVm.config.microvm.declaredRunner}/bin";
    })
  ];
}
