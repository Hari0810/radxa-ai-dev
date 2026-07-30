#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
  cat <<'EOF'
Run one NBG model with vpm_run on Lux.

Usage:
  run_vpm.sh --network FILE --input FILE [--input FILE ...] [options]

Required:
  -n, --network FILE          Compiled network_binary.nb
  -i, --input FILE            Acuity .tensor or Vivante simulator .dat input;
                              repeat for multi-input models

Runtime:
      --vpm-run FILE          vpm_run executable (default: command lookup)
      --runtime-lib DIR       VIPLite library directory to append to
                              LD_LIBRARY_PATH
  -l, --loops COUNT           Inference iterations (default: 1)
  -d, --device INDEX          NPU device index (default: 0)
  -c, --core INDEX            Starting core index
  -t, --timeout MS            Network timeout in milliseconds

Output and validation:
  -g, --golden FILE           Golden output; repeat for multiple outputs
  -o, --output FILE           Output destination; repeat for multiple outputs
  -b, --bypass LEVEL          1 disables output saving and Top-5 (default: 0)
      --show-top5 LEVEL       Show Top-5 when bypass is 0 (default: 1)
      --save-txt LEVEL        Save text output when bypass is 0 (default: 0)

Profiling and debugging:
      --layer-profile-dump LEVEL  Enable NPD layer profiling
      --preload LEVEL             Preload coefficients into VIP SRAM
      --op-segment START,END      Run only an operation range
      --layer-dump SPEC           -1 for all layers or comma-separated indices
      --keep-config FILE          Preserve generated sample configuration
  -h, --help                      Show this help
EOF
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

network=""
inputs=()
goldens=()
outputs=()
vpm_run="${VPM_RUN:-}"
runtime_lib="${VIPLITE_LIB_DIR:-}"
loops=1
device=0
core=""
timeout=""
bypass=0
show_top5=1
save_txt=0
layer_profile=""
preload=""
op_segment=""
layer_dump=""
keep_config=""

while (($#)); do
  case "$1" in
    -n|--network) network="${2:?missing value for $1}"; shift 2 ;;
    -i|--input) inputs+=("${2:?missing value for $1}"); shift 2 ;;
    -g|--golden) goldens+=("${2:?missing value for $1}"); shift 2 ;;
    -o|--output) outputs+=("${2:?missing value for $1}"); shift 2 ;;
    --vpm-run) vpm_run="${2:?missing value for $1}"; shift 2 ;;
    --runtime-lib) runtime_lib="${2:?missing value for $1}"; shift 2 ;;
    -l|--loops) loops="${2:?missing value for $1}"; shift 2 ;;
    -d|--device) device="${2:?missing value for $1}"; shift 2 ;;
    -c|--core) core="${2:?missing value for $1}"; shift 2 ;;
    -t|--timeout) timeout="${2:?missing value for $1}"; shift 2 ;;
    -b|--bypass) bypass="${2:?missing value for $1}"; shift 2 ;;
    --show-top5) show_top5="${2:?missing value for $1}"; shift 2 ;;
    --save-txt) save_txt="${2:?missing value for $1}"; shift 2 ;;
    --layer-profile-dump) layer_profile="${2:?missing value for $1}"; shift 2 ;;
    --preload) preload="${2:?missing value for $1}"; shift 2 ;;
    --op-segment) op_segment="${2:?missing value for $1}"; shift 2 ;;
    --layer-dump) layer_dump="${2:?missing value for $1}"; shift 2 ;;
    --keep-config) keep_config="${2:?missing value for $1}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[[ -n "$network" ]] || die "--network is required"
((${#inputs[@]} > 0)) || die "at least one --input is required"
[[ "$loops" =~ ^[1-9][0-9]*$ ]] || die "--loops must be a positive integer"
[[ "$device" =~ ^[0-9]+$ ]] || die "--device must be a non-negative integer"
[[ "$bypass" == 0 || "$bypass" == 1 ]] || die "--bypass must be 0 or 1"
[[ "$show_top5" == 0 || "$show_top5" == 1 ]] || die "--show-top5 must be 0 or 1"
[[ "$save_txt" == 0 || "$save_txt" == 1 ]] || die "--save-txt must be 0 or 1"

network="$(realpath "$network")"
[[ -f "$network" ]] || die "NBG file not found: $network"
for index in "${!inputs[@]}"; do
  inputs[$index]="$(realpath "${inputs[$index]}")"
  [[ -f "${inputs[$index]}" ]] || die "input not found: ${inputs[$index]}"
done
for index in "${!goldens[@]}"; do
  goldens[$index]="$(realpath "${goldens[$index]}")"
  [[ -f "${goldens[$index]}" ]] || die "golden output not found: ${goldens[$index]}"
done

if [[ -z "$vpm_run" ]]; then
  vpm_run="$(command -v vpm_run || true)"
fi
[[ -n "$vpm_run" && -x "$vpm_run" ]] ||
  die "vpm_run not found; pass --vpm-run FILE or set VPM_RUN"
vpm_run="$(realpath "$vpm_run")"

if [[ -n "$runtime_lib" ]]; then
  runtime_lib="$(realpath "$runtime_lib")"
  [[ -d "$runtime_lib" ]] || die "runtime library directory not found: $runtime_lib"
  export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}:$runtime_lib"
fi

if [[ -n "$keep_config" ]]; then
  config="$keep_config"
  mkdir -p "$(dirname "$config")"
else
  temp_dir="$(mktemp -d)"
  trap 'rm -rf -- "$temp_dir"' EXIT
  config="${temp_dir}/sample.txt"
fi

{
  printf '[network]\n%s\n[input]\n' "$network"
  printf '%s\n' "${inputs[@]}"
  if ((${#goldens[@]})); then
    printf '[golden]\n%s\n' "${goldens[@]}"
  fi
  if ((${#outputs[@]})); then
    printf '[output]\n%s\n' "${outputs[@]}"
  fi
} > "$config"

command=("$vpm_run" -s "$config" -l "$loops" -d "$device" -b "$bypass"
  --show_top5 "$show_top5" --save_txt "$save_txt")
[[ -n "$core" ]] && command+=(-c "$core")
[[ -n "$timeout" ]] && command+=(-t "$timeout")
[[ -n "$layer_profile" ]] && command+=(--layer_profile_dump "$layer_profile")
[[ -n "$preload" ]] && command+=(--preload "$preload")
[[ -n "$op_segment" ]] && command+=(--op_segment "$op_segment")
[[ -n "$layer_dump" ]] && command+=(--layer_dump "$layer_dump")

printf 'Configuration: %s\nCommand:' "$config"
printf ' %q' "${command[@]}"
printf '\n\n'
"${command[@]}"

