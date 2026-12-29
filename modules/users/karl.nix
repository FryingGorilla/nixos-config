{ inputs, self, ... }:

{
  flake.nixosModules.karl = { pkgs, ... }: {
    users.users.karl = {
      isNormalUser = true;
      extraGroups = [ "networkmanager" "wheel" ];
      # Stable subordinate IDs for rootless containers, including with Userborn.
      autoSubUidGidRange = false;
      subUidRanges = [ { startUid = 100000; count = 65536; } ];
      subGidRanges = [ { startGid = 100000; count = 65536; } ];
      shell = pkgs.zsh;
    };

    home-manager = {
      # Preserve existing files when Home Manager takes over their configuration.
      backupFileExtension = "before-home-manager-20261223";
      useGlobalPkgs = true;
      useUserPackages = true;
      extraSpecialArgs = { inherit inputs; };
      sharedModules = [
        # Home Manager's own Noctalia module clashes with the one from Noctalia.
        { disabledModules = [ "programs/noctalia" ]; }
        inputs.noctalia.homeModules.default
        self.homeModules.karl
        self.homeModules.karl-ai
        self.homeModules.karl-desktop
        self.homeModules.karl-programs
        self.homeModules.karl-shell
      ];
      users.karl = { };
    };
  };
}
