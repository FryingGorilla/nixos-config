# Pi's entry for the local models that can write code, as seen from this machine.
# pi-box forwards the same address into its network.
{ lib, port }:

{
  baseUrl = "http://127.0.0.1:${toString port}/v1";
  api = "openai-completions";
  apiKey = "local";
  models = map (model: {
    id = model.name;
    contextWindow = model.context;
    maxTokens = 16384;
    reasoning = true;
  } // model.pi or { }) (lib.filter (model: model.code) (import ./models.nix));
}
