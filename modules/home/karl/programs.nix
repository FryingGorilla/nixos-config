{ inputs, ... }:

{
  flake.homeModules.karl-programs = { config, lib, pkgs, ... }:
  let
    spotifySpotx = ((pkgs.extend inputs.spotx-nix.overlays.default).spotify-spotx.override {
      # Block ads without enabling SpotX's experimental UI features.
      spotxArgs = [ "-e" ];
    }).overrideAttrs (old: {
      postInstall = (old.postInstall or "") + ''
        ${pkgs.python3}/bin/python3 ${./spotify-preferences.py} --patch-xpui $out/share/spotify/Apps/xpui.spa
      '';
    });
    spotifyPreferences = pkgs.writeText "spotify-preferences.json" (builtins.toJSON {
      "ui.minimize_to_tray" = true;
      "ui.track_os_notifications_enabled" = true;
    });
    configureSpotify = pkgs.writeShellScript "configure-spotify" ''
      exec ${pkgs.python3}/bin/python3 ${./spotify-preferences.py} ${spotifyPreferences}
    '';
    spotifyDesktop = pkgs.symlinkJoin {
      name = "spotify-desktop";
      paths = [ spotifySpotx ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      postBuild = ''
        # Work around Spotify's Wayland frame and close-to-tray issues.
        # The upstream Nix wrapper otherwise unsets DISPLAY on Wayland.
        wrapProgram $out/bin/spotify \
          --set NIXOS_OZONE_WL 0 \
          --run ${configureSpotify} \
          --add-flags "--ozone-platform=x11 --disable-features=HardwareMediaKeyHandling,MediaSessionService"
      '';
    };
    # VSCodium updates its extensions by itself, so these are only the versions
    # that a new installation starts with.
    openVsx = publisher: name: version: platform: hash: pkgs.vscode-utils.buildVscodeExtension {
      pname = "${publisher}-${name}";
      inherit version;
      vscodeExtPublisher = publisher;
      vscodeExtName = name;
      vscodeExtUniqueId = "${publisher}.${name}";
      src = pkgs.fetchurl {
        name = "${publisher}.${name}-${version}.vsix";
        url = "https://open-vsx.org/api/${publisher}/${name}/" + (if platform == null
          then "${version}/file/${publisher}.${name}-${version}.vsix"
          else "${platform}/${version}/file/${publisher}.${name}-${version}@${platform}.vsix");
        inherit hash;
      };
    };
    # A button that fills in the commit message; see commit-message in packages/ask.
    commitMessage = pkgs.vscode-utils.buildVscodeExtension {
      pname = "karl-commit-message";
      version = (lib.importJSON ../../../packages/ask/editor/package.json).version;
      vscodeExtPublisher = "karl";
      vscodeExtName = "commit-message";
      vscodeExtUniqueId = "karl.commit-message";
      src = ../../../packages/ask/editor;
      sourceRoot = "editor";
    };
    localModels = map (model: {
      inherit (model) name;
      endpoint = "http://127.0.0.1:10532";
      aiModel = model.name;
    }) (lib.filter (model: model.code) (import ../../../packages/ask/models.nix)) ++ [{
      name = "NemoChonk (AI mode)";
      endpoint = "http://127.0.0.1:8090";
      aiModel = "local";
    }];
    codiumSettings = "${config.xdg.configHome}/VSCodium/User/settings.json";
  in
  {
    home.activation.configureBitwardenDesktop = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      bitwarden_data="${config.xdg.configHome}/Bitwarden/data.json"
      if [ -f "$bitwarden_data" ]; then
        run ${pkgs.python3}/bin/python3 - "$bitwarden_data" <<'PY'
      import json
      from pathlib import Path
      import sys
      import tempfile

      path = Path(sys.argv[1])
      data = json.loads(path.read_text())
      if data.get("global_theming_selection") != "dark":
          data["global_theming_selection"] = "dark"
          with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as file:
              json.dump(data, file, indent="\t", ensure_ascii=False)
              file.write("\n")
              temporary = Path(file.name)
          try:
              temporary.chmod(path.stat().st_mode & 0o777)
              temporary.replace(path)
          finally:
              temporary.unlink(missing_ok=True)
      PY
      fi
    '';

    # Extensions save settings of their own, llama-vscode even at every start. With a
    # read-only file that fails, and VSCodium then opens the file with the unsaved
    # change. So the settings below are merged into a real file, where they win.
    home.activation.vscodiumSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      settings=${lib.escapeShellArg codiumSettings}
      new=$settings.new
      run mkdir -p "$(dirname "$settings")"
      if [ -L "$settings" ] || [ ! -s "$settings" ]; then
        run install -m 644 ${config.home.file.${codiumSettings}.source} "$new"
        run mv "$new" "$settings"
      elif merged=$(${pkgs.jq}/bin/jq -s '.[0] * .[1]' "$settings" ${config.home.file.${codiumSettings}.source}); then
        run install -m 644 /dev/stdin "$new" <<<"$merged"
        run mv "$new" "$settings"
      else
        warnEcho "$settings has comments or errors, so it was left as it is"
      fi
    '';

    programs.vscodium = {
      enable = true;
      package = pkgs.vscodium.override {
        commandLineArgs = "--password-store=gnome-libsecret";
      };
      profiles.default = {
        userSettings = {
          "explorer.compactFolders" = false;
          "workbench.iconTheme" = "material-icon-theme";
          "workbench.sideBar.location" = "right";
          "workbench.secondarySideBar.defaultVisibility" = "hidden";
          "workbench.colorTheme" = "Dracula Theme";
          "terminal.integrated.fontFamily" = "monospace, 'Symbols Nerd Font Mono'";
          "clangd.path" = "${pkgs.clang-tools}/bin/clangd";
          "clangd.arguments" = [ "--header-insertion=never" ];
          "[python]"."editor.defaultFormatter" = "charliermarsh.ruff";
          "nix.enableLanguageServer" = true;
          "nix.serverPath" = "${pkgs.nixd}/bin/nixd";
          # commit-message has its own button, which needs no GitKraken account.
          "gitlens.menus".scmRepository.generateCommitMessage = false;
          "llama-vscode.ask_install_llamacpp" = false;
          # Completion while typing would need one more model in memory.
          "llama-vscode.enabled" = false;
          "llama-vscode.chat_models_list" = localModels;
          "llama-vscode.tools_models_list" = localModels;
        };
        extensions = (with pkgs.vscode-extensions; [
          dracula-theme.theme-dracula
          arrterian.nix-env-selector
          christian-kohler.path-intellisense
          dbaeumer.vscode-eslint
          eamodio.gitlens
          esbenp.prettier-vscode
          gruntfuggly.todo-tree
          jnoortheen.nix-ide
          mechatroner.rainbow-csv
          mkhl.direnv
          detachhead.basedpyright
          ms-python.python
          charliermarsh.ruff
          ms-toolsai.jupyter
          ms-toolsai.jupyter-keymap
          ms-toolsai.jupyter-renderers
          ms-toolsai.vscode-jupyter-cell-tags
          ms-toolsai.vscode-jupyter-slideshow
          llvm-vs-code-extensions.vscode-clangd
          vadimcn.vscode-lldb
          oderwat.indent-rainbow
          pkief.material-icon-theme
          tomoki1207.pdf
          usernamehw.errorlens
          yzhang.markdown-all-in-one
        ]) ++ [
          (openVsx "jeanp413" "open-remote-ssh" "0.3.1" null "sha256-xvFrIlq4aSXyvZ6Mxbox5hSXjM+hIPFQm99umeW+8T8=")
          (openVsx "Anthropic" "claude-code" "2.1.358" "linux-x64" "sha256-CiTM+709E2/vmdj3oNt04EdGmy+TrpY8GgjoanBjg/A=")
          (openVsx "openai" "chatgpt" "26.51218.51550" "linux-x64" "sha256-+hbHba5/of0pil0WQdGR2Cm4zptUpJh/8A9sR7o5vbs=")
          (openVsx "ggml-org" "llama-vscode" "0.0.82" null "sha256-eUn0EwtwRKhRuIW3YQml6dWJgZt3t3fpx57RCZtyNb0=")
          commitMessage
        ] ++ pkgs.vscode-utils.extensionsFromVscodeMarketplace [
          {
            # The publisher withdraws old releases. A 404 here means: move to a current one.
            name = "vscode-thunder-client";
            publisher = "rangav";
            version = "3.3.0";
            sha256 = "sha256-IQzMizOeBJ4CbnebZsyjdf1kEcJ/nF5jYWecLCIp/Hw=";
          }
        ];
      };
    };

    programs.librewolf = {
      enable = true;
      profiles.default = {
        id = 0;
        isDefault = true;
        settings = {
          "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
          # LibreWolf otherwise clears cookies and site storage on shutdown,
          # which logs out every account while retaining browsing history.
          "privacy.sanitize.sanitizeOnShutdown" = false;
          "privacy.clearOnShutdown_v2.cookiesAndStorage" = false;
          # Facebook Poke Back is a local, unsigned extension: LibreWolf
          # deletes sideloaded unsigned add-ons unless signature checks are
          # off, and autoDisableScopes = 0 enables it without a manual
          # approval click. Trade-off: unsigned add-ons in general can be
          # installed, not just this one.
          "xpinstall.signatures.required" = false;
          "extensions.autoDisableScopes" = 0;
        };
        userChrome = ''
          /* Unplug is configured declaratively; hide its configuration UI. */
          #unplug_unplug-extension-browser-action,
          toolbarbutton[data-extensionid="unplug@unplug-extension"],
          unified-extensions-item[extension-id="unplug@unplug-extension"] {
            display: none !important;
            visibility: collapse !important;
          }
        '';
        # Keep Facebook Home and Reel filters active without a temporary add-on.
        userContent = ''
          @-moz-document domain("facebook.com") {
          ${builtins.replaceStrings [ "[data-social-feed-blocker-home]" ] [
            ":has(a[aria-current='page']:is([href='/'], [href^='/?'], [href='/home.php'], [href='/feeds/']), [data-pagelet='MainFeed'], #stream_pagelet, #m_newsfeed_stream)"
          ]
            (builtins.readFile ../../../packages/social-feed-blocker/extension/facebook-home.css)}
          ${builtins.replaceStrings [ "[data-social-feed-blocker-reels]" ] [
            ":has(a[aria-current='page']:is([href^='/reel/'], [href^='/reels'], [href^='/watch/reels']))"
          ] (builtins.readFile ../../../packages/social-feed-blocker/extension/facebook.css)}
          }

          @-moz-document regexp("https?://([a-zA-Z0-9-]+\\.)*facebook\\.com/(reels?|watch/reels?|videos/reels?|share/r)([/?#].*)?") {
            /* The URL rule is evaluated on document load. Release it when a
               different Facebook tab becomes active during in-page navigation. */
            html:not(:has(:is(nav, [role="navigation"]) a[aria-current="page"]:not([href^="/reel"], [href^="/watch/reels"])))
              :is(main, [role="main"], [role="dialog"]:has(video)) {
              display: none !important;
            }
          }
        '';
        extensions.packages = [
          (pkgs.callPackage ../../../packages/facebook-poke-back { })
        ];
        extensions.settings = {
          "addon@darkreader.org" = {
            force = true;
            settings = {
              # Keep these preferences in local extension storage so the
              # declarative values are not replaced by Firefox Sync.
              syncSettings = false;
              theme = {
                grayscale = 25;
                sepia = 25;
              };
            };
          };
          "unplug@unplug-extension" = {
            force = true;
            settings = builtins.removeAttrs
              (builtins.fromJSON (builtins.readFile ./unplug-settings.json))
              [ "_version" ];
          };
          "{26b4f076-089c-4c69-8497-44b7e5c9faef}" = {
            force = true;
            settings.socialFocus_options_state = {
              youtube.socialFocus_youtube_gray_mode = true;
              facebook = {
                socialFocus_facebook_gray_mode = true;
                # SocialFocus has separate desktop and mobile feed controls.
                socialFocus_facebook_feed_hide_home_feed = true;
                socialFocus_facebook_home_feed_hide_feed = true;
              };
            };
          };
        };
      };
      policies.EncryptedMediaExtensions = {
        Enabled = true;
        Locked = true;
      };
      settings = {
        "media.gmp-provider.enabled" = true;
        "media.gmp-widevinecdm.enabled" = true;
        "media.gmp-widevinecdm.visible" = true;
        "media.gmp-manager.updateEnabled" = true;
        "media.gmp-manager.url" = "https://aus5.mozilla.org/update/3/GMP/%VERSION%/%BUILD_ID%/%BUILD_TARGET%/%LOCALE%/%CHANNEL%/%OS_VERSION%/%DISTRIBUTION%/%DISTRIBUTION_VERSION%/update.xml";
      };
      nativeMessagingHosts = [ pkgs.web-eid-app ];
      policies.ExtensionSettings = let
          moz = short: "https://addons.mozilla.org/firefox/downloads/latest/${short}/latest.xpi";
      in {
        # LibreWolf's bundled uBlock Origin.
        "uBlock0@raymondhill.net".private_browsing = true;
        "addon@darkreader.org" = {
          private_browsing = true;
          installation_mode = "force_installed";
          install_url = moz "darkreader";
          default_area = "navbar";
        };
        "{446900e4-71c2-419f-a6a7-df9c091e268b}" = {
          private_browsing = true;
          installation_mode = "force_installed";
          install_url = moz "bitwarden-password-manager";
          default_area = "navbar";
        };
        # IDs verified against Mozilla Add-ons; install signed releases from AMO.
        "{26b4f076-089c-4c69-8497-44b7e5c9faef}" = {
          private_browsing = true;
          installation_mode = "force_installed";
          install_url = moz "socialfocus";
        };
        # UnTrap moved the requested controls behind a paywall.
        "{2662ff67-b302-4363-95f3-b050218bd72c}".installation_mode = "blocked";
        "unplug@unplug-extension" = {
          private_browsing = true;
          installation_mode = "force_installed";
          install_url = moz "unplug";
        };
        "{cb31ec5d-c49a-4e5a-b240-16c767444f62}" = {
          private_browsing = true;
          installation_mode = "force_installed";
          install_url = moz "indie-wiki-buddy";
        };
        # RIA's official extension, linked from ID.ee's browser setup guide.
        "{e68418bc-f2b0-4459-a9ea-3e72b6751b07}" = {
          private_browsing = true;
          installation_mode = "force_installed";
          install_url = moz "web-eid-webextension";
        };
      };
      policies.Preferences."widget.disable-swipe-tracker" = {
        Value = true;
        Status = "locked";
      };
      # Allow only Web eID on Firefox's quarantined (sensitive) sites.
      policies.Preferences."extensions.quarantineIgnoredByUser.{e68418bc-f2b0-4459-a9ea-3e72b6751b07}" = {
        Value = true;
        Status = "locked";
      };
    };

    programs.yazi = {
      enable = true;
      enableZshIntegration = true;
      shellWrapperName = "y";
      extraPackages = [ pkgs.xdg-utils pkgs.wl-clipboard ];
      settings = {
        mgr = {
          ratio = [ 1 3 4 ];
          sort_by = "natural";
          sort_dir_first = true;
          show_hidden = true;
          show_symlink = true;
          linemode = "size";
          scrolloff = 5;
        };
        preview = {
          wrap = "yes";
          tab_size = 2;
          max_width = 1600;
          max_height = 1200;
        };
      };
      theme = {
        mgr = {
          cwd = { fg = "#89b4fa"; bold = true; };
          border_style = { fg = "#585b70"; };
          marker_copied = { fg = "#a6e3a1"; bg = "#a6e3a1"; };
          marker_cut = { fg = "#f38ba8"; bg = "#f38ba8"; };
          marker_selected = { fg = "#f9e2af"; bg = "#f9e2af"; };
        };
        mode = {
          normal_main = { fg = "#1e1e2e"; bg = "#89b4fa"; bold = true; };
          select_main = { fg = "#1e1e2e"; bg = "#a6e3a1"; bold = true; };
          unset_main = { fg = "#1e1e2e"; bg = "#f38ba8"; bold = true; };
        };
        status.overall = { fg = "#cdd6f4"; bg = "#1e1e2e"; };
      };
    };

    # Supply the icon glyphs used by Yazi and the shell prompt.
    fonts.fontconfig.enable = true;

    programs.vesktop = {
      enable = true;
      package = pkgs.callPackage ../../../packages/vesktop { };
      settings = {
        discordBranch = "stable";
        tray = true;
        minimizeToTray = true;
        autoStartMinimized = true;
        openLinksWithElectron = false;
        staticTitle = true;
        enableMenu = false;
        enableShadow = false;
        enableRoundedCorners = false;
        disableSmoothScroll = false;
        hardwareAcceleration = true;
        hardwareVideoAcceleration = true;
        arRPC = false;
        appBadge = true;
        enableTaskbarFlashing = false;
        disableMinSize = true;
        clickTrayToShowHide = true;
        nativeTitleBar = false;
        enableSplashScreen = false;
        splashTheming = false;
        splashPixelated = false;
        spellCheckLanguages = [ "en-US" ];
        transparencyOption = "none";
        webRTCIPHandlingPolicy = "default";
      };
      vencord = {
        # Discord changes independently of nixpkgs; keep Vencord compatible.
        useSystem = false;
        settings = {
          autoUpdate = true;
          autoUpdateNotification = false;
          useQuickCss = false;
          enabledThemes = [ ];
          # Official Midnight build; receives upstream Discord compatibility fixes.
          themeLinks = [
            "https://refact0r.github.io/midnight-discord/build/midnight.css"
          ];
          plugins = {
            BetterUploadButton.enabled = true;
            CopyFileContents.enabled = true;
            MemberCount.enabled = true;
            ReadAllNotificationsButton.enabled = true;
            NoTrack.enabled = true;
            NoF1.enabled = true;
            VolumeBooster.enabled = true;
            Translate.enabled = true;
            TenorGifSearch.enabled = true;
            ShowMeYourName.enabled = true;
            ShowHiddenThings.enabled = true;
            ShowHiddenChannels.enabled = true;
            ShikiCodeblocks.enabled = true;
            ServerInfo.enabled = true;
            FixYoutubeEmbeds.enabled = true;
            FixSpotifyEmbeds.enabled = true;
            ForceOwnerCrown.enabled = true;
            ExpressionCloner.enabled = true;
            FakeNitro.enabled = true;
          };
          cloud = {
            authenticated = false;
            settingsSync = false;
          };
        };
      };
    };

    # Vesktop replaces these symlinks with regular files whenever it runs, so a
    # one-shot backup name would collide on every later activation.
    home.file = lib.genAttrs [
      "${config.xdg.configHome}/vesktop/settings.json"
      "${config.xdg.configHome}/vesktop/settings/settings.json"
    ] (_: { force = true; }) // {
      # vscodiumSettings above writes it instead.
      ${codiumSettings}.enable = false;
    };

    # Wait for Noctalia's StatusNotifier tray before starting Vesktop hidden.
    systemd.user.services.vesktop = {
      Unit = {
        Description = "Vesktop in the system tray";
        # Explicitly follow the target too, avoiding its implicit Before ordering.
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStartPre = "${pkgs.coreutils}/bin/sleep 2";
        ExecStart = "${lib.getExe config.programs.vesktop.package} --start-minimized";
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    home.packages = with pkgs; [
      spotifyDesktop
      nautilus
      inkscape
      gimp
      loupe
      showtime
      decibels
      papers
      file-roller
      video-trimmer
      normcap
      seahorse
      bitwarden-cli
      bitwarden-desktop
      ente-auth
      libreoffice-fresh
      megacmd
      (symlinkJoin {
        name = "megasync-wayland";
        paths = [ megasync ];
        nativeBuildInputs = [ makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/megasync \
            --set QT_QPA_PLATFORM wayland \
            --set USE_MEGASYNC_AS_REGULAR_WINDOW 1
        '';
      })
      telegram-desktop
      nerd-fonts.symbols-only
      fd
      btop
      fastfetch
      tealdeer
      file
      tree
      dust
      lsof
      dnsutils
      pciutils
      usbutils
      zip
      p7zip
      poppler-utils
      qpdf
      ffmpeg
      imagemagick
      yt-dlp
      sqlite

      # Development
      gcc
      boost
      boost.dev
      gdb
      valgrind
      gnumake
      cmake
      ninja
      clang-tools
      nodejs
      (python3.withPackages (pythonPackages: [ pythonPackages.jupyter ]))
      uv
      ruff
      shellcheck
      shfmt
      gh
      lazygit
      hyperfine
      nixd
      nixfmt
      nix-output-monitor
    ];
  };
}
