{ llama-cpp-vulkan }:

# Loads Glimmer in 1.4 s instead of 2.5 s; see the patch. If an update of llm-agents
# brings a llama.cpp that it no longer applies to, set fastLoad to false in
# modules/home/karl/ai.nix: models then load as they would without it.
llama-cpp-vulkan.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [ ./parallel-load.patch ];
})
