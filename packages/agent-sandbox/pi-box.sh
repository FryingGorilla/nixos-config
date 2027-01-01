# pi-box [--net | --target CIDR] [--host-port PORT]... [--hosts-file FILE]
#       [--output DIR] [PI OPTIONS...]: sandbox options precede PI options. Run Pi
#       with a read-only project and a
# writable output directory. It reaches the local models, and with --net the
# public internet, which it can search then. --target CIDR restricts destinations,
# while --host-port PORT forwards selected host ports. Without --model it uses NemoChonk, or a smaller local
# model if that is not running.
# Keep numeric validation ASCII-only across UTF-8 locales.
export LC_ALL=C

mode=
net=() host_ports=(--host-port 8090 --host-port 10532)
extensions=(--extension "$PI_BOX_EXTENSIONS/retry-summary.ts")
declare -A host_port_seen=([8090]=1 [10532]=1)
hosts=/etc/hosts
hosts_set=0
output='' output_set=0
path=$PI_BOX_TOOLS/bin:/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin
pi_command=${PI_BOX_PI:-${PI_BOX_PI_DEFAULT:-pi}}
canonical_path() {
  local value
  # A sentinel prevents command substitution from stripping pathname newlines.
  value=$(realpath "${2:--e}" -- "$1" && printf x) || return 1
  REPLY=${value%x}
  REPLY=${REPLY%$'\n'}
}
overlaps() {
  [[ ${1%/}/ == "${2%/}/"* || ${2%/}/ == "${1%/}/"* ]]
}
check_directory() {
  # Check the directory actually opened, then use its descriptor for writes.
  if ! canonical_path "$1" || [[ $REPLY != "$2" || ! $1 -ef $2 ]]; then
    echo "pi-box: directory changed during setup: $2" >&2
    exit 1
  fi
}
valid_target() {
  local value=$1 prefix octet address mask
  local -a octets
  [[ $value =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}(/[0-9]{1,2})?$ ]] || return 1
  IFS=. read -r -a octets <<< "${value%%/*}"
  for octet in "${octets[@]}"; do
    [[ $octet == 0 || $octet != 0* ]] || return 1
    (( 10#$octet <= 255 )) || return 1
  done
  if [[ $value == */* ]]; then
    prefix=${value##*/}
    [[ $prefix == 0 || $prefix != 0* ]] || return 1
    (( 10#$prefix <= 32 )) || return 1
    address=$(( (10#${octets[0]} << 24) | (10#${octets[1]} << 16) |
      (10#${octets[2]} << 8) | 10#${octets[3]} ))
    if (( 10#$prefix == 0 )); then mask=0; else
      mask=$(( (0xffffffff << (32 - 10#$prefix)) & 0xffffffff ))
    fi
    # Reject host bits so the requested scope is an unambiguous network.
    (( (address & mask) == address )) || return 1
  fi
  return 0
}
while [[ $# -gt 0 ]]; do
  case $1 in
    --net)
      [[ -z $mode ]] || { echo "pi-box: network modes cannot be combined" >&2; exit 2; }
      mode=internet net=(--internet) path=$PI_BOX_WEB/bin:$path
      extensions+=(--extension "$PI_BOX_EXTENSIONS/web.ts")
      shift ;;
    --target)
      [[ -z $mode ]] || { echo "pi-box: network modes cannot be combined" >&2; exit 2; }
      target=${2-}
      valid_target "$target" ||
        { echo "pi-box: the target must be a valid IPv4 address or CIDR" >&2; exit 2; }
      mode=target net=(--target "$target")
      shift 2 ;;
    --host-port)
      port=${2-}
      if [[ ! $port =~ ^[1-9][0-9]{0,4}$ ]] || (( 10#$port > 65535 )); then
        echo "pi-box: --host-port needs a port from 1 to 65535" >&2
        exit 2
      fi
      if [[ -z ${host_port_seen[$port]+x} ]]; then
        host_ports+=(--host-port "$port")
        host_port_seen[$port]=1
      fi
      shift 2 ;;
    --hosts-file)
      hosts=${2-}
      [[ $hosts_set == 0 ]] || { echo "pi-box: --hosts-file may be given only once" >&2; exit 2; }
      hosts_set=1
      [[ -f $hosts && -r $hosts ]] || { echo "pi-box: hosts file is not readable: $hosts" >&2; exit 2; }
      shift 2 ;;
    --output)
      [[ -n ${2-} ]] || { echo "pi-box: --output needs a directory" >&2; exit 2; }
      output=$2 output_set=1
      shift 2 ;;
    *) break ;;
  esac
done

canonical_path "$HOME" || exit 1
home=$REPLY
canonical_path "$home/.local/share" -m || exit 1
share=$REPLY
# The lock serializes preparation of the shared config, not Pi sessions.
# Each run gets a fresh agent directory below.
# Resolving the project after the lock also validates a waiting session's folder.
if [[ ${PI_BOX_LOCK_HELD:-} != 1 ]]; then
  canonical_path . || exit 1
  if [[ ${share%/}/ == "${REPLY%/}/"* ]]; then
    echo "pi-box: lock must be outside the read-only project" >&2
    exit 1
  fi
  lock=$share/pi-box.lock
  mkdir -p -- "$share" || exit 1
  [[ ! -L $lock && ( ! -e $lock || -f $lock ) ]] ||
    { echo "pi-box: invalid lock file: $lock" >&2; exit 1; }
  exec 9>>"$lock" || exit 1
  if ! flock -n 9; then
    echo "pi-box: waiting for the current sandbox session" >&2
    flock 9 || exit 1
  fi
fi

canonical_path . || exit 1
dir=$REPLY
case $dir in
  /|/bin|/boot|/dev|/etc|/home|/nix|/opt|/proc|/run|/sbin|/sys|/tmp|/tmp/work|/tmp/work/*|/usr|/var|/run/user/*)
    echo "pi-box: refusing to use $dir as the project folder" >&2
    exit 1 ;;
esac
for folder in "$PWD" "$dir"; do
  case "/$folder/" in
    */.git/*|*/.direnv/*)
      echo "pi-box: refusing to use Git metadata or a direnv cache as the project folder" >&2
      exit 1 ;;
  esac
done
if [[ $(git -C "$dir" rev-parse --is-bare-repository 2>/dev/null) == true ]]; then
  echo "pi-box: refusing to use a bare repository as the project folder" >&2
  exit 1
fi
if [[ $home/ == "$dir"/* ]]; then
  echo "pi-box: start it in a project folder, not in $dir" >&2
  exit 1
fi
case $dir in
  "$home"/.config/nixos|"$home"/.config/nixos/*) ;;
  "$home"/.*)
    echo "pi-box: start it in a project folder, not in $dir" >&2
    exit 1 ;;
esac

# The large model if it runs, or else the best one for the memory that is free.
# Only an actual Pi option counts; a quoted prompt may contain the same words.
has_model=0
for arg in "$@"; do
  [[ $arg == -- ]] && break
  if [[ $arg == --model || $arg == --model=* ]]; then has_model=1; break; fi
done
if (( ! has_model )); then
  if model=$(avalon-model); then set -- --model "$model" "$@"
  elif model=$(ask-models pick code); then set -- --model "local/$model" "$@"; fi
fi

canonical_path "$share/pi-box" -m || exit 1
config_path=$REPLY
if overlaps "$config_path" "$dir"; then
  echo "pi-box: shared configuration must be outside the read-only project" >&2
  exit 1
fi

# An explicit output must be empty. The default is a new retained directory, so
# SIGKILL cannot silently discard work and no host project files are overwritten.
if (( output_set )); then
  [[ -d $output ]] || { echo "pi-box: output is not a directory: $output" >&2; exit 1; }
  canonical_path "$output" || exit 1
else
  canonical_path "$share/pi-box-output" -m || exit 1
fi
output=$REPLY
if overlaps "$output" "$dir"; then
  echo "pi-box: output must be outside the read-only project" >&2
  exit 1
fi
if overlaps "$output" "$config_path"; then
  echo "pi-box: output must be separate from the shared configuration" >&2
  exit 1
fi
case $output in
  /|/bin|/boot|/dev|/etc|/home|/nix|/opt|/proc|/run|/sbin|/sys|/tmp|/usr|/var|/run/user/*)
    echo "pi-box: refusing to use $output as the output folder" >&2
    exit 1 ;;
esac
# Do not let an explicit output overwrite a hidden home configuration directory.
if [[ $output == "$home"/* ]]; then
  relative=${output#"$home"/}
  if [[ $relative == .* && $relative != .local/share && $relative != .local/share/* ]]; then
    echo "pi-box: refusing to use a hidden home directory as output: $output" >&2
    exit 1
  fi
fi
if (( ! output_set )); then
  mkdir -p -- "$output" || exit 1
  exec {root_fd}<"$output/." || exit 1
  check_directory "/proc/self/fd/$root_fd" "$output"
  run=$(mktemp -d "/proc/self/fd/$root_fd/run.XXXXXXXX") || exit 1
  output=$output/${run##*/}
  exec {root_fd}<&-
fi
exec {output_fd}<"$output/." || exit 1
output_dir=/proc/self/fd/$output_fd
check_directory "$output_dir" "$output"
if [[ ! -r $output_dir || ! -w $output_dir || ! -x $output_dir ]]; then
  echo "pi-box: output directory is not readable, writable, and searchable: $output" >&2
  exit 1
fi
if ! entries=$(ls -A1b -- "$output_dir/"); then
  echo "pi-box: cannot list output directory: $output" >&2
  exit 1
fi
[[ -z $entries ]] || { echo "pi-box: output directory is not empty: $output" >&2; exit 1; }

mkdir -p -- "$config_path" || exit 1
exec {config_fd}<"$config_path/." || exit 1
config=/proc/self/fd/$config_fd
check_directory "$config" "$config_path"
# Rename invalid directories out of the way without deleting their contents.
# The atomic replacements below also replace stale links without following them.
for file in models.json settings.json; do
  if [[ ! -L $config/$file && -d $config/$file ]]; then
    stale=$(mktemp -d "$config/$file.stale.XXXXXXXX") || exit 1
    mv -T -- "$config/$file" "$stale" || exit 1
    printf 'pi-box: moved invalid state directory to %s\n' "$config_path/${stale##*/}" >&2
  fi
done
# Keep redirections inside a private directory, even if a writer can replace
# names in the shared directory between creating and opening a temporary file.
stage=$(mktemp -d "$config/new.XXXXXXXX") || exit 1
exec {stage_fd}<"$stage/." || exit 1
new=/proc/self/fd/$stage_fd
check_directory "$new" "$config_path/${stage##*/}"
if [[ -L $config/settings.json || ! -f $config/settings.json ]] ||
  ! jq -es 'length == 1 and (.[0] | type == "object")' "$config/settings.json" >/dev/null 2>&1; then
  printf 'pi-box: replacing invalid settings: %s\n' "$config_path/settings.json" >&2
  printf '{}\n' >"$new/settings.json" || exit 1
  mv -fT -- "$new/settings.json" "$config/settings.json" || exit 1
fi
install -T -m 644 "$PI_BOX_MODELS" "$new/models.json" || exit 1
mv -fT -- "$new/models.json" "$config/models.json" || exit 1
if (umask 077; jq -s '.[0] * .[1]' "$config/settings.json" "$PI_BOX_SETTINGS" >"$new/settings.json" 2>/dev/null); then
  mv -fT -- "$new/settings.json" "$config/settings.json" || exit 1
else
  rm -f -- "$new/settings.json"
fi
exec {stage_fd}<&-
rmdir -- "$stage" || exit 1

# A fresh agent directory prevents one run's extensions, settings, and sessions
# from affecting the next run. It stays in the retained output for inspection.
mkdir -m 700 -- "$output_dir/agent" || exit 1
exec {agent_fd}<"$output_dir/agent/." || exit 1
agent_dir=/proc/self/fd/$agent_fd
check_directory "$agent_dir" "$output/agent"
install -T -m 644 "$config/models.json" "$agent_dir/models.json" || exit 1
install -T -m 644 "$config/settings.json" "$agent_dir/settings.json" || exit 1
exec {config_fd}<&-
mount_ids=$(stat -Lc '%d:%i' "$output_dir" "$agent_dir" .) || exit 1
# The shared files are now copied; concurrent Pi runs need no global lock.
flock -u 9 2>/dev/null || true
printf 'pi-box: output directory: %s\n' "$output" >&2

child='' pending='' launching=0
# shellcheck disable=SC2329 # Invoked by the EXIT trap.
cleanup() {
  local status=$?
  trap - EXIT
  trap '' INT TERM HUP
  if [[ -n $child ]]; then
    kill "$child" 2>/dev/null || true
    # Do not let a netbox that ignores TERM hang signal cleanup forever.
    if [[ $(jobs -pr) == "$child" ]]; then
      sleep 1
      # A reaped child's PID can be reused by an unrelated process.
      if [[ $(jobs -pr) == "$child" ]]; then kill -KILL "$child" 2>/dev/null || true; fi
    fi
    wait "$child" 2>/dev/null || true
    child=
  fi
  exit "$status"
}
trap cleanup EXIT
on_signal() {
  local status=$1
  pending=${pending:-$status}
  if (( launching )); then return 0; fi
  trap '' INT TERM HUP
  exit "$pending"
}
trap 'on_signal 130' INT
trap 'on_signal 143' TERM
trap 'on_signal 129' HUP

# Batch use gets a new terminal session. Interactive use keeps the foreground
# process group so Pi still receives SIGWINCH when the terminal is resized.
session=()
if [[ ! -t 0 ]]; then session=(--new-session); fi
# Only the store, not /nix: the Nix daemon would run builds outside the sandbox.
# netbox closes inherited descriptors. Reopen the directories on its side,
# verify their identities, and give bwrap those descriptors instead of paths.
launching=1
# shellcheck disable=SC2016 # Expanded by the shell inside netbox.
netbox "${net[@]}" "${host_ports[@]}" -- \
  "$BASH" --norc -euc '
    exec 3<"$1/." 4<"/proc/self/fd/3/agent/." 5<"$2/."
    if [[ $(stat -Lc "%d:%i" /proc/self/fd/{3,4,5}) != "$3" ]]; then
      echo "pi-box: mount source changed during setup" >&2
      exit 1
    fi
    shift 3
    exec "$@"
  ' pi-box "$output" "$dir" "$mount_ids" \
  bwrap --unshare-user --uid 1000 --gid 100 --unshare-pid --unshare-ipc --unshare-uts --unshare-cgroup \
  "${session[@]}" --cap-drop ALL --die-with-parent --hostname pi-box \
  --ro-bind /nix/store /nix/store --ro-bind /run/current-system /run/current-system \
  --ro-bind /etc/profiles /etc/profiles --ro-bind /bin /bin --ro-bind /usr /usr \
  --ro-bind-try /etc/static /etc/static --ro-bind /etc/ssl /etc/ssl \
  --ro-bind /etc/passwd /etc/passwd --ro-bind /etc/group /etc/group --ro-bind "$hosts" /etc/hosts \
  --ro-bind "$PI_BOX_RESOLV" /etc/resolv.conf \
  --proc /proc --dev /dev --tmpfs /tmp --tmpfs "$home" \
  --bind-fd 4 "$home/.pi/agent" --ro-bind-fd 5 "$dir" \
  --bind-fd 3 /tmp/work --chdir "$dir" \
  --clearenv --setenv HOME "$home" --setenv USER "$USER" --setenv TERM "${TERM:-xterm}" \
  --setenv COLORTERM "${COLORTERM:-}" --setenv LANG "${LANG:-C.UTF-8}" \
  --setenv PATH "$path" \
  --setenv SHELL /run/current-system/sw/bin/bash \
  "$pi_command" "${extensions[@]}" \
    --append-system-prompt "Read-only project: $dir. Writable output: /tmp/work. Write new or changed files to /tmp/work." \
    "$@" <&0 9>&- &
child=$!
launching=0
if [[ -n $pending ]]; then on_signal "$pending"; fi
status=0
wait "$child" || status=$?
child=
exit "$status"
