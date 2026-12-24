# Shortens text to about LIMIT characters, keeping the blocks of lines that best
# match the words in WORDS, in their original order. Without any match it keeps
# the start and the end. Input that already fits is printed unchanged.
{ line[NR] = $0; size += length($0) + 1 }
END {
  limit = ENVIRON["LIMIT"]
  if (size <= limit) { for (i = 1; i <= NR; i++) print line[i]; exit }
  n = split(tolower(ENVIRON["WORDS"]), raw, /[^a-z0-9_-]+/)
  for (i = 1; i <= n; i++) if (length(raw[i]) > 2) words[raw[i]]
  # Blocks end at blank lines, but are capped so that logs are divided too.
  blocks = 1; count = 0
  for (i = 1; i <= NR; i++) {
    if (count >= 25 || (line[i] ~ /^[ \t]*$/ && count > 3)) { blocks++; count = 0 }
    text[blocks] = text[blocks] substr(line[i], 1, 1000) "\n"; count++
  }
  for (b = 1; b <= blocks; b++) {
    lower = tolower(text[b])
    for (w in words) if (index(lower, w)) { has[b, w]; found[w]++ }
  }
  # Words that occur in few blocks count for more.
  for (b = 1; b <= blocks; b++)
    for (w in words) if ((b, w) in has) score[b] += log(1 + blocks / found[w])
  while (used < limit) {
    best = 0
    for (b = 1; b <= blocks; b++)
      if (!(b in keep) && score[b] > 0 && (!best || score[b] > score[best])) best = b
    if (!best || used + length(text[best]) > limit) break
    keep[best]; used += length(text[best])
  }
  if (!used)
    for (b = 1; b <= blocks && used < limit / 2; b++) { keep[b]; used += length(text[b]) }
  for (b = blocks; b > 0 && used + length(text[b]) < limit && !(b in keep); b--) {
    keep[b]; used += length(text[b])
  }
  for (b = 1; b <= blocks; b++) {
    if (b in keep) { if (b > last + 1) print "[...]"; printf "%s", text[b]; last = b }
  }
}
