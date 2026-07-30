#!/usr/bin/env bash
set -Eeuo pipefail

usage() {
  cat <<'EOF'
Build and install Radxa's vpm_run utility on the Lux board.

Usage:
  build_vpm_run.sh --sdk-root DIR [options]

Options:
  -s, --sdk-root DIR       Radxa ai-sdk checkout (or set AI_SDK_ROOT)
  -p, --platform SOC       a733 or t527 (default: a733)
  -i, --install-prefix DIR Install staging root (default: $HOME/.local/vpm-run)
      --clean              Run make clean before building
  -h, --help               Show this help

Run this script on the target board, not in the x86 Acuity container.
EOF
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

sdk_root="${AI_SDK_ROOT:-}"
platform="a733"
install_prefix="${HOME}/.local/vpm-run"
clean=0

while (($#)); do
  case "$1" in
    -s|--sdk-root) sdk_root="${2:?missing value for $1}"; shift 2 ;;
    -p|--platform) platform="${2:?missing value for $1}"; shift 2 ;;
    -i|--install-prefix) install_prefix="${2:?missing value for $1}"; shift 2 ;;
    --clean) clean=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

case "$platform" in
  a733|t527) ;;
  *) die "unsupported platform '$platform' (use a733 or t527)" ;;
esac
[[ -n "$sdk_root" ]] || die "set AI_SDK_ROOT or pass --sdk-root /path/to/ai-sdk"
sdk_root="$(realpath "$sdk_root")"
example_dir="${sdk_root}/examples/vpm_run"
[[ -f "${example_dir}/Makefile" ]] || die "vpm_run Makefile not found under $sdk_root"

mkdir -p "$install_prefix"
install_prefix="$(realpath "$install_prefix")"

if ((clean == 1)); then
  make -C "$example_dir" clean AI_SDK_PLATFORM="$platform"
fi
make -C "$example_dir" AI_SDK_PLATFORM="$platform"
make -C "$example_dir" install \
  AI_SDK_PLATFORM="$platform" \
  INSTALL_PREFIX="$install_prefix"

case "$platform" in
  a733) npu_version="v3"; npu_software="v2.0" ;;
  t527) npu_version="v2"; npu_software="v1.13" ;;
esac

cat <<EOF

vpm_run installed successfully.
Platform:      $platform
NPU version:   $npu_version
NPU software:  $npu_software
Executable:    $install_prefix/etc/npu/vpm_run/vpm_run
Runtime libs:  $sdk_root/viplite-tina/lib/aarch64-none-linux-gnu/$npu_software
EOF

