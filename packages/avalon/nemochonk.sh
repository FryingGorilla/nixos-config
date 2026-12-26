# nemochonk [GB]    Starts NemoChonk on http://127.0.0.1:8090. GB is the RAM for
#                   the experts that don't fit on the graphics card, 4 to 22:
#                   more is faster, less leaves more for other programs. Without
#                   it, as much as is free, up to 22.
# nemochonk stop    Stops it and frees the memory.
# nemochonk log     Follows its log.
# nemochonk speed   Measures the running server.
# nemochonk setup   Builds the engine and downloads the model (37 GB), as far as
#                   they are missing.

data=$HOME/.local/share/ai/avalon
engine=$data/engine-$ENGINE_ID
image=avalon-rocm:$IMAGE_ID
model=$HOME/.local/share/ai/models/abiray-iq3xxs/${MODEL_URL##*/}
export DOCKER_HOST=${DOCKER_HOST:-unix://$XDG_RUNTIME_DIR/docker.sock}

die() { echo "nemochonk: $*" >&2; exit 1; }
# Settings for experiments are passed on, for example GGML_CUDA_MOE_TAIL_SKIP=0.
experiments() { env | grep -oE '^(GGML|LLAMA)_[A-Z0-9_]+' || true; }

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
  if [[ ! -e $model ]]; then
    curl --fail --location --retry 5 --continue-at - --output "$model.part" "$MODEL_URL"
    echo "Checking the download..."
    echo "$MODEL_SHA256  $model.part" | sha256sum --check --quiet || die "wrong checksum: $model.part"
    mv "$model.part" "$model"
  fi
}

# The server itself, as the service that start creates.
serve() {
  local gb=$1 options=()
  for name in $(experiments); do options+=(--env "$name"); done
  # The container has no network. This connects the port to its socket.
  mkdir -p "$data/run"
  rm -f "$data/run/avalon.sock"
  socat TCP-LISTEN:8090,bind=127.0.0.1,reuseaddr,fork "UNIX-CONNECT:$data/run/avalon.sock" &
  exec docker run --rm --name nemochonk --stop-timeout 120 \
    --network none --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges \
    --device /dev/kfd --device /dev/dri/renderD128 \
    --memory "$((gb + 7))g" --memory-swap "$((gb + 7))g" --ulimit "memlock=$((26 << 30))" \
    --volume "$engine:/engine:ro" --volume "$model:/model.gguf:ro" \
    --volume "$EXPERTS:/experts.bin:ro" --volume "$data/run:/run/avalon" --workdir /engine \
    --env HOME=/tmp \
    --env LD_LIBRARY_PATH=/engine/rocr-fix --env HIP_ENABLE_DEFERRED_LOADING=0 --env HSA_ENABLE_SDMA=1 \
    --env HSA_TOOLS_LIB=/engine/build/bin/libggml-hip-packets.so \
    --env GPU_MAX_HW_QUEUES=2 \
    --env "GGML_CUDA_MOE_ARENA_MB=$((gb * 1024))" --env GGML_CUDA_MOE_PIN=0 \
    --env GGML_CUDA_MOE_ARENA_READERS=16 --env GGML_CUDA_MOE_CACHE_PRELOAD=/experts.bin \
    --env GGML_MOE_HOSTED_MAX_ROWS=1024 --env GGML_SCHED_PREFETCH_EXPERTS=2 \
    --env LLAMA_SPEC_WARMUP=0 "${options[@]}" "$image" \
    build/bin/llama-server --model /model.gguf --alias local --host /run/avalon/avalon.sock \
    --ctx-size 131072 --batch-size 6144 --ubatch-size 6144 --parallel 1 --threads 7 \
    --flash-attn on --cache-type-k q8_0 --cache-type-v q8_0 --jinja \
    --temp 1.0 --top-p 1.0 --min-p 0.005 \
    --spec-type ngram-simple --spec-draft-n-max 64 --spec-ngram-simple-size-n 20
}

start() {
  local gb=$1 free options=()
  if systemctl --user --quiet is-active nemochonk; then die "already running; to change something: nemochonk stop"; fi
  # The store is locked in RAM, and the server needs about 3.5 GB besides.
  free=$(awk '/MemAvailable/ { print int($2 / 1048576) }' /proc/meminfo)
  if [[ -z $gb ]]; then
    gb=$((free - 5 > 22 ? 22 : free - 5))
    (( gb >= 4 )) || die "it needs 9 GB of free RAM, but only $free GB are free"
  fi
  if [[ ! $gb =~ ^[0-9]+$ ]] || (( gb < 4 || gb > 22 )); then die "usage: nemochonk [4-22 | stop | log | speed | setup]"; fi
  grep -q 'amdgpu.ppfeaturemask=' /proc/cmdline || die "start the PC in AI mode first; the graphics card can hang otherwise"
  [[ -e $engine && -e $model ]] || die "run this first: nemochonk setup"
  (( free >= gb + 5 )) || die "a store of $gb GB needs $((gb + 5)) GB of free RAM, but only $free GB are free"
  for name in $(experiments); do options+=(--setenv="$name"); done
  systemd-run --user --quiet --collect --unit nemochonk --property TimeoutStopSec=150 \
    --setenv=PATH --setenv=DOCKER_HOST "${options[@]}" "$0" serve "$gb"
  for ((i = 0; i < 120; i++)); do
    if curl --silent --fail --max-time 1 http://127.0.0.1:8090/health >/dev/null; then
      echo "NemoChonk is ready on http://127.0.0.1:8090 with a store of $gb GB."
      return
    fi
    systemctl --user --quiet is-active nemochonk || die "it stopped; see: nemochonk log"
    sleep 1
  done
  die "it did not answer within two minutes; see: nemochonk log"
}

case ${1:-} in
  stop) systemctl --user stop nemochonk ;;
  log) exec journalctl --user --unit nemochonk --lines 50 --follow ;;
  speed) ENGINE=$engine exec python3 "$SPEED" ;;
  setup) setup ;;
  serve) serve "$2" ;;
  *) start "${1:-}" ;;
esac
