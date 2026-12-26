{ ... }:

{
  flake.nixosModules.base = { lib, pkgs, ... }: {
    nix.settings = {
      experimental-features = [ "nix-command" "flakes" ];
      substituters = [
        "https://noctalia.cachix.org"
        "https://nix-community.cachix.org"
        "https://cache.numtide.com"
      ];
      trusted-public-keys = [
        "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      ];
    };
    # Without options it keeps every system generation, so rollbacks still work.
    nix.gc = {
      automatic = true;
      dates = "weekly";
    };
    nixpkgs.config.allowUnfree = true;

    boot.loader.systemd-boot.enable = true;
    boot.loader.efi.canTouchEfiVariables = true;

    networking.networkmanager.enable = true;

    time.timeZone = "Europe/Tallinn";
    i18n.defaultLocale = "en_US.UTF-8";

    programs.zsh.enable = true;

    # Lets programs run that are not built for NixOS, such as uv's Python versions
    # and what editor extensions bring along.
    programs.nix-ld.enable = true;

    virtualisation.docker.rootless = {
      enable = true;
      setSocketVariable = true;
    };
    # Otherwise it also starts, and fails, for the user of the login screen.
    systemd.user.services.docker.unitConfig.ConditionUser = lib.mkForce "!@system";

    # Smart-card reader access for DigiDoc4 and the Web eID native messaging host.
    services.pcscd.enable = true;

    services.tailscale = {
      enable = true;
      openFirewall = true;
    };

    environment.systemPackages = with pkgs; [
      curl
      git
      jq
      qdigidoc
      ripgrep
      unzip
      vim
      wget
    ];
  };
}
