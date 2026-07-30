#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
  cat <<'EOF'
Import, optionally quantize, check, and export MobileNetV2 ImageNet with Acuity.

Usage:
  compile_mobilenetv2_imagenet.sh [options]

Options:
  -m, --model-dir DIR       Model directory (default: models/MobileNetV2_Imagenet)
  -q, --quantization TYPE   float, uint8, int16, pcq, or bf16 (default: pcq)
  -n, --npu-version VER     v2 for T527 or v3 for A733 (default: v3)
  -s, --sdk-root DIR        Radxa ai-sdk checkout (or set AI_SDK_ROOT)
      --skip-import         Reuse existing .json/.data imported model
      --skip-quantization   Reuse an existing .quantize file
      --skip-inference      Do not run Acuity CPU inference before export
      --openvx-only         Export a simulator project without generating NBG
  -h, --help                Show this help

The model directory basename and source filename stem must both be
MobileNetV2_Imagenet, as expected by the Radxa example wrappers.
EOF
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
model_dir="${repo_root}/models/MobileNetV2_Imagenet"
quantization="pcq"
npu_version="v3"
sdk_root="${AI_SDK_ROOT:-}"
skip_import=0
skip_quantization=0
skip_inference=0
openvx_only=0

while (($#)); do
  case "$1" in
    -m|--model-dir) model_dir="${2:?missing value for $1}"; shift 2 ;;
    -q|--quantization) quantization="${2:?missing value for $1}"; shift 2 ;;
    -n|--npu-version) npu_version="${2:?missing value for $1}"; shift 2 ;;
    -s|--sdk-root) sdk_root="${2:?missing value for $1}"; shift 2 ;;
    --skip-import) skip_import=1; shift ;;
    --skip-quantization) skip_quantization=1; shift ;;
    --skip-inference) skip_inference=1; shift ;;
    --openvx-only) openvx_only=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

case "$quantization" in
  float|uint8|int16|pcq|bf16) ;;
  *) die "unsupported quantization '$quantization' (use float, uint8, int16, pcq, or bf16)" ;;
esac
case "$npu_version" in
  v2|v3) ;;
  *) die "unsupported NPU version '$npu_version' (use v2 for T527 or v3 for A733)" ;;
esac

[[ -n "$sdk_root" ]] || die "set AI_SDK_ROOT or pass --sdk-root /path/to/ai-sdk"
sdk_root="$(realpath "$sdk_root")"
model_dir="$(realpath "$model_dir")"
scripts_dir="${sdk_root}/scripts"
model_name="$(basename "$model_dir")"

[[ "$model_name" == "MobileNetV2_Imagenet" ]] ||
  die "expected model directory basename MobileNetV2_Imagenet, got '$model_name'"
[[ -f "${scripts_dir}/pegasus_setup.sh" ]] || die "not a compatible ai-sdk checkout: $sdk_root"
[[ -f "${model_dir}/${model_name}.h5" ]] ||
  die "missing Keras model: ${model_dir}/${model_name}.h5"
[[ -f "${model_dir}/${model_name}_inputmeta.yml" ]] ||
  die "missing input metadata: ${model_dir}/${model_name}_inputmeta.yml"
[[ -f "${model_dir}/dataset.txt" ]] || die "missing calibration list: ${model_dir}/dataset.txt"

export ACUITY_PATH="${ACUITY_PATH:-/root/acuity-toolkit-whl-6.30.22/bin}"
export VIV_SDK="${VIV_SDK:-/root/Vivante_IDE/VivanteIDE5.11.0/cmdtools}"
[[ -e "${ACUITY_PATH}/pegasus" || -e "${ACUITY_PATH}/pegasus.py" ]] ||
  die "Pegasus not found below ACUITY_PATH=$ACUITY_PATH"
[[ -d "$VIV_SDK" ]] || die "Vivante command tools not found at VIV_SDK=$VIV_SDK"

