{ inputs, ... }:

{
  # Claude Code, Pi and an on-demand local model. Codex stays in ai.nix.
  flake.homeModules.karl-agents =
    { config, lib, pkgs, ... }:
    let
      system = pkgs.stdenv.hostPlatform.system;
      agents = inputs.llm-agents.packages.${system};
      # Taken from llm-agents' nixpkgs rather than pkgs: the 26.05 build is too
      # old for Flint, and rocmSupport = true would force a local ROCm build.
      llama = inputs.llm-agents.inputs.nixpkgs.legacyPackages.${system}.llama-cpp-vulkan;
      port = 8080;
      contextSize = 65536;
    in
    {
      home.packages = [
        agents.claude-code
        agents.pi
        llama
        pkgs.nodejs # required by the Codex plugin for Claude Code
      ];

      # Keeps .claude.json inside the persisted directory.
      home.sessionVariables.CLAUDE_CONFIG_DIR = "${config.home.homeDirectory}/.claude";

      home.file.".pi/agent/models.json".text = builtins.toJSON {
        providers.local = {
          baseUrl = "http://127.0.0.1:${toString port}/v1";
          api = "openai-completions";
          apiKey = "local";
          models = [
            {
              id = "flint";
              contextWindow = contextSize;
              maxTokens = 16384;
            }
          ];
        };
      };

      # Not started at login, so the VRAM stays free until you want it:
      #   systemctl --user start llama
      systemd.user.services.llama = {
        Unit.Description = "llama.cpp server (Vulkan)";
        Service = {
          # ~/.cache is on the RAM-backed root; ~/.local/share is persisted.
          Environment = [
            "LLAMA_CACHE=%h/.local/share/llama.cpp"
            "HF_HOME=%h/.local/share/huggingface"
          ];
          # GPU layers are left unset so llama.cpp's --fit picks the split.
          ExecStart = lib.concatStringsSep " " [
            "${llama}/bin/llama-server"
            "-hf unsloth/flint-v1.1-GGUF:UD-IQ3_XXS"
            "--alias flint"
            "--host 127.0.0.1 --port ${toString port}"
            "-c ${toString contextSize} -np 1"
            "-fa on -ctk q8_0 -ctv q8_0"
            "--temp 1 --top-p 0.95 --top-k 20 --min-p 0"
          ];
          Restart = "on-failure";
          RestartSec = 10;
        };
      };
    };
}
