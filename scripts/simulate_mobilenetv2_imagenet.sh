#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
  cat <<'EOF'
Build and run a generated MobileNetV2 ImageNet project in Vivante IDE.

Usage:
  simulate_mobilenetv2_imagenet.sh [options]

Options:
  -m, --model-dir DIR       Model directory (default: models/MobileNetV2_Imagenet)
  -q, --quantization TYPE   float, uint8, int16, pcq, or bf16 (default: pcq)
  -f, --format FORMAT       openvx or nbg (default: openvx)
  -i, --input FILE          Input image (default: space_shuttle_224x224.jpg)
  -e, --executable FILE     Override generated executable discovery
      --no-build            Run without invoking make first
  -h, --help                Show this help
EOF
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
model_dir="${repo_root}/models/MobileNetV2_Imagenet"
quantization="pcq"
format="openvx"
input=""
executable=""
build=1

while (($#)); do
  case "$1" in
    -m|--model-dir) model_dir="${2:?missing value for $1}"; shift 2 ;;
    -q|--quantization) quantization="${2:?missing value for $1}"; shift 2 ;;
    -f|--format) format="${2:?missing value for $1}"; shift 2 ;;
    -i|--input) input="${2:?missing value for $1}"; shift 2 ;;
    -e|--executable) executable="${2:?missing value for $1}"; shift 2 ;;
    --no-build) build=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

case "$quantization" in
  float|uint8|int16|pcq|bf16) ;;
  *) die "unsupported quantization '$quantization'" ;;
esac
case "$format" in
  openvx|nbg) ;;
  *) die "unsupported format '$format' (use openvx or nbg)" ;;
esac
[[ "$format" != "nbg" || "$quantization" != "float" ]] ||
  die "the Radxa export pipeline does not generate an NBG project for float"

model_dir="$(realpath "$model_dir")"
model_name="$(basename "$model_dir")"
input="${input:-${model_dir}/space_shuttle_224x224.jpg}"
input="$(realpath "$input")"

if [[ "$quantization" == "float" ]]; then
  suffix="fp16"
else
  suffix="$quantization"
fi
project="${model_dir}/wksp/${model_name}_${suffix}"
[[ "$format" == "nbg" ]] && project="${project}_nbg_unify"

[[ -d "$project" ]] || die "generated project not found: $project (run the compile script first)"
[[ -f "$input" ]] || die "input image not found: $input"

vivante_root="${VIVANTE_IDE_ROOT:-/root/Vivante_IDE/VivanteIDE5.11.0}"
export USE_IDE_LIB=1
export VIVANTE_SDK_DIR="${vivante_root}/cmdtools/vsimulator"
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}:${vivante_root}/cmdtools/common/lib:${vivante_root}/cmdtools/vsimulator/lib"
unset VSI_USE_IMAGE_PROCESS || true
[[ -d "$VIVANTE_SDK_DIR" ]] || die "Vivante simulator not found: $VIVANTE_SDK_DIR"

if ((build == 1)); then
  make -C "$project" -f makefile.linux
fi

if [[ -z "$executable" ]]; then
  executable="$(find "$project" -maxdepth 1 -type f -perm /111 \
    ! -name '*.sh' ! -name 'makefile*' ! -name 'gen_nbg' -print -quit)"
fi
[[ -n "$executable" && -x "$executable" ]] ||
  die "could not locate the generated executable; pass --executable FILE"

if [[ "$format" == "nbg" ]]; then
  model_data="${project}/network_binary.nb"
else
  model_data="${project}/${model_name}_${suffix}.export.data"
fi
[[ -f "$model_data" ]] || die "generated model data not found: $model_data"

printf 'Project: %s\nExecutable: %s\nModel data: %s\nInput: %s\n\n' \
  "$project" "$executable" "$model_data" "$input"
(cd -- "$project" && "$executable" "$model_data" "$input")
