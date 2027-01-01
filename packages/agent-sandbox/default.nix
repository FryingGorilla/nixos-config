{ lib, callPackage, linkFarm, writeShellApplication, writeText, symlinkJoin, bash, bubblewrap, coreutils, curl, jq, git, nftables, openssh, passt, python3, nmap, sqlmap, httpx, util-linux, ask, secVm ? null, pi ? null }:

let
  command = name: runtimeInputs: env: writeShellApplication {
    inherit name runtimeInputs;
    text = lib.concatStrings (lib.mapAttrsToList (k: v: "${k}=${v}\n") env)
      + builtins.readFile (./. + "/${name}.sh");
  };
  netbox = command "netbox" [ bash nftables passt ] { };
  avalon-model = callPackage ./avalon-model.nix { };
  piTools = symlinkJoin {
    name = "pi-tools";
    paths = [ bash coreutils curl git jq python3 nmap sqlmap httpx util-linux ];
  };
in
symlinkJoin {
  name = "agent-sandbox";
  paths = [
    netbox
    # pi comes from PATH unless the caller supplies a specific wrapper.
    (command "pi-box" ([ ask avalon-model bubblewrap coreutils jq netbox piTools ]
      ++ lib.optionals (pi != null) [ pi ]) {
      PI_BOX_TOOLS = piTools;
      PI_BOX_PI_DEFAULT = if pi == null then "" else "${pi}/bin/pi";
      PI_BOX_EXTENSIONS = linkFarm "pi-extensions" { "retry-summary.ts" = ./retry-summary.ts; "web.ts" = ./web/web.ts; };
      PI_BOX_MODELS = writeText "models.json" (builtins.toJSON (lib.recursiveUpdate
        (import ./models.nix "127.0.0.1")
        { providers.local = import ../ask/pi-provider.nix { inherit lib; port = 10532; }; }));
      PI_BOX_RESOLV = writeText "resolv.conf" "nameserver 9.9.9.9\nnameserver 1.1.1.1\n";
      PI_BOX_SETTINGS = writeText "settings.json" (builtins.toJSON (import ./settings.nix));
      PI_BOX_WEB = callPackage ./web { };
    })
  ] ++ lib.optionals (secVm != null) [
    (command "sec" [ avalon-model bubblewrap coreutils netbox openssh ] {
      SEC_RUNNER_DIR = "${secVm.config.microvm.declaredRunner}/bin";
    })
  ];
}
