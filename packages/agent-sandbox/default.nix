{ lib, writeShellApplication, writeText, symlinkJoin, bash, bubblewrap, coreutils, curl, nftables, openssh, passt, ask, secVm }:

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
    (command "pi-box" [ ask bubblewrap coreutils curl netbox ] {
      PI_BOX_MODELS = writeText "models.json" (builtins.toJSON (lib.recursiveUpdate
        (import ./models.nix "127.0.0.1")
        { providers.local = import ../ask/pi-provider.nix { inherit lib; port = 10532; }; }));
      PI_BOX_RESOLV = writeText "resolv.conf" "nameserver 9.9.9.9\nnameserver 1.1.1.1\n";
    })
    (command "sec" [ bubblewrap coreutils netbox openssh ] {
      SEC_RUNNER_DIR = "${secVm.config.microvm.declaredRunner}/bin";
    })
  ];
}
