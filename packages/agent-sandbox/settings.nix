# Pi's settings for the sandboxes.
{
  # Models get worse, and Avalon slower, long before the context is full.
  compaction.modelOverrides = {
    "avalon/nemochonk".reserveTokens = 65536;
    "avalon/nemochonk-images".reserveTokens = 65536;
  };
}
