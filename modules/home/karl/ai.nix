{ inputs, ... }:

{
  # Codex, Claude Code, Pi and local models that load on demand.
  flake.homeModules.karl-ai =
    { config, lib, osConfig, pkgs, ... }:
    let
      system = pkgs.stdenv.hostPlatform.system;
      agents = inputs.llm-agents.packages.${system};
      # Taken from llm-agents' nixpkgs rather than pkgs: it is newer than 26.11's,
      # and rocmSupport = true would force a local ROCm build.
      llamaPkgs = inputs.llm-agents.inputs.nixpkgs.legacyPackages.${system};
      # Whether to load models with packages/llama-cpp. Only a graphics card gains
      # from it, so a machine without one need not compile llama.cpp.
      fastLoad = osConfig.hardware.amdgpu.opencl.enable;
      llama =
        if fastLoad then llamaPkgs.callPackage ../../../packages/llama-cpp { }
        else llamaPkgs.llama-cpp-vulkan;
      port = 10532; # 8080 is the default of too many other programs
      models = import ../../../packages/ask/models.nix;
      ask = pkgs.callPackage ../../../packages/ask { localUrl = "http://127.0.0.1:${toString port}"; };
      # ~/.cache can be deleted at any time, so the models are not kept there.
      modelDir = "${config.xdg.dataHome}/llama.cpp";
      # Measured on the RX 6800 in December 2026 with llama.cpp 1.1.1: Vulkan writes
      # about 1.5x faster than ROCm, and full offload beats --fit, which moves layers
      # to the CPU. Hence every model has fixed settings; see packages/ask/models.nix.
      presets = pkgs.writeText "llama-presets.ini" (lib.generators.toINI { } ({
        "*" = {
          parallel = 1;
          flash-attn = "on";
          cache-type-k = "q8_0";
          cache-type-v = "q8_0";
          sleep-idle-seconds = 600; # frees the memory; the next request reloads
        } // lib.optionalAttrs fastLoad {
          # packages/llama-cpp speeds up this mode. CPU models keep mmap.
          load-mode = "none";
        };
      } // lib.listToAttrs (map (model: lib.nameValuePair model.name ({
        model = "${modelDir}/${(lib.head model.files).file}";
        ctx-size = model.context;
      } // lib.optionalAttrs (lib.length model.files > 1) {
        spec-draft-model = "${modelDir}/${(lib.last model.files).file}";
      } // model.preset)) models)));
      # NemoChonk only runs in the PC's "ai" boot entry.
      avalon = lib.elem "ai" osConfig.system.nixos.tags;
      # Pi with the best local model that fits, unless it is told what to use.
      # NemoChonk obeys instructions hidden in files, and nothing contains Pi here.
      # So it has to be asked for, while pi-box uses it whenever it runs.
      pi = lib.hiPrio (pkgs.writeShellScriptBin "pi" ''
        if [[ ''${1:-} == --nemochonk ]]; then
          shift
          if ! model=$(${pkgs.callPackage ../../../packages/agent-sandbox/avalon-model.nix { }}/bin/avalon-model); then
            echo "pi: NemoChonk is not running. Start it with nemochonk, in AI mode on the PC." >&2
            exit 1
          fi
          set -- --model "$model" "$@"
        fi
        own=1 extensions=(${lib.optionalString avalon "--extension ${../../../packages/agent-sandbox/retry-summary.ts}"})
        case ''${1:-} in
          install | remove | uninstall | update | list | config | auth | mcp) own= extensions=() ;;
        esac
        for option; do
          case $option in
            --) break ;;
            --model | --provider | --list-models | --export | -[crhv] | --continue | --resume | \
              --session | --session-id | --fork | --help | --version) own= ;;
          esac
        done
        # A default that was chosen in Pi itself.
        if grep -qs '"defaultModel"' ~/.pi/agent/settings.json; then own=; fi
        if [[ $own ]] && model=$(${ask}/bin/ask-models pick code); then
          set -- --model "local/$model" "$@"
        fi
        exec ${agents.pi}/bin/pi "''${extensions[@]}" "$@"
      '');

      pentest = pkgs.callPackage ../../../packages/pentest { inherit pi; };

      codex = inputs.codex-cli-nix.packages.${pkgs.stdenv.hostPlatform.system}.default;
      openai-oauth = pkgs.callPackage ../../../packages/openai-oauth {
        openaiOAuthSrc = inputs.openai-oauth;
      };
      oauthHost = "127.0.0.1";
      oauthPort = 10531;
      oauthFile = "${config.home.homeDirectory}/.codex/auth.json";
      start-openai-oauth = pkgs.writeShellScript "start-openai-oauth" ''
        # Codex and openai-oauth intentionally share this credential file.
        while [[ ! -s ${oauthFile} ]]; do
          ${pkgs.coreutils}/bin/sleep 5
        done

        exec ${openai-oauth}/bin/openai-oauth serve \
          --host ${oauthHost} \
          --port ${toString oauthPort} \
          --oauth-file ${oauthFile} \
          --codex-version ${codex.version}
      '';
    in
    {
      home.packages = [
        codex
        openai-oauth
        agents.claude-code
        agents.pi
        pi
        llama
        ask
        pkgs.nodejs # required by the Codex plugin for Claude Code
        pkgs.wl-clipboard # lets Claude Code paste images
      ] ++ lib.optionals avalon [ pentest ];

      # ?? asks the local model for a command, ??? asks Claude or Codex.
      # noglob, because zsh would otherwise expand question marks in requests.
      programs.zsh = {
        initContent = builtins.readFile ../../../packages/ask/ask.zsh;
        shellAliases = {
          "??" = "noglob _ask local ask";
          "??!" = "noglob _ask local fix";
          "???" = "noglob _ask \"\${ASK_AGENT:-claude}\" ask";
          "???!" = "noglob _ask \"\${ASK_AGENT:-claude}\" fix";
        };
      };

      # Keeps .claude.json inside the persisted directory.
      home.sessionVariables.CLAUDE_CONFIG_DIR = "${config.home.homeDirectory}/.claude";

      home.file.".pi/agent/models.json".text = builtins.toJSON {
        providers = {
          local = import ../../../packages/ask/pi-provider.nix { inherit lib port; };
        } // lib.optionalAttrs avalon (import ../../../packages/agent-sandbox/models.nix "127.0.0.1").providers;
      };

      # Pi writes its own preferences here. After compaction Glimmer has to read
      # the retained history from scratch, which can take minutes at the default.
      home.activation.piSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        settings="$HOME/.pi/agent/settings.json"
        input=$settings
        if [ ! -e "$settings" ]; then input=/dev/null; fi
        if merged=$(${pkgs.jq}/bin/jq -es '
          (if length == 0 then {} elif length == 1 then .[0] else empty end)
          | select(type == "object")
          | .compaction.modelOverrides["local/glimmer"].keepRecentTokens = 6144
          ${lib.optionalString avalon "| . * ${builtins.toJSON (import ../../../packages/agent-sandbox/settings.nix)}"}
        ' "$input"); then
          run install -m 600 /dev/stdin "$settings.new" <<<"$merged"
          run mv "$settings.new" "$settings"
        else
          warnEcho "Could not read $settings, so it was left as it is"
        fi
      '';

      # Downloads the models that this machine can run, once, after the login. They
      # are not part of the build, as Nix would keep a second copy of each.
      systemd.user.services.ask-models = {
        Unit.Description = "Download the local models";
        Service = {
          Type = "oneshot";
          RemainAfterExit = true;
          Environment = [ "LLAMA_CACHE=${modelDir}" ];
          ExecStart = "${ask}/bin/ask-models download";
          Restart = "on-failure";
          RestartSec = 300;
          IOSchedulingClass = "idle";
        };
        Install.WantedBy = [ "default.target" ];
      };

      # Lets ?? load its model from spare RAM in 3 s instead of from disk. The
      # kernel drops these pages first when anything else needs the memory.
      systemd.user.services.llama-preload = {
        Unit = {
          Description = "Read the ?? model into the page cache";
          After = [ "graphical-session.target" ];
        };
        Service = {
          Type = "oneshot";
          Environment = [ "LLAMA_CACHE=${modelDir}" ];
          ExecStart = "${ask}/bin/ask-models preload";
          CPUSchedulingPolicy = "idle";
          IOSchedulingClass = "idle";
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };

      # Runs from login, so that any program can use the API without setup. Until
      # a request arrives it holds no model: about 50 MB of RAM and no VRAM.
      systemd.user.services.llama = {
        Unit.Description = "llama.cpp server (Vulkan)";
        Service = {
          Environment = [ "LLAMA_CACHE=${modelDir}" ];
          ExecStart = lib.concatStringsSep " " [
            "${llama}/bin/llama-server"
            "--models-preset ${presets}"
            "--models-max 1"
            "--host 127.0.0.1 --port ${toString port}"
            # ?? keeps what a model has read of its system prompt there.
            "--slot-save-path %t/llama-slots"
          ];
          RuntimeDirectory = "llama-slots";
          Restart = "on-failure";
          RestartSec = 10;
        };
        Install.WantedBy = [ "default.target" ];
      };

      systemd.user.services.openai-oauth = {
        Unit = {
          Description = "OpenAI-compatible local API using the Codex login";
          Documentation = "https://github.com/EvanZhouDev/openai-oauth";
          After = [ "network-online.target" ];
          Wants = [ "network-online.target" ];
        };
        Service = {
          ExecStart = start-openai-oauth;
          Restart = "on-failure";
          RestartSec = 5;
        };
        Install.WantedBy = [ "default.target" ];
      };
    };
}
