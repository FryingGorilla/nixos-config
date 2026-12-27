# pi-box [--net] [PI OPTIONS...]: runs Pi so that it can only change the current
# folder. It reaches the local models, and with --net the public internet, which it
# can search then. Without --model it uses NemoChonk, or a smaller local model if
# that is not running.
net=() extensions=(--extension "$PI_BOX_EXTENSIONS/retry-summary.ts")
path=/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin
if [[ ${1:-} == --net ]]; then
  net=(--internet) path=$PI_BOX_WEB/bin:$path
  extensions+=(--extension "$PI_BOX_EXTENSIONS/web.ts")
  shift
fi

dir=$(realpath "$PWD")
home=$(realpath "$HOME")
if [[ $home/ == "$dir"/* || $dir == "$home"/.* && $dir != "$home"/.config/nixos* ]]; then
  echo "pi-box: start it in a project folder, not in $dir" >&2
  exit 1
fi

# The large model if it runs, or else the best one for the memory that is free.
if [[ " $* " != *" --model "* ]]; then
  if curl -sf -m 1 http://127.0.0.1:8090/health >/dev/null; then set -- --model avalon/local "$@"
  elif model=$(ask-models pick code); then set -- --model "local/$model" "$@"; fi
fi

state=$home/.local/share/pi-box
mkdir -p "$state"
# Another pi-box may start at the same moment, so a file moves in when it is complete.
new=$state/new.$$
install -m 644 "$PI_BOX_MODELS" "$new"
mv "$new" "$state/models.json"
# Pi keeps choices of its own in the settings. If they are broken, Pi says so.
if [[ ! -s $state/settings.json ]]; then echo '{}' >"$state/settings.json"; fi
if jq -s '.[0] * .[1]' "$state/settings.json" "$PI_BOX_SETTINGS" >"$new" 2>/dev/null; then
  mv "$new" "$state/settings.json"
else rm "$new"; fi

# Git runs hooks and commands from these files outside the sandbox later.
protect=()
for f in .git/config .git/hooks .envrc; do
  if [[ -e $dir/$f ]]; then protect+=(--ro-bind "$dir/$f" "$dir/$f"); fi
done

# Only the store, not /nix: the Nix daemon would run builds outside the sandbox.
exec netbox "${net[@]}" --host-port 8090 --host-port 10532 -- \
  bwrap --unshare-user --uid 1000 --gid 100 --unshare-pid --unshare-ipc --unshare-uts \
  --unshare-cgroup --cap-drop ALL --die-with-parent --hostname pi-box \
  --ro-bind /nix/store /nix/store --ro-bind /run/current-system /run/current-system \
  --ro-bind /etc/profiles /etc/profiles --ro-bind /bin /bin --ro-bind /usr /usr \
  --ro-bind-try /etc/static /etc/static --ro-bind /etc/ssl /etc/ssl \
  --ro-bind /etc/passwd /etc/passwd --ro-bind /etc/group /etc/group \
  --ro-bind "$PI_BOX_RESOLV" /etc/resolv.conf \
  --proc /proc --dev /dev --tmpfs /tmp --tmpfs "$home" \
  --bind "$state" "$home/.pi/agent" --bind "$dir" "$dir" "${protect[@]}" --chdir "$dir" \
  --clearenv --setenv HOME "$home" --setenv USER "$USER" --setenv TERM "${TERM:-xterm}" \
  --setenv COLORTERM "${COLORTERM:-}" --setenv LANG "${LANG:-C.UTF-8}" \
  --setenv PATH "$path" \
  --setenv SHELL /run/current-system/sw/bin/bash \
  pi "${extensions[@]}" "$@"
