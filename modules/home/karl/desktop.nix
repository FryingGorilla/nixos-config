{ inputs, ... }:

let
  lockscreenPosition = { x, y }: {
    cx = x;
    cy = y;
    placement_width = 1.0;
    placement_height = 1.0;
  };
in
{
  flake.homeModules.karl-desktop = { config, lib, pkgs, ... }: {
    home.activation.createScreenshotDirectory = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${pkgs.coreutils}/bin/mkdir -p "${config.home.homeDirectory}/Media/Pictures/Screenshots"
    '';

    # GUI overrides win over config.toml. Correct only login-box media settings,
    # retaining the user's other widget positions and runtime preferences.
    home.activation.noctaliaLockscreenPrivacy = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${pkgs.python3.withPackages (ps: [ ps.tomlkit ])}/bin/python3 - <<'PY'
      import os
      from pathlib import Path
      import tempfile
      import tomlkit

      path = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "noctalia/settings.toml"
      if path.exists():
          original = path.read_text()
          document = tomlkit.parse(original)
          for widget in document.get("lockscreen_widgets", {}).get("widget", {}).values():
              if widget.get("type") == "login_box":
                  widget.setdefault("settings", {})["show_media"] = False
          updated = tomlkit.dumps(document)
          if updated != original:
              with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as f:
                  f.write(updated)
                  temporary = Path(f.name)
              try:
                  temporary.chmod(path.stat().st_mode & 0o777)
                  temporary.replace(path)
              finally:
                  temporary.unlink(missing_ok=True)
      PY
    '';

    xdg.mimeApps = {
      enable = true;
      defaultApplications =
        let
          open = app: types: lib.genAttrs types (_: [ "${app}.desktop" ]);
        in
        open "org.gnome.Loupe" [
          "image/jpeg" "image/png" "image/webp" "image/gif" "image/avif" "image/heic" "image/jxl"
          "image/svg+xml" "image/bmp" "image/tiff" "image/vnd.microsoft.icon"
        ]
        // open "org.gnome.Showtime" [
          "video/mp4" "video/webm" "video/x-matroska" "video/quicktime" "video/x-msvideo"
          "video/mpeg" "video/ogg" "video/mp2t" "video/x-flv" "video/x-ms-wmv" "video/3gpp"
        ]
        // open "org.gnome.Decibels" [
          "audio/mpeg" "audio/mp4" "audio/aac" "audio/flac" "audio/ogg" "audio/opus"
          "audio/x-vorbis+ogg" "audio/x-opus+ogg" "audio/x-wav" "audio/vnd.wave" "audio/x-flac+ogg"
        ]
        // open "org.gnome.Papers" [ "application/pdf" "image/vnd.djvu" "application/vnd.comicbook+zip" ]
        // open "org.gnome.FileRoller" [
          "application/zip" "application/gzip" "application/zstd" "application/x-tar"
          "application/x-7z-compressed" "application/vnd.rar" "application/x-xz"
          "application/x-compressed-tar" "application/x-xz-compressed-tar"
          "application/x-bzip2-compressed-tar" "application/x-zstd-compressed-tar"
          "application/java-archive"
        ]
        // open "codium" [
          "text/plain" "text/markdown" "text/css" "text/csv" "text/x-log" "text/x-python"
          "text/x-csrc" "text/x-chdr" "text/x-c++src" "text/x-c++hdr" "text/x-java"
          "text/x-cmake" "text/x-makefile" "text/x-patch" "text/rust" "text/x-go"
          "text/javascript" "application/x-shellscript" "application/json"
          "application/x-ipynb+json" "application/toml" "application/yaml" "application/xml"
          "application/sql"
        ]
        // open "librewolf" [
          "text/html" "application/xhtml+xml" "x-scheme-handler/http" "x-scheme-handler/https"
        ]
        // open "writer" [
          "application/msword" "application/rtf" "application/vnd.oasis.opendocument.text"
          "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        ]
        // open "calc" [
          "application/vnd.ms-excel" "application/vnd.oasis.opendocument.spreadsheet"
          "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        ]
        // open "impress" [
          "application/vnd.ms-powerpoint" "application/vnd.oasis.opendocument.presentation"
          "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        ]
        // open "ee.ria.qdigidoc4" [
          "application/vnd.etsi.asic-e+zip" "application/vnd.etsi.asic-s+zip"
          "application/x-ddoc" "application/x-cdoc" "application/x-cdoc2"
        ]
        // open "org.gnome.Nautilus" [ "inode/directory" ];
    };
    xdg.userDirs = {
      enable = true;
      createDirectories = true;
      # Only Media, Documents and Downloads survive a restart.
      pictures = "${config.home.homeDirectory}/Media/Pictures";
      music = "${config.home.homeDirectory}/Media/Audio";
      videos = "${config.home.homeDirectory}/Media/Videos";
      desktop = null;
      publicShare = null;
      templates = null;
    };
    programs.kitty = {
      enable = true;
      settings = {
        confirm_os_window_close = 0;
        # Lets ??! read the last command's output. Only programs of this user can
        # reach the socket; escape codes, for example over SSH, stay powerless.
        allow_remote_control = "socket-only";
        listen_on = "unix:\${XDG_RUNTIME_DIR}/kitty";
      };
      # Prompt themes put a zero-width space after icons. Without this, kitty looks
      # for one font with both and can pick one that draws the icon as a box.
      extraConfig = "symbol_map U+E000-U+E09F,U+E0D8-U+F8FF,U+F0000-U+F1AF0 Symbols Nerd Font Mono";
    };

    gtk.enable = true;
    home.pointerCursor = {
      enable = true;
      package = pkgs.bibata-cursors;
      name = "Bibata-Modern-Classic";
      size = 24;
      gtk.enable = true;
      x11.enable = true;
    };

    programs.noctalia = {
      enable = true;
      package = inputs.noctalia.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ./noctalia-clipboard-expiry.patch ];
      });
      settings = {
        location.auto_locate = true;
        weather.enabled = true;
        backdrop.enabled = true;
        theme = {
          mode = "dark";
          source = "builtin";
          builtin = "Rosé Pine";
        };
        bar.default = {
          widget_spacing = 16;
          start = [ "tray" "notifications" "workspaces" ];
          center = [ "clock" ];
          end = [
            "clipboard"
            "network"
            "bluetooth"
            "volume"
            "brightness"
            "battery"
            "session"
          ];
        };
        lockscreen_widgets = {
          enabled = true;
          schema_version = 2;
          widget_order = [
            "lockscreen-login-box@eDP-1"
            "lockscreen-login-box@DP-2"
            "lockscreen-widget-0000000000000001"
          ];
          grid = {
            cell_size = 16;
            major_interval = 4;
            visible = true;
          };
          widget = let
            loginBox = output: lockscreenPosition {
              x = 0.5;
              y = 35.0 / 48.0;
            } // {
              box_height = 128.0;
              box_width = 810.0;
              inherit output;
              rotation = 0.0;
              type = "login_box";
              settings = {
                background_color = "surface_variant";
                background_opacity = 0.88;
                background_radius = 12.0;
                center_password_text = false;
                input_opacity = 1.0;
                input_radius = 6.0;
                layout = "regular";
                show_caps_lock = true;
                show_keyboard_layout = true;
                show_login_button = true;
                show_media = false;
                show_session_buttons = true;
                show_unlock_hint = true;
                show_weather = true;
              };
            };
          in {
            "lockscreen-login-box@eDP-1" = loginBox "eDP-1";
            "lockscreen-login-box@DP-2" = loginBox "DP-2";
            lockscreen-widget-0000000000000001 = lockscreenPosition {
              x = 0.5;
              y = 5.0 / 12.0;
            } // {
              box_height = 128.0;
              box_width = 256.0;
              rotation = 0.0;
              type = "clock";
              settings = {
                center_text = true;
                clock_style = "digital";
                color = "primary";
                format = "{:%H:%M}";
              };
            };
          };
        };
        shell = {
          polkit_agent = true;
          setup_wizard_enabled = false;
        };
        wallpaper = {
          enabled = true;
          default.path = "${../../../assets/wallpapers/triangular.png}";
        };
      };
      # niri starts it. As a service, a restart would also close every app that
      # was opened from its launcher.
    };

    xdg.configFile."niri/config.kdl".source =
      pkgs.runCommand "niri-config-checked"
        { nativeBuildInputs = [ pkgs.niri ]; }
        ''
          niri validate --config ${./niri-config.kdl}
          cp ${./niri-config.kdl} $out
        '';
  };
}
