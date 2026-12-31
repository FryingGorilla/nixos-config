# nemochonk [GB]    Starts NemoChonk on http://127.0.0.1:8090. GB is the RAM for
#                   the experts that don't fit on the graphics card, 4 to 22:
#                   more is faster, less leaves more for other programs. Without
#                   it, as much as is free, up to 22.
# nemochonk --images [GB]  The same, and it can look at pictures, for 2 GB more RAM.
#                   Downloads the file for that (1.8 GB) the first time.
# nemochonk stop    Stops it and frees the memory.
# nemochonk log     Follows its log.
# nemochonk speed   Measures the running server.
# nemochonk setup   Builds the engine and downloads the model (37 GB), as far as
#                   they are missing.

data=$HOME/.local/share/ai/avalon
engine=$data/engine-$ENGINE_ID
image=avalon-rocm:$IMAGE_ID
model=$HOME/.local/share/ai/models/abiray-iq3xxs/${MODEL_URL##*/}
vision=${model%/*}/${VISION_URL##*/}
export DOCKER_HOST=${DOCKER_HOST:-unix://$XDG_RUNTIME_DIR/docker.sock}

die() { echo "nemochonk: $*" >&2; exit 1; }
# Settings for experiments are passed on, for example GGML_CUDA_MOE_TAIL_SKIP=0.
experiments() { env | grep -oE '^(GGML|LLAMA)_[A-Z0-9_]+' || true; }

# download URL SHA256 FILE, unless it is there.
download() {
  [[ ! -e $3 ]] || return 0
  curl --fail --location --retry 5 --continue-at - --output "$3.part" "$1"
  echo "Checking the download..."
  echo "$2  $3.part" | sha256sum --check --quiet || die "wrong checksum: $3.part"
  mv "$3.part" "$3"
}

setup() {
  mkdir -p "$data" "${model%/*}"
  docker image inspect "$image" >/dev/null 2>&1 || docker build --tag "$image" "$CONTAINER"
  if [[ ! -e $engine ]]; then
    rm -rf "$engine.new"
    cp -r "$SOURCE" "$engine.new"
    chmod -R u+w "$engine.new"
    patch --directory "$engine.new" --strip 1 --quiet < "$PATCH"
    docker run --rm --interactive --network none --memory 16g --cap-drop ALL \
      --volume "$engine.new:/engine" --workdir /engine "$image" bash -eu < "$BUILD"
    mv "$engine.new" "$engine"
  fi
  download "$MODEL_URL" "$MODEL_SHA256" "$model"
}

# The server itself, as the service that start creates.
serve() {
  local gb=$1 extra=$2 options=() see=()
  # The processor reads the pictures, so the card's memory stays with the experts.
  if ((extra)); then
    options+=(--volume "$vision:/vision.gguf:ro")
    see=(--mmproj /vision.gguf --no-mmproj-offload)
  fi
  for name in $(experiments); do options+=(--env "$name"); done
  # The container has no network. This connects the port to its socket.
  mkdir -p "$data/run"
  rm -f "$data/run/avalon.sock"
  socat TCP-LISTEN:8090,bind=127.0.0.1,reuseaddr,fork "UNIX-CONNECT:$data/run/avalon.sock" &
  # GPU_PINNED_*: ROCm would register 3 GB of the model file with the driver while
  # loading, and never quite let go of it. Whenever Linux then dropped a page of
  # the file from RAM, the card stood still until all of it was read again, for up
  # to three minutes. With these limits (just under 2 GB) it copies instead.
  # --reasoning-budget: how many tokens it may think. The engine also ends the
  # thinking when it repeats itself, but only if there is a limit.
  exec docker run --rm --name nemochonk --stop-timeout 120 \
    --network none --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges \
    --device /dev/kfd --device /dev/dri/renderD128 \
    --memory "$((gb + 7 + extra))g" --memory-swap "$((gb + 7 + extra))g" --ulimit "memlock=$((26 << 30))" \
    --volume "$engine:/engine:ro" --volume "$model:/model.gguf:ro" \
    --volume "$EXPERTS:/experts.bin:ro" --volume "$data/run:/run/avalon" --workdir /engine \
    --env HOME=/tmp \
    --env LD_LIBRARY_PATH=/engine/rocr-fix --env HIP_ENABLE_DEFERRED_LOADING=0 --env HSA_ENABLE_SDMA=1 \
    --env HSA_TOOLS_LIB=/engine/build/bin/libggml-hip-packets.so \
    --env GPU_MAX_HW_QUEUES=2 \
    --env GPU_PINNED_XFER_SIZE=2047 --env GPU_PINNED_MIN_XFER_SIZE=2096128 \
    --env "GGML_CUDA_MOE_ARENA_MB=$((gb * 1024))" --env GGML_CUDA_MOE_PIN=0 \
    --env GGML_CUDA_MOE_ARENA_READERS=16 --env GGML_CUDA_MOE_CACHE_PRELOAD=/experts.bin \
    --env GGML_MOE_HOSTED_MAX_ROWS=1024 --env GGML_SCHED_PREFETCH_EXPERTS=2 \
    --env LLAMA_SPEC_WARMUP=0 "${options[@]}" "$image" \
    build/bin/llama-server --model /model.gguf --alias local --host /run/avalon/avalon.sock \
    --ctx-size 131072 --batch-size 6144 --ubatch-size 6144 --parallel 1 --threads 7 \
    --flash-attn on --cache-type-k q8_0 --cache-type-v q8_0 --jinja \
    --temp 1.0 --top-p 1.0 --min-p 0.005 --reasoning-budget 16000 \
    --reasoning-budget-message $'\n\nI have thought about this long enough; time to give my answer.' \
    --spec-type ngram-simple --spec-draft-n-max 64 --spec-ngram-simple-size-n 20 "${see[@]}"
}

start() {
  # extra: what looking at pictures takes, in GB.
  local gb extra=0 free options=()
  if [[ ${1:-} == --images ]]; then extra=2; shift; fi
  gb=${1:-}
  if systemctl --user --quiet is-active nemochonk || running; then die "already running; to change something: nemochonk stop"; fi
  # The model that ?? has loaded; it picks a smaller one next time.
  systemctl --user try-restart llama 2>/dev/null || true
  # The store is locked in RAM, and the server needs about 3.5 GB besides.
  free=$(awk '/MemAvailable/ { print int($2 / 1048576) }' /proc/meminfo)
  if [[ -z $gb ]]; then
    gb=$((free - 5 - extra > 22 ? 22 : free - 5 - extra))
    (( gb >= 4 )) || die "it needs $((9 + extra)) GB of free RAM, but only $free GB are free"
  fi
  if [[ ! $gb =~ ^[0-9]+$ ]] || (( gb < 4 || gb > 22 )); then die "usage: nemochonk [[--images] 4-22 | stop | log | speed | setup]"; fi
  grep -q 'amdgpu.ppfeaturemask=' /proc/cmdline || die "start the PC in AI mode first; the graphics card can hang otherwise"
  [[ -e $engine && -e $model ]] || die "run this first: nemochonk setup"
  (( free >= gb + 5 + extra )) || die "a store of $gb GB needs $((gb + 5 + extra)) GB of free RAM, but only $free GB are free"
  if ((extra)); then download "$VISION_URL" "$VISION_SHA256" "$vision"; fi
  for name in $(experiments); do options+=(--setenv="$name"); done
  systemd-run --user --quiet --collect --unit nemochonk \
    --property "ExecStop=$0 settle" --property TimeoutStopSec=300 \
    --setenv=PATH --setenv=DOCKER_HOST "${options[@]}" "$0" serve "$gb" "$extra"
  begin=$SECONDS
  expected=$(cat "$data/start-seconds" 2>/dev/null || true)
  if [[ ! $expected =~ ^[1-9][0-9]*$ ]]; then expected=60; fi
  until healthy; do
    systemctl --user --quiet is-active nemochonk || { land; die "it stopped; see: nemochonk log"; }
    ((SECONDS - begin < 300)) || { land; die "it did not answer within five minutes; see: nemochonk log"; }
    for _ in {1..10}; do swim; done
  done
  warm_up &
  while kill -0 $! 2>/dev/null; do swim "thinking a first thought, so that yours is quicker"; done
  echo $((SECONDS - begin)) > "$data/start-seconds"
  land
  if [[ -t 2 ]]; then printf '\e[38;5;208m  ><((((((((((°>\e[0m  fully chonked in %d s\n' $((SECONDS - begin)) >&2; fi
  echo "NemoChonk is ready on http://127.0.0.1:8090 with a store of $gb GB."
}

# Something to look at for the minute that a start takes: a fish eats its way across the
# terminal and grows. How far it is comes from the time that the last start took.
frame=0
lines=("chewing through 37 GB of model" "it is not fat, it is densely parameterised"
  "moving the experts into RAM, the big ones first" "teaching 95 billion parameters to swim"
  "asking the SSD to hurry, politely" "waking up the experts, one yawn at a time"
  "stretching before the heavy lifting" "convincing the graphics card that it fits"
  "finding a seat for every expert" "good chonk takes time")
swim() {
  sleep 0.1
  [[ -t 2 ]] || return 0
  local rows width percent room at fish tail water='' food='' i
  read -r rows width < <(stty size <&2) || width=80
  ((rows >= 0 && width >= 40)) || return 0
  percent=$(((SECONDS - begin) * 100 / expected))
  ((percent < 98)) || percent=98
  printf -v fish '%*s' $((percent / 9)) ''
  if ((frame / 3 % 2)); then tail='><'; else tail='>~'; fi
  fish=$tail${fish// /(}'°>'
  room=$((width - 12 < 70 ? width - 12 : 70)) at=$((percent * (room - ${#fish}) / 100))
  for ((i = 0; i < at; i++)); do
    # Bubbles rise from what it has already eaten.
    case $(((i * 7 + frame / 4) % 23)) in 0) water+='o' ;; 9) water+='.' ;; *) water+=' ' ;; esac
  done
  for ((i = at + ${#fish}; i < room; i++)); do if ((i % 2)); then food+='·'; else food+=' '; fi; done
  ((frame == 0)) || printf '\e[A' >&2
  printf '\r\e[K\e[?25l\e[38;5;45m%s\e[38;5;208m%s\e[38;5;228m%s\e[0m %3d%% %3ds\n\e[K\e[2m%s\e[0m' "$water" "$fish" "$food" \
    "$percent" $((SECONDS - begin)) "${1:-${lines[frame / 50 % ${#lines[@]}]}}" >&2
  frame=$((frame + 1))
}
# Clears the two lines and shows the cursor again.
land() {
  if ((frame)); then printf '\r\e[K\e[A\e[K\e[?25h' >&2; fi
  frame=0
}
trap land EXIT

# After a start, the store is still being filled from the disk for 14 s and the card
# has no experts yet. The first message then took 7 s to read instead of 2 s. So this
# script and its questions are the first messages. Nothing depends on the answers.
warm_up() {
  local question
  for question in "Explain this script step by step." "Rewrite this in Python and add tests."; do
    head --bytes 6000 "$0" | jq --raw-input --slurp --arg question "$question" \
      '{max_tokens: 80, messages: [{role: "user", content: (. + "\n\n" + $question)}]}' |
      curl --silent --max-time 60 --unix-socket "$data/run/avalon.sock" --data @- \
        --header 'Content-Type: application/json' http://localhost/v1/chat/completions >/dev/null || true
  done
}

healthy() { curl --silent --fail --max-time 1 --unix-socket "$data/run/avalon.sock" http://localhost/health >/dev/null; }
running() { [[ $(docker container inspect --format '{{.State.Running}}' nemochonk 2>/dev/null) == true ]]; }

# While it loads, the server ignores the signal to stop. systemd would then end only
# Docker's client, and the server would go on unseen with all of its memory.
settle() {
  for ((i = 0; i < 280; i++)); do
    if ! running || healthy; then return; fi
    sleep 1
  done
}

stop() {
  if systemctl --user --quiet is-active nemochonk; then systemctl --user stop nemochonk; fi
  if running; then settle; docker stop --time 120 nemochonk >/dev/null; fi
}

case ${1:-} in
  stop) stop ;;
  settle) settle ;;
  log) exec journalctl --user --unit nemochonk --lines 50 --follow ;;
  speed) ENGINE=$engine exec python3 "$SPEED" ;;
  setup) setup ;;
  serve) serve "$2" "$3" ;;
  *) start "$@" ;;
esac
