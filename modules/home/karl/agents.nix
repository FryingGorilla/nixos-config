{ inputs, ... }:

{
  # Claude Code, Pi and local models that load on demand. Codex stays in ai.nix.
  flake.homeModules.karl-agents =
    { config, lib, pkgs, ... }:
    let
      system = pkgs.stdenv.hostPlatform.system;
      agents = inputs.llm-agents.packages.${system};
      # Taken from llm-agents' nixpkgs rather than pkgs: the 26.05 build is too
      # old for Flint, and rocmSupport = true would force a local ROCm build.
      llama = inputs.llm-agents.inputs.nixpkgs.legacyPackages.${system}.llama-cpp-vulkan;
      port = 10532; # 8080 is the default of too many other programs
      # Both models fill the RX 6800, so the router keeps one loaded at a time.
      # Measured in December 2026 with llama.cpp 1.1.1:
      # - Vulkan generates about 1.5x faster than ROCm; ROCm only reads prompts
      #   faster. The desktop's own VRAM use still fits beside these settings.
      # - Explicit full offload beats --fit, which moves layers to the CPU
      #   (98 against 66 tokens/s for Flint).
      # - ngram-mod speculation speeds up rewriting existing text (160 tokens/s).
      # - 16 threads is far slower than 6 whenever the CPU does any work.
      presets = pkgs.writeText "llama-presets.ini" (lib.generators.toINI { } {
        "*" = {
          n-gpu-layers = 99;
          threads = 6;
          parallel = 1;
          flash-attn = "on";
          cache-type-k = "q8_0";
          cache-type-v = "q8_0";
          spec-type = "ngram-mod";
          load-mode = "dio"; # a cold start takes 10 s, against 18 with mmap
          sleep-idle-seconds = 600; # frees the VRAM; the next request reloads
          dedup-cache-models = true;
        };
        # Coding agent. It always thinks and explores, so it is unsuitable for ??.
        flint = {
          hf-repo = "unsloth/flint-v1.1-GGUF:UD-IQ3_XXS";
          ctx-size = contextSizes.flint;
          temp = 1;
          top-p = 0.95;
          top-k = 20;
          min-p = 0;
        };
        # Quick answers, used by ??. "IT" is how llama.cpp labels this Q4_0 file.
        gemma = {
          hf-repo = "google/gemma-4-26B-A4B-it-qat-q4_0-gguf:IT";
          mmproj-auto = false;
          ctx-size = contextSizes.gemma;
        };
      });
      contextSizes = { flint = 65536; gemma = 32768; };
    in
    {
      home.packages = [
        agents.claude-code
        agents.pi
        llama
        (pkgs.callPackage ../../../packages/ask { localUrl = "http://127.0.0.1:${toString port}"; })
        pkgs.nodejs # required by the Codex plugin for Claude Code
        pkgs.wl-clipboard # lets Claude Code paste images
      ];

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
        providers.local = {
          baseUrl = "http://127.0.0.1:${toString port}/v1";
          api = "openai-completions";
          apiKey = "local";
          models = lib.mapAttrsToList (id: contextWindow: {
            inherit id contextWindow;
            maxTokens = 16384;
            reasoning = true;
          }) contextSizes;
        };
      };

      # Lets ?? load its model from spare RAM in 3 s instead of from disk. The
      # kernel drops these pages first when anything else needs the memory.
      systemd.user.services.llama-preload = {
        Unit = {
          Description = "Read the ?? model into the page cache";
          ConditionPathExists = "/dev/kfd";
          After = [ "graphical-session.target" ];
        };
        Service = {
          Type = "oneshot";
          ExecStart = pkgs.writeShellScript "llama-preload" ''
            ${pkgs.coreutils}/bin/cat ~/.local/share/llama.cpp/models--google--gemma-4-26B-A4B-*/snapshots/*/*.gguf > /dev/null
          '';
          CPUSchedulingPolicy = "idle";
          IOSchedulingClass = "idle";
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };

      # Runs from login, so that any program can use the API without setup. Until
      # a request arrives it holds no model: about 50 MB of RAM and no VRAM.
      systemd.user.services.llama = {
        Unit = {
          Description = "llama.cpp server (Vulkan)";
          # The laptop has no GPU that could run these models.
          ConditionPathExists = "/dev/kfd";
        };
        Service = {
          # ~/.cache is on the RAM-backed root; ~/.local/share is persisted.
          Environment = [ "LLAMA_CACHE=%h/.local/share/llama.cpp" ];
          ExecStart = lib.concatStringsSep " " [
            "${llama}/bin/llama-server"
            "--models-preset ${presets}"
            "--models-max 1"
            "--host 127.0.0.1 --port ${toString port}"
          ];
          Restart = "on-failure";
          RestartSec = 10;
        };
        Install.WantedBy = [ "default.target" ];
      };
    };
}
