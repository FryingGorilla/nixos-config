# Prints what the previous command wrote to the terminal, by finding it between
# the last two prompts in kitty's scrollback. Asking kitty for the last output
# directly would return an older one if the command printed nothing.
_ask_last_output() {
  local command=$1 text
  local -a lines
  [[ -n $KITTY_LISTEN_ON ]] || return
  text=$(kitten @ get-text --match id:$KITTY_WINDOW_ID --extent all 2>/dev/null) || return
  lines=("${(@f)text}")
  local -i end=${lines[(I)*\?\?*]}
  (( end > 1 )) || return
  lines=("${(@)lines[1,end-1]}")
  local -i start=${lines[(I)*${(b)command}*]}
  (( start )) && print -r -- "${(F)lines[start+1,-1]}"
}

# _ask BACKEND MODE [REQUEST...] runs ask and puts the command on the next prompt,
# so that it can be edited and only runs after Enter. Answers are printed instead.
# MODE fix, or no request at all, is about the previous command and its output.
_ask() {
  local last_status=$? backend=$1 mode=$2 reply output=
  shift 2
  local history=$(fc -ln -8 2>/dev/null)
  [[ $# -eq 0 && -t 0 ]] && mode=fix
  if [[ $mode == fix ]]; then
    output=$(_ask_last_output "${$(fc -ln -1)%%$'\n'*}")
    # A single environment variable cannot hold more than 128 KiB.
    output=${output[-30000,-1]}
    [[ -n $output ]] || print -u2 "ask: no output found, using only the command itself"
  fi
  reply=$(ASK_BACKEND=$backend ASK_STATUS=$last_status ASK_HISTORY=$history \
    ASK_FIX=${(M)mode:#fix} ASK_OUTPUT=$output COLUMNS=$COLUMNS command ask "$@") || return
  if [[ -z $reply ]]; then
    print -u2 "ask: empty answer"
    return 1
  elif [[ -z ${(M)${(f)reply}:#[^#]*} || ! -t 1 ]]; then
    print -r -- "$reply"
  else
    print -rz -- "$reply"
  fi
}

# Prepares the local model as soon as a line contains ??, while the request is being
# typed. Runs at most once per line, and not for ???.
_ask_warm() {
  setopt local_options extended_glob
  [[ -z $_ask_warmed && $BUFFER == (|*\|[[:space:]]#)'??'[[:space:]!]* ]] || return 0
  _ask_warmed=1
  (ASK_WARM=1 ASK_HISTORY=$(fc -ln -8 2>/dev/null) command ask </dev/null &>/dev/null &)
}
_ask_line_init() { _ask_warmed= }
if [[ -o zle ]]; then
  autoload -Uz add-zle-hook-widget
  add-zle-hook-widget line-pre-redraw _ask_warm
  add-zle-hook-widget line-init _ask_line_init
fi
