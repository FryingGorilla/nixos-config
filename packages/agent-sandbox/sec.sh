# Pi in a virtual machine that starts clean every time:
#   sec [--offline | --target CIDR] [shell]   start it and open Pi (or a shell)
#   sec put FILE...       copy files into /work
#   sec get FILE [DEST]   copy a file out of the machine
#   sec task FILE.md [H]  work on a long task alone for up to H hours (8), or continue it
#   sec log NAME          follow that task
#   sec stop              stop it; /work is kept
#   sec reset             delete /work too
# By default it reaches the public internet, but never this PC or the home network.
state=$HOME/.local/share/sec
port=10522
mkdir -p "$state"
ssh_options=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR
  -o IdentityAgent=none -o IdentitiesOnly=yes -o IdentityFile=none -o ForwardAgent=no -o ConnectTimeout=2 -F none)
running() { systemctl --user is-active -q sec-vm; }
guest() { ssh "${ssh_options[@]}" -p "$port" agent@127.0.0.1 "$@"; }

mode=() name=internet task='' hours=8
case ${1:-} in
  --offline) name=offline; shift ;;
  --target) name="only ${2:?a network such as 10.10.14.0/24 is missing}"; mode=(--target "$2"); shift 2 ;;
  put) shift; exec scp "${ssh_options[@]}" -r -P "$port" -- "$@" agent@127.0.0.1:/work/ ;;
  get) exec scp "${ssh_options[@]}" -r -P "$port" -- "agent@127.0.0.1:${2:?which file?}" "${3:-.}" ;;
  log) guest -t "tail -n 40 -F '/work/${2:?which task?}/log.txt'"; exit ;;
  task)
    task=${2:?which task file?} hours=${3:-8}
    [[ -f $task && ${task##*/} =~ ^[A-Za-z0-9_-]+\.md$ && $hours =~ ^[0-9.]+$ ]] ||
      { echo "usage: sec task FILE.md [HOURS]" >&2; exit 2; }
    set -- ;;
  stop) exec systemctl --user stop sec-vm ;;
  reset)
    read -rp "Delete everything in the machine's /work? [y/N] " answer
    [[ $answer == [yY] ]] || exit 1
    systemctl --user stop sec-vm 2>/dev/null || true
    rm -f "$state/work.img"
    exit ;;
esac
if [[ $# -gt 1 || ${1:-shell} != shell ]]; then
  echo "usage: sec [--offline | --target CIDR] [shell] | task FILE.md [HOURS] | log NAME | put FILE... | get FILE [DEST] | stop | reset" >&2
  exit 2
fi
if [[ $name == internet ]]; then mode=(--internet); fi

if running; then
  current=$(cat "$state/mode")
  if [[ $current != "$name" ]]; then
    echo "sec: already running with network: $current. Run 'sec stop' first." >&2
    exit 1
  fi
else
  echo "$name" >"$state/mode"
  rm -f "$state/scratch.img"
  systemd-run --user --quiet --collect --unit=sec-vm --working-directory="$state" \
    --property=TimeoutStopSec=30 --property=ExecStop="$SEC_RUNNER_DIR/microvm-shutdown" --setenv=PATH="$PATH" -- \
    netbox "${mode[@]}" --host-port 8090 --publish "$port" -- \
    bwrap --unshare-user --uid 1000 --gid 100 --unshare-pid --unshare-ipc --unshare-uts \
    --cap-drop ALL --die-with-parent --ro-bind /nix/store /nix/store --proc /proc --dev /dev \
    --dev-bind /dev/kvm /dev/kvm --tmpfs /tmp --bind "$state" /vm --chdir /vm --clearenv \
    --setenv PATH "$PATH" "$SEC_RUNNER_DIR/microvm-run"
  echo "Starting the machine (network: $name)" >&2
  for _ in {1..90}; do
    guest true 2>/dev/null && break
    running || { echo "sec: it stopped; see journalctl --user -u sec-vm" >&2; exit 1; }
    sleep 0.5
  done
fi

# NemoChonk may also be started later.
model=$(avalon-model) || model=avalon/nemochonk

if [[ -n $task ]]; then
  dir=${task##*/} dir=${dir%.md}
  if guest "tmux has-session -t long-task" 2>/dev/null; then echo "sec: a task is already running" >&2; exit 1; fi
  guest "mkdir -p /work/$dir && cat >/work/$dir/TASK.md" <"$task"
  # In tmux, so that it goes on when this connection ends.
  guest "tmux new-session -d -s long-task 'LONG_TASK_MODEL=$model long-task /work/$dir $hours 2>&1 | tee -a /work/$dir/output.txt'"
  echo "Working on /work/$dir. Follow it: sec log $dir. The result: sec get /work/$dir/REPORT.md"
  exit
fi

if [[ ${1:-} == shell ]]; then guest -t; else guest -t "cd /work && exec pi --model $model"; fi
