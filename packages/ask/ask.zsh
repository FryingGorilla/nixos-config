# Runs ask with backend $1 and puts the command on the next prompt, so that it
# can be edited and only runs after Enter. Answers are printed instead.
_ask() {
  local last_status=$? backend=$1 reply
  shift
  reply=$(ASK_BACKEND=$backend ASK_STATUS=$last_status \
    ASK_HISTORY=$(fc -ln -8 2>/dev/null) command ask "$@") || {
    print -u2 "ask: $backend did not answer"
    return 1
  }
  if [[ -z $reply ]]; then
    print -u2 "ask: empty answer"
    return 1
  elif [[ -z ${(M)${(f)reply}:#[^#]*} || ! -t 1 ]]; then
    print -r -- "$reply"
  else
    print -rz -- "$reply"
  fi
}
