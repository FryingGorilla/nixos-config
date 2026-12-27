# Pi's settings for the sandboxes.
{
  # Models get worse, and Avalon slower, long before the context is full.
  compaction.modelOverrides."avalon/local".reserveTokens = 65536;
}
