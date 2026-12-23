# Turns a request into a zsh command: ?? uses the local model, ??? an agent.
# Prints either a command, or an answer whose lines all start with "# ".
#
# ASK_BACKEND is local, claude or codex. ASK_MODEL and ASK_EFFORT override the
# defaults of claude and codex. ASK_HISTORY and ASK_STATUS are optional context.
# If this machine cannot run the local model, ASK_AGENT (or claude) answers.
backend=${ASK_BACKEND:-local}
request=$*
url=${ASK_URL:-http://127.0.0.1:8080}

start_local() {
  curl -sf -m 1 "$url/health" >/dev/null && return
  # The service has a condition that skips machines without a suitable GPU.
  systemctl --user start llama 2>/dev/null || return 1
  for _ in {1..60}; do
    systemctl --user is-active -q llama || return 1
    curl -sf -m 1 "$url/health" >/dev/null && return
    sleep 0.25
  done
  return 1
}

if [[ $backend == local ]] && ! start_local; then
  backend=${ASK_AGENT:-claude}
  echo "ask: no local model, asking $backend" >&2
fi
# Commands can contain secrets, so cloud backends only get the last one.
if [[ $backend != local ]]; then ASK_HISTORY=$(tail -n 1 <<<"${ASK_HISTORY:-}"); fi

# The local context window is much smaller.
limit=200000
if [[ $backend == local ]]; then limit=12000; fi
piped=
if [[ -p /dev/stdin || -f /dev/stdin ]]; then piped=$(head -c "$limit" | tr -d '\0'); fi
if [[ -z $request && -z $piped ]]; then
  request="The last command in the history failed. Give the corrected command."
fi

prompt() {
  local files branch f
  shopt -s nullglob dotglob
  files=(*)
  printf 'Directory: %s\nFiles (%d):' "$PWD" "${#files[@]}"
  for f in "${files[@]:0:40}"; do
    if [[ -d $f ]]; then printf ' %q/' "$f"; else printf ' %q' "$f"; fi
  done
  echo
  if branch=$(git branch --show-current 2>/dev/null); then
    printf 'Git branch: %s. Changes:\n' "${branch:-detached}"
    git status --short 2>/dev/null | head -n 15 || true
  fi
  if [[ -n ${ASK_HISTORY:-} ]]; then
    printf 'Recent commands, oldest first (last exit status %s):\n%s\n' \
      "${ASK_STATUS:-unknown}" "$ASK_HISTORY"
  fi
  if [[ -n $piped ]]; then printf 'Piped input:\n%s\n' "$piped"; fi
  printf '\nRequest: %s' "$request"
}

system="You turn requests into one zsh command line for NixOS. Output only the
command: no Markdown, no explanation, no placeholders. Act on the current
directory with relative paths, and quote file names safely. 'Files' means regular
files in all subdirectories unless the request says otherwise. Prefer read-only
commands unless the request asks for a change, and never add sudo unless root is
required. Do not use xargs without -0. For a package that is not installed use:
nix shell nixpkgs#NAME -c COMMAND. Available: rg fd jq eza bat git curl python3
systemctl journalctl ss ip nix docker ffmpeg. User services need --user.
Permanent packages belong in ~/.config/nixos, applied with the 'rebuild' alias.
If the request is a question that no command answers, reply in at most four short
lines that each start with '# '."
agent_extra="
You get the harder requests. Read files first when their contents matter. You
cannot run or change anything: the user reviews your output and runs it. Use a
multi-line script if one line would be hard to read, and up to twelve '# ' lines
for an answer."

ask_local() {
  jq -n --arg s "$system" --arg p "$(prompt)" '{
    model: "gemma", max_tokens: 400, temperature: 0,
    messages: [{role: "system", content: $s}, {role: "user", content: $p}],
    chat_template_kwargs: {enable_thinking: false}
  }' |
    curl -sf -m 60 "$url/v1/chat/completions" -H 'Content-Type: application/json' -d @- |
    jq -er '.choices[0].message.content'
}

# Prompts go through stdin, as piped input can exceed the argument size limit.
ask_claude() {
  prompt | claude --print --model "${ASK_MODEL:-claude-sonnet-5-6}" \
    --effort "${ASK_EFFORT:-high}" --system-prompt "$system$agent_extra" \
    --tools Read,Grep,Glob --strict-mcp-config --no-session-persistence
}

ask_codex() {
  local options=(-c "model_reasoning_effort=${ASK_EFFORT:-high}")
  # Otherwise Codex uses the model from its own config.
  if [[ -n ${ASK_MODEL:-} ]]; then options+=(--model "$ASK_MODEL"); fi
  { printf '%s\n\n' "$system$agent_extra"; prompt; } |
    codex exec "${options[@]}" --sandbox read-only --skip-git-repo-check -
}

case $backend in
  local | claude | codex) "ask_$backend" | sed -e '/^```/d' -e '/./,$!d' ;;
  *) echo "ask: unknown ASK_BACKEND '$backend'" >&2; exit 2 ;;
esac
