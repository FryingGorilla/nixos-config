# Prints the documentation of a command: helpdoc COMMAND [SUBCOMMAND] [WORD...]
# Long manuals are shortened to the passages that match the words.
# The agents behind ??? may run this one command, so it must stay harmless:
# --help runs without network, on a read-only view of the system.
if [[ $# -eq 0 || ! $1 =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; then
  echo "usage: helpdoc COMMAND [SUBCOMMAND] [WORD...]" >&2
  exit 2
fi
name=$1
shift
sub=()
if [[ ${1:-} =~ ^[a-z][a-z0-9-]*$ ]] && man -w "$name-$1" >/dev/null 2>&1; then
  name=$name-$1
  shift
elif [[ $name =~ ^(nix|docker|git|cargo|gh|systemctl)$ && ${1:-} =~ ^[a-z][a-z0-9-]*$ ]]; then
  sub=("$1")
  shift
fi

if [[ ${#sub[@]} -eq 0 ]]; then tldr --raw "$name" 2>/dev/null || true; fi
if [[ ${#sub[@]} -eq 0 ]] && man -w "$name" >/dev/null 2>&1; then
  text=$(MANWIDTH=100 MAN_KEEP_FORMATTING='' man -P cat "$name" 2>/dev/null | col -bx)
elif path=$(command -v "$name"); then
  text=$(timeout 5 bwrap --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp \
    --unshare-all --die-with-parent --new-session \
    "$path" "${sub[@]}" --help 2>&1 </dev/null | col -bx) || true
else
  echo "helpdoc: no manual, and $name is not installed" >&2
  exit 1
fi

LIMIT=12000 WORDS="$*" awk -f "$ASK_LIB/excerpt.awk" <<<"$text"
