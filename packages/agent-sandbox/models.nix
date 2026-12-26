# Pi's model list for the sandboxes, with the address at which they see this PC.
host: {
  providers.avalon = {
    baseUrl = "http://${host}:8090/v1";
    api = "openai-completions";
    apiKey = "none";
    models = [{
      id = "local";
      name = "Avalon";
      reasoning = true;
      contextWindow = 131072;
      maxTokens = 32768;
      # NemoChonk's chat template fails on any other level.
      thinkingLevelMap = { off = null; minimal = null; low = "low"; medium = null; high = "high"; xhigh = null; max = "max"; };
      compat = { supportsReasoningEffort = true; supportsDeveloperRole = false; thinkingFormat = "openai"; };
    }];
  };
}
