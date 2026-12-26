{ ... }:

{
  flake.nixosModules.ephemeral-root = { lib, ... }: {
    # The root filesystem is RAM-backed. State that should survive a reboot is
    # explicitly bind-mounted from /persist by preservation.
    boot.initrd.systemd.enable = true;

    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
      options = lib.mkDefault [ "size=4G" "mode=755" ];
    };
    fileSystems."/nix".neededForBoot = true;
    fileSystems."/persist".neededForBoot = true;

    # Sudo's record of having shown its lecture is wiped with the root, so it
    # would otherwise repeat after every boot.
    security.sudo.extraConfig = "Defaults lecture = never";

    boot.tmp = {
      useTmpfs = false;
      cleanOnBoot = true;
    };

    preservation = {
      enable = true;
      preserveAt."/persist" = {
        files = [
          {
            file = "/etc/machine-id";
            inInitrd = true;
          }
        ];
        directories = [
          # Disk-backed scratch space, mounted before boot-time cleanup runs.
          { directory = "/tmp"; mode = "1777"; inInitrd = true; }
          "/var/log"
          { directory = "/var/lib/nixos"; inInitrd = true; }
          "/var/lib/systemd/coredump"
          # When weekly timers last ran, so that runs missed while off are caught up.
          "/var/lib/systemd/timers"
          "/var/lib/bluetooth"
          "/var/lib/tailscale"
          "/etc/NetworkManager/system-connections"
          "/etc/ssh"
        ];
        users.karl = {
          directories = [
            "Downloads"
            "Documents"
            "Projects"
            "Media"
            "Game Backups"
            ".config/nixos"
            ".config/normcap"
            ".config/Bitwarden"
            ".config/Bitwarden CLI"
            ".config/vesktop"
            ".config/spotify"
            # Sign-ins, trusted folders and unsaved files, and the extensions,
            # which VSCodium would otherwise download into RAM after each start.
            ".config/VSCodium"
            ".vscode-oss"
            ".config/gh"
            # Caches would otherwise fill the RAM-backed root. This also keeps
            # Spotify logged in, as it stores cookies alongside its cache.
            ".cache"
            ".npm"
            "go/pkg"
            ".local/share"
            ".local/state/noctalia"
            ".codex"
            ".claude"
            ".pi"
            ".docker"
            ".ssh"
            ".librewolf"
            ".mozilla"
          ];
          files = [ ".zsh_history" ];
        };
      };
    };

    systemd.tmpfiles.settings.preservation = {
      "/home/karl/.config".d = { user = "karl"; group = "users"; mode = "0755"; };
      "/home/karl/.local".d = { user = "karl"; group = "users"; mode = "0755"; };
      "/home/karl/go".d = { user = "karl"; group = "users"; mode = "0755"; };
    };

    # This service cannot commit through preservation's machine-id bind mount.
    systemd.suppressedSystemUnits = [ "systemd-machine-id-commit.service" ];
  };
}