# Vivante IDE ships its own libc10.so. If its common/lib remains in
# LD_LIBRARY_PATH after a manual simulator session, it shadows PyTorch's
# matching libc10.so and makes Acuity fail while importing libc10_cuda.so.
if [[ -n "${LD_LIBRARY_PATH:-}" ]]; then
  clean_library_path=""
  IFS=: read -r -a library_paths <<< "$LD_LIBRARY_PATH"
  for library_path in "${library_paths[@]}"; do
    [[ -z "$library_path" ]] && continue
    [[ "$library_path" == "${VIV_SDK}/common/lib" ]] && continue
    clean_library_path+="${clean_library_path:+:}${library_path}"
  done
  export LD_LIBRARY_PATH="$clean_library_path"
fi

# NBG generation can consume several GiB. Warn early when host memory and swap
# are already tight; the kernel otherwise terminates gen_nbg with only "Killed".
available_kib="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
swap_free_kib="$(awk '/^SwapFree:/ {print $2}' /proc/meminfo)"
if ((available_kib + swap_free_kib < 3 * 1024 * 1024)); then
  printf 'warning: less than 3 GiB of memory+swap is available; NBG export may be OOM-killed\n' >&2
fi

# The upstream scripts expect to be invoked from the parent of MODEL_DIR.
cd -- "$(dirname "$model_dir")"
model_arg="${model_name}/"

# Sets VSIMULATOR_CONFIG and VSIMULATOR_SHADER_CORE_COUNT for the target NPU.
# shellcheck disable=SC1090
source "${scripts_dir}/pegasus_setup.sh" "$npu_version"
if ((openvx_only == 1)); then
  unset VSIMULATOR_CONFIG
fi

if ((skip_import == 0)); then
  "${scripts_dir}/pegasus_import.sh" "$model_arg"
fi
[[ -s "${model_dir}/${model_name}.json" ]] ||
  die "Acuity import failed: ${model_name}.json was not created (the upstream wrapper may still exit 0)"
[[ -s "${model_dir}/${model_name}.data" ]] ||
  die "Acuity import failed: ${model_name}.data was not created (the upstream wrapper may still exit 0)"

if [[ "$quantization" != "float" && "$skip_quantization" == 0 ]]; then
  "${scripts_dir}/pegasus_quantize.sh" "$model_arg" "$quantization"
fi
if [[ "$quantization" != "float" ]]; then
  [[ -s "${model_dir}/${model_name}_${quantization}.quantize" ]] ||
    die "Acuity quantization failed: ${model_name}_${quantization}.quantize was not created"
fi

if ((skip_inference == 0)); then
  "${scripts_dir}/pegasus_inference.sh" "$model_arg" "$quantization"
  if [[ "$quantization" == "float" ]]; then
    inference_output="${model_dir}/inf/${model_name}_non-quantized"
  else
    inference_output="${model_dir}/inf/${model_name}_${quantization}"
  fi
  [[ -d "$inference_output" ]] ||
    die "Acuity inference failed: output directory was not created at $inference_output"
fi

"${scripts_dir}/pegasus_export_ovx.sh" "$model_arg" "$quantization"

if [[ "$quantization" == "float" ]]; then
  output="${model_dir}/wksp/${model_name}_fp16"
else
  output="${model_dir}/wksp/${model_name}_${quantization}"
fi
[[ -d "$output" ]] ||
  die "Acuity export failed: OpenVX project was not created at $output"
if [[ "$quantization" != "float" && "$openvx_only" == 0 ]]; then
  [[ -d "${output}_nbg_unify" ]] ||
    die "Acuity export failed: NBG project was not created at ${output}_nbg_unify"
fi

printf '\nExport complete.\nOpenVX project: %s\n' "$output"
if [[ "$quantization" != "float" && "$openvx_only" == 0 ]]; then
  printf 'NBG project:    %s_nbg_unify\n' "$output"
fi
