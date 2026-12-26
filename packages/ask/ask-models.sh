# ask-models pick KIND  prints the best local model for the memory that is free now;
#                       KIND is ask, for ??, or code, for Pi
# ask-models download   downloads the models that this machine is able to run
# ask-models preload    reads the best one into spare RAM, so that it loads faster
# ask-models list       shows all of them, and which ones this machine can run
#
# ASK_MODELS is the list from models.nix, best first. Memory is in MiB.
data=${LLAMA_CACHE:-$HOME/.local/share/llama.cpp}

# Prints the total and the free VRAM of the card that has the most.
vram() {
  local card total used best=0 free=0
  for card in /sys/class/drm/card*/device; do
    # Only amdgpu has these files. Other cards count as none.
    [[ -r $card/mem_info_vram_total ]] || continue
    total=$(($(<"$card/mem_info_vram_total") / 1048576))
    used=$(($(<"$card/mem_info_vram_used") / 1048576))
    if ((total > best)); then best=$total free=$((total - used)); fi
  done
  echo "$best $free"
}
ram() { awk -v key="$1:" '$1 == key { print int($2 / 1024) }' /proc/meminfo; }
read -r total_vram free_vram < <(vram)
total_ram=$(ram MemTotal)

# Whether the machine could run a model with nothing else open. The desktop and a
# browser are always there, though, so they are left some room.
possible() { (($1 <= total_vram && $2 + 2500 <= total_ram)); }
models() { jq -r '.[] | "\(.name) \(.vram) \(.ram)"' "$ASK_MODELS"; }
# The files of a model: the model itself and perhaps a drafter.
files() { jq -r --arg name "$1" '.[] | select(.name == $name).files[] | "\(.file) \(.sha256) \(.url)"' "$ASK_MODELS"; }
complete() {
  local file
  while read -r file _; do [[ -e $data/$file ]] || return 1; done < <(files "$1")
}

pick() {
  local free_ram name vram ram missing='' loaded kinds
  free_ram=$(ram MemAvailable)
  # The loaded model is replaced or used again, so what it holds counts as free.
  loaded=$(curl -sf -m 5 "$ASK_URL/v1/models" |
    jq -r '.data[] | select(.status.value | IN("loaded", "loading")) | .id') || true
  while read -r name vram ram; do
    if [[ $name == "$loaded" ]]; then free_vram=$((free_vram + vram)) free_ram=$((free_ram + ram)); fi
  done < <(models)
  kinds=$(jq -r --arg kind "$1" '.[] | select(.[$kind]).name' "$ASK_MODELS")
  while read -r name vram ram; do
    if ! grep -qxF "$name" <<<"$kinds" || ((vram > free_vram || ram > free_ram)); then continue; fi
    if complete "$name"; then echo "$name"; return; fi
    missing=$name
  done < <(models)
  if [[ -n $missing ]]; then
    echo "$missing is not downloaded yet; see: journalctl --user -u ask-models" >&2
  else
    echo "no local model fits in $free_vram MiB of VRAM and $free_ram MiB of RAM" >&2
  fi
  return 1
}

download() {
  local name vram ram file sha256 url failed=0
  mkdir -p "$data"
  while read -r name vram ram; do
    if ! possible "$vram" "$ram"; then echo "$name: too large for this machine"; continue; fi
    while read -r file sha256 url; do
      if [[ -e $data/$file ]]; then echo "$name: $file is here"; continue; fi
      echo "$name: downloading $file"
      if curl -fsSL --retry 10 --retry-all-errors -C - -o "$data/$file.part" "$url" &&
        sha256sum --check --quiet <<<"$sha256  $data/$file.part"; then
        mv "$data/$file.part" "$data/$file"
      else
        echo "$name: $file failed" >&2
        failed=1
      fi
    done < <(files "$name")
  done < <(models)
  return "$failed"
}

case ${1:-} in
  pick) pick "${2:-ask}" ;;
  download) download ;;
  preload)
    name=$(pick ask) || exit 0
    files "$name" | while read -r file _; do cat "$data/$file" >/dev/null; done ;;
  list)
    while read -r name vram ram; do
      if complete "$name"; then state=downloaded
      elif possible "$vram" "$ram"; then state="not downloaded"
      else state="too large for this machine"; fi
      printf '%-10s %6d MiB VRAM %6d MiB RAM  %s\n' "$name" "$vram" "$ram" "$state"
    done < <(models) ;;
  *) echo "usage: ask-models pick [ask | code] | download | preload | list" >&2; exit 2 ;;
esac
