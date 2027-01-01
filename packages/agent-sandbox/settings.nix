# Pi's settings for the sandboxes.
{
  # NemoChonk often reads 15,000 to 30,000 tokens in one step, and about 35,000 stay
  # after a summary. With half of the context it summarised after every second step.
  # The reserve still has room for such a step, or for the longest answer.
  compaction.modelOverrides = {
    "avalon/nemochonk".reserveTokens = 32768;
    "avalon/nemochonk-images".reserveTokens = 32768;
  };
}
