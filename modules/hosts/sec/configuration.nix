{ inputs, ... }:

{
  # The virtual machine behind the sec command.
  # Everything except /work is new at each start. The network rules are outside it,
  # in packages/agent-sandbox/netbox.sh, so root in here cannot change them.
  flake.nixosConfigurations.sec = inputs.nixpkgs.lib.nixosSystem {
    modules = [
      inputs.microvm.nixosModules.microvm
      ({ lib, pkgs, ... }: {
        nixpkgs.hostPlatform = "x86_64-linux";
        networking.hostName = "sec";
        system.stateVersion = "26.05";

        microvm = {
          hypervisor = "qemu";
          vcpu = 4;
          mem = 2560; # exactly 2048 makes QEMU hang
          interfaces = [ { type = "user"; id = "net"; mac = "02:00:00:00:00:01"; } ];
          forwardPorts = [ { from = "host"; host.address = "127.0.0.1"; host.port = 10522; guest.port = 22; } ];
          volumes = [
            { image = "scratch.img"; mountPoint = "/scratch"; size = 20480; }
            { image = "work.img"; mountPoint = "/work"; size = 40960; }
          ];
          writableStoreOverlay = "/scratch/store";
        };
        fileSystems."/scratch".neededForBoot = true;
        # The root is in RAM, which is scarce beside a large model.
        fileSystems."/tmp" = { device = "/scratch/tmp"; fsType = "none"; options = [ "bind" ]; };
        systemd.tmpfiles.rules = [
          "d /scratch/tmp 1777 root root"
          "d /work 0755 agent users"
          "d /home/agent/.pi 0755 agent users"
          "d /home/agent/.pi/agent 0755 agent users"
          "C /home/agent/.pi/agent/AGENTS.md 0644 agent users - ${../../../packages/agent-sandbox/sec-tools.md}"
          "d /home/agent/.pi/agent/extensions 0755 agent users"
          "C /home/agent/.pi/agent/extensions/retry-summary.ts 0644 agent users - ${../../../packages/agent-sandbox/retry-summary.ts}"
          "C /home/agent/.pi/agent/extensions/web.ts 0644 agent users - ${../../../packages/agent-sandbox/web/web.ts}"
          "C /home/agent/.pi/agent/settings.json 0644 agent users - ${
            pkgs.writeText "settings.json" (builtins.toJSON (import ../../../packages/agent-sandbox/settings.nix))
          }"
          "C /home/agent/.pi/agent/models.json 0644 agent users - ${
            pkgs.writeText "models.json" (builtins.toJSON (import ../../../packages/agent-sandbox/models.nix "10.0.2.2"))
          }"
        ];

        networking.nameservers = [ "9.9.9.9" "1.1.1.1" ];
        networking.enableIPv6 = false;
        networking.useDHCP = false;
        systemd.network = {
          enable = true;
          networks."10-qemu" = { # the fixed addresses of QEMU's user network
            matchConfig.Type = "ether";
            address = [ "10.0.2.15/24" ];
            gateway = [ "10.0.2.2" ];
          };
        };
        networking.firewall.enable = false;

        # Only reachable from localhost on the PC, and there is nothing to protect
        # from the PC's own user.
        services.openssh = {
          enable = true;
          settings = { PermitEmptyPasswords = true; PermitRootLogin = "no"; };
        };
        security.pam.services.sshd.allowNullPassword = true;
        users.users.agent = { isNormalUser = true; extraGroups = [ "wheel" ]; hashedPassword = ""; };
        security.sudo.wheelNeedsPassword = false;

        nix.settings.experimental-features = [ "nix-command" "flakes" ];
        environment.sessionVariables.PI_CODING_AGENT_SESSION_DIR = "/work/.pi-sessions";
        environment.enableAllTerminfo = true;
        documentation.nixos.enable = false;
        # Lets programs that the agent downloads find their libraries.
        programs.nix-ld.enable = true;
        # The agent learns about these from packages/agent-sandbox/sec-tools.md.
        environment.systemPackages = with pkgs; [
          inputs.llm-agents.packages.x86_64-linux.pi
          (writeShellScriptBin "long-task" ''
            exec ${python3}/bin/python3 ${../../../packages/agent-sandbox/long-task.py} "$@"
          '')
          (callPackage ../../../packages/agent-sandbox/web { })
          # General
          bc curl fd file git jq p7zip ripgrep sqlite tmux tree unar unzip vim wget
          cargo cmake gcc gnumake go jdk nodejs perl php ruby rustc uv
          binutils gdb nasm patchelf qemu-user strace wabt xxd
          dig netcat-openbsd openldap openssl samba socat whois
          # PDF, documents and research
          chromium exiftool ghostscript mupdf-headless ocrmypdf pandoc poppler-utils
          qpdf tesseract
          ffmpeg-headless imagemagick sox
          (python3.withPackages (p: with p; [
            arxiv beautifulsoup4 gmpy2 httpx lxml numpy pdfplumber pillow playwright
            pymupdf pypdf requests sympy trafilatura z3-solver
          ]))
        ];
      })
    ];
  };
}
