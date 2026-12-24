{ inputs, ... }:

{
  flake.homeModules.karl-ai =
    { config, pkgs, ... }:
    let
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
      ];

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
