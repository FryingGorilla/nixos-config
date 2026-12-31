# Pi's model list for the sandboxes, with the address at which they see this PC.
host: {
  providers.avalon = {
    baseUrl = "http://${host}:8090/v1";
    api = "openai-completions";
    apiKey = "none";
    # The same model twice, as only `nemochonk --images` can look at pictures. The
    # server answers to any name; avalon-model finds out which one fits.
    models = map (model: model // {
      reasoning = true;
      contextWindow = 131072;
      maxTokens = 32768;
      # NemoChonk's chat template fails on any other level.
      thinkingLevelMap = { off = null; minimal = null; low = "low"; medium = null; high = "high"; xhigh = null; max = "max"; };
      compat = { supportsReasoningEffort = true; supportsDeveloperRole = false; thinkingFormat = "openai"; };
    }) [
      { id = "nemochonk"; name = "NemoChonk"; }
      { id = "nemochonk-images"; name = "NemoChonk with images"; input = [ "text" "image" ]; }
    ];
  };
}
