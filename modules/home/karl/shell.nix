{ ... }:

{
  flake.homeModules.karl-shell = { config, lib, osConfig, pkgs, ... }: {
    programs.git = {
      enable = true;
      settings = {
        init.defaultBranch = "main";
        # Do not execute an untrusted bare repository without explicit approval.
        safe.bareRepository = "explicit";
        user = {
          name = "Karl Markus Konstabel";
          email = "karlmarkus.konstabel@gmail.com";
        };
        # What `gh auth setup-git` would write; it can't, as this file is read-only.
        # The empty entry drops helpers inherited from other config files.
        credential = lib.genAttrs [ "https://github.com" "https://gist.github.com" ] (_: {
          helper = [ "" "${pkgs.gh}/bin/gh auth git-credential" ];
        });
      };
    };

    # Keep history inside a preserved directory (zsh may replace history files).
    home.activation.migrateZshHistory = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      history_dir="${config.xdg.dataHome}/zsh"
      if [ ! -e "$history_dir/history" ]; then
        run mkdir -p "$history_dir"
        if [ -s "${config.xdg.configHome}/zsh/.zsh_history" ]; then
          run cp "${config.xdg.configHome}/zsh/.zsh_history" "$history_dir/history"
        elif [ -s "${config.home.homeDirectory}/.zsh_history" ]; then
          run cp "${config.home.homeDirectory}/.zsh_history" "$history_dir/history"
        fi
      fi
    '';

    # The CLI saves the server at once, but then waits for the vault to answer and
    # never exits if it is offline. So read the setting from its file instead, and
    # judge success by that. Run after login to not block Home Manager activation.
    systemd.user.services.configure-bitwarden-cli = {
      Unit.Description = "Configure the Bitwarden CLI server";
      Service = {
        Type = "oneshot";
        TimeoutStartSec = "20s";
        ExecStart = pkgs.writeShellScript "configure-bitwarden-cli" ''
          set -e
          bitwarden_server="https://valge-asus.taila64456.ts.net"
          configured() {
            ${pkgs.jq}/bin/jq -e --arg server "$bitwarden_server" \
              '.global_environment_environment.urls.base == $server' \
              "''${BITWARDENCLI_APPDATA_DIR:-$HOME/.config/Bitwarden CLI}/data.json" >/dev/null 2>&1
          }
          if ! configured; then
            ${pkgs.coreutils}/bin/timeout 10 ${pkgs.bitwarden-cli}/bin/bw config server "$bitwarden_server" || true
            configured
          fi
        '';
      };
    };

    systemd.user.timers.configure-bitwarden-cli = {
      Unit.Description = "Configure the Bitwarden CLI after session startup";
      Timer = {
        OnActiveSec = "15s";
        AccuracySec = "1s";
      };
      Install.WantedBy = [ "timers.target" ];
    };

    programs.tealdeer.settings.updates.auto_update = true;

    programs.oh-my-posh = {
      enable = true;
      enableZshIntegration = true;
      # The atomic theme, changed so that kitty gets two cells for each icon: it
      # shrinks an icon into one unless a real space follows it.
      configFile = toString (pkgs.runCommand "atomic.omp.json" { nativeBuildInputs = [ pkgs.jq ]; } ''
        jq '
          walk(if type == "string" then gsub("\u200b"; " ") else . end)
          | (.blocks[].segments[] | select(.type == "os")).template |= sub("{{.Icon}} "; "{{.Icon}}  ")
          | (.blocks[].segments[] | select(.type == "path")).template += " "
          | (.blocks[].segments[] | select(.type == "git")).template
            |= sub("{{ .UpstreamIcon }}"; "{{ if .UpstreamIcon }}{{ .UpstreamIcon }} {{ end }}")
          | (.blocks[].segments[] | select(.type == "battery")).template
            |= sub("{{ .Icon }}"; "{{ .Icon }} ")
        ' ${config.programs.oh-my-posh.package}/share/oh-my-posh/themes/atomic.omp.json > $out
      '');
    };

    programs.zoxide = {
      enable = true;
      enableZshIntegration = true;
      options = [ "--cmd cd" ];
    };

    programs.direnv = {
      enable = true;
      enableZshIntegration = true;
      nix-direnv.enable = true;
    };

    programs.bat.enable = true;

    programs.eza = {
      enable = true;
      enableZshIntegration = true;
    };

    programs.fzf = {
      enable = true;
      enableZshIntegration = true;
      defaultOptions = [ "--height=40%" "--layout=reverse" "--border" ];
    };

    programs.zsh = {
      enable = true;
      enableCompletion = true;
      defaultKeymap = "viins";
      autosuggestion.enable = true;
      syntaxHighlighting.enable = true;

      history = {
        path = "${config.xdg.dataHome}/zsh/history";
        size = 100000;
        save = 100000;
        append = true;
        share = true;
        extended = true;
        ignoreSpace = true;
        ignoreDups = true;
        findNoDups = true;
        expireDuplicatesFirst = true;
      };

      historySubstringSearch = {
        enable = true;
        searchUpKey = [ "^[[A" "^[OA" ];
        searchDownKey = [ "^[[B" "^[OB" ];
      };

      setOptions = [
        "AUTO_PUSHD" # Keep visited directories in the directory stack.
        "PUSHD_IGNORE_DUPS"
        "PUSHD_SILENT"
        "INTERACTIVE_COMMENTS"
        "NO_BEEP"
        "HIST_REDUCE_BLANKS"
      ];

      shellAliases = {
        code = "codium";
        sudo = "sudo ";
        cat = "bat --paging=never";
        top = "btop";
        htop = "btop";
        tree = "eza --tree";
        ff = "fd";
        z = "cd";
        zi = "cdi";
        # In a specialisation, such as the PC's "ai", whose tag is also its name,
        # this stays in it. `switch --specialisation` would make it the default at
        # boot, so the system is installed first and only then activated.
        rebuild =
          if osConfig.system.nixos.tags == [ ] then
            "sudo nixos-rebuild switch --flake ~/.config/nixos#$(hostname) --accept-flake-config"
          else
            "sudo sh -c \"nixos-rebuild boot --flake $HOME/.config/nixos#$(hostname) --accept-flake-config && nixos-rebuild test --specialisation ${lib.concatStrings osConfig.system.nixos.tags} --store-path /nix/var/nix/profiles/system\"";
        rebuild-boot = "sudo nixos-rebuild boot --flake ~/.config/nixos#$(hostname) --accept-flake-config";
        update = "nix flake update --flake path:~/.config/nixos && rebuild";
      };

      initContent = ''
        # Select completions with the arrow keys and match either letter case.
        zstyle ':completion:*' menu select
        zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'
        zstyle ':completion:*' group-name '''
        zstyle ':completion:*:descriptions' format '%B%d%b'
        zstyle ':completion:*' list-colors "''${(s.:.)LS_COLORS}"
        zstyle ':completion:*' squeeze-slashes true

        # Word movement/deletion, plus common terminal Home/End/Delete codes.
        bindkey '^[[1;5C' forward-word
        bindkey '^[[1;5D' backward-word
        bindkey '^H' backward-kill-word
        bindkey '^[[3;5~' kill-word
        bindkey '^[[H' beginning-of-line
        bindkey '^[OH' beginning-of-line
        bindkey '^[[1~' beginning-of-line
        bindkey '^[[F' end-of-line
        bindkey '^[OF' end-of-line
        bindkey '^[[4~' end-of-line
        bindkey '^[[3~' delete-char
        bindkey '^[[Z' reverse-menu-complete
      '';
    };
  };
}
