{ ... }:
{
  flake.nixosModules.installed-system = { config, lib, ... }: {
    # Userborn maintains /etc account-file symlinks into persistent storage.
    # Persist the whole directory so atomic password-file replacements work.
    services.userborn = {
      enable = true;
      passwordFilesLocation = "/var/lib/nixos/users";
    };
    users.mutableUsers = true;
    # The installer prompts for a password; existing passwords remain mutable.
    users.users.karl.uid = 1000;
    users.users.root.hashedPassword = "!";

    # Userborn does not generate subordinate ID files. Render explicitly
    # declared ranges so rootless containers can create their user namespaces.
    environment.etc = let
      users = lib.filter (user: user.enable) (lib.attrValues config.users.users);
      renderRanges = rangeOption: startOption:
        lib.concatMapStrings (user:
          lib.concatMapStrings (range:
            "${user.name}:${toString range.${startOption}}:${toString range.count}\n"
          ) user.${rangeOption}
        ) users;
    in {
      # newuidmap/newgidmap reject symlinks; a mode makes NixOS copy real files.
      "subuid" = {
        text = renderRanges "subUidRanges" "startUid";
        mode = "0644";
      };
      "subgid" = {
        text = renderRanges "subGidRanges" "startGid";
        mode = "0644";
      };
    };

    # Let user-run passwd changes re-encrypt the login keyring with the new
    # password. Running passwd as root cannot provide the old keyring password.
    security.pam.services.passwd.enableGnomeKeyring = true;
    # "sufficient" returns before pam_gnome_keyring sees the new password.
    security.pam.services.passwd.rules.password.unix.control = lib.mkForce "required";

    preservation.preserveAt."/persist".directories = [
      { directory = "/var/lib/userborn"; inInitrd = true; }
    ];

    # Limit simultaneous local builds on the laptop. Installation also needs
    # these options on the live environment's Nix commands (see README).
    nix.settings = {
      max-jobs = 1;
      cores = 2;
    };
  };
}
