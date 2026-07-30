# NPU model workspace

This repository coordinates MobileNetV2 ImageNet conversion in the Acuity
container, validation with the Vivante simulator, and later deployment to the
Lux board.

The detailed Radxa guide adaptations are:

- [`docs/radxa-acuity-workflow.md`](docs/radxa-acuity-workflow.md)
- [`docs/radxa-vpm-run.md`](docs/radxa-vpm-run.md)

## Prerequisites

- Acuity Toolkit (this container currently has 6.30.22).
- Vivante IDE command tools (this container currently has 5.11.0).
- A checkout of the Radxa example repository:

  ```bash
  git clone https://github.com/ZIFENG278/ai-sdk.git /root/ai-sdk
  ```

- A `MobileNetV2_Imagenet` model directory. You may use the example directory
  from that checkout directly, or copy/link it under `models/`.

The source model and generated artifacts are intentionally ignored because they
are large. Use Git LFS or artifact storage if the team needs to version them.

## 1. Compile

For an A733/Cubie A7S with PCQ (per-channel INT8):

```bash
./scripts/compile_mobilenetv2_imagenet.sh \
  --sdk-root /root/ai-sdk \
  --model-dir /root/ai-sdk/models/MobileNetV2_Imagenet \
  --npu-version v3 \
  --quantization pcq
```

Choose one of `float`, `uint8`, `int16`, `pcq`, or `bf16`. Use `--npu-version
v2` for T527/Cubie A5E. The script imports the Keras model, quantizes it unless
`float` was selected, performs CPU inference, and exports OpenVX plus NBG
projects. `--skip-import` reuses prior import output; `--skip-inference` avoids
the pre-export accuracy smoke test. `--skip-quantization` reuses an existing
quantization artifact after a successful calibration run.

If the container cannot fit NBG generation in memory, add `--openvx-only`.
This omits `--pack-nbg-unify` and produces the normal Vivante simulator project,
but it does not create a deployable `network_binary.nb`.

Review the Top-5 CPU output. For the bundled space-shuttle image, class 812
should be the strongest result in a configuration whose preprocessing and
quantization preserve the reference result.

If Acuity reports an undefined symbol from `torch/lib/libc10_cuda.so`, do not
compile from a shell that has Vivante's `cmdtools/common/lib` ahead of PyTorch
in `LD_LIBRARY_PATH`. The compile wrapper removes that conflicting entry. NBG
generation is also memory-intensive; a bare `Killed` followed by error 35072
indicates an out-of-memory kill, so free memory or add swap before retrying.

## 2. Simulate

Simulate the cross-platform OpenVX project:

```bash
./scripts/simulate_mobilenetv2_imagenet.sh \
  --model-dir /root/ai-sdk/models/MobileNetV2_Imagenet \
  --quantization pcq \
  --format openvx
```

Or exercise the generated NBG project:

```bash
./scripts/simulate_mobilenetv2_imagenet.sh \
  --model-dir /root/ai-sdk/models/MobileNetV2_Imagenet \
  --quantization pcq \
  --format nbg
```

The simulator script sets the Vivante IDE library environment, builds the
generated Linux project, discovers its runner, and invokes it with either the
`.export.data` file or `network_binary.nb` plus the input image. Pass `--input`
to use a different image and `--no-build` to rerun an existing executable.

## 3. Prepare `vpm_run` on Lux

Clone the same Radxa SDK on Lux, then build the utility for the board:

```bash
ssh lux 'git clone https://github.com/ZIFENG278/ai-sdk.git ~/ai-sdk'
rsync -av targets/ lux:~/npu-models/targets/

ssh -t lux '~/npu-models/targets/lux/build_vpm_run.sh \
  --sdk-root ~/ai-sdk \
  --platform a733'
```

Use `--platform t527` for a T527/Cubie A5E. The default installation is staged
under `~/.local/vpm-run`, so root access is not required.

## 4. Run the NBG model on Lux

After CPU and simulator results agree, copy the NBG artifact to Lux:

```bash
rsync -av \
  /root/ai-sdk/models/MobileNetV2_Imagenet/wksp/MobileNetV2_Imagenet_pcq_nbg_unify/network_binary.nb \
  lux:~/models/MobileNetV2_Imagenet_pcq.nb
```

Also copy a preprocessed input tensor generated during Acuity inference:

```bash
rsync -av \
  /root/ai-sdk/models/MobileNetV2_Imagenet/inf/MobileNetV2_Imagenet_pcq/*.tensor \
  lux:~/models/
```

Run on the board:

```bash
ssh -t lux '~/npu-models/targets/lux/run_vpm.sh \
  --network ~/models/MobileNetV2_Imagenet_pcq.nb \
  --input ~/models/INPUT_FILE.tensor \
  --vpm-run ~/.local/vpm-run/etc/npu/vpm_run/vpm_run \
  --runtime-lib ~/ai-sdk/viplite-tina/lib/aarch64-none-linux-gnu/v2.0 \
  --loops 10'
```

Replace `INPUT_FILE.tensor` with the actual Acuity-generated input tensor. The
runner does not accept the original JPEG: `vpm_run` expects an Acuity `.tensor`
or Vivante simulator `.dat` input matching the compiled model.

The runner also supports golden-output comparison, output capture, device/core
selection, timeout, layer profiling, coefficient preload, operation ranges, and
layer dumps. Run `targets/lux/run_vpm.sh --help` for all flags.
