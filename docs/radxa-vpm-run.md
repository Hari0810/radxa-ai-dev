# Radxa `vpm_run` workflow

Source: [Radxa NPU model test tool: vpm_run](https://docs.radxa.com/en/cubie/a7s/app-dev/npu-dev/cubie-vpm-run).

`vpm_run` is an on-device test runner for NBG models on Allwinner T527 and A733
SoCs. It uses the VIPLite network API, accepts arbitrary properly deployed NBG
files, and includes basic Top-5 postprocessing. It is useful for validation and
benchmarking before integrating a model through AWNN.

## Platform mapping

| Board/SoC | Build value | NPU generation | Runtime libraries |
| --- | --- | --- | --- |
| A733 (Cubie A7A/A7Z/A7S) | `AI_SDK_PLATFORM=a733` | v3 | v2.0 |
| T527 (Cubie A5E) | `AI_SDK_PLATFORM=t527` | v2 | v1.13 |

Build `vpm_run` on the ARM board from the Radxa `ai-sdk` checkout. The repository
script wraps the guide's `make` and `make install` commands:

```bash
./targets/lux/build_vpm_run.sh \
  --sdk-root "$HOME/ai-sdk" \
  --platform a733
```

The default staging prefix is `$HOME/.local/vpm-run`. This avoids requiring
root access. The utility is installed below
`$HOME/.local/vpm-run/etc/npu/vpm_run/`.

## Sample configuration

`vpm_run` reads one or more tasks from a tagged text file:

```text
[network]
/absolute/path/network_binary.nb
[input]
/absolute/path/input_0.tensor
/absolute/path/input_1.tensor
[golden]
/absolute/path/expected_output_0.dat
[output]
/absolute/path/actual_output_0.dat
```

- `[network]` identifies the NBG model.
- `[input]` lists inputs in model order. Inputs must be `.tensor` files from
  Acuity inference or `.dat` files from Vivante IDE simulation.
- `[golden]` is optional. `vpm_run` performs a binary comparison and reports
  pass or exits on a mismatch.
- `[output]` is optional and provides output destinations.
- Another `[network]` begins another task.

The repository runner generates this file safely from command-line arguments:

```bash
./targets/lux/run_vpm.sh \
  --network ~/models/MobileNetV2_Imagenet_pcq.nb \
  --input ~/models/input.tensor \
  --vpm-run ~/.local/vpm-run/etc/npu/vpm_run/vpm_run \
  --runtime-lib ~/ai-sdk/viplite-tina/lib/aarch64-none-linux-gnu/v2.0 \
  --loops 10
```

## Runtime controls

| Option | Meaning |
| --- | --- |
| `-l` | Number of network iterations |
| `-d` | NPU device index |
| `-c` | Starting core index |
| `-t` | Timeout in milliseconds |
| `-b 1` | Bypass output saving and Top-5 display |
| `--show_top5 1` | Display Top-5 when bypass is disabled |
| `--save_txt 1` | Save text output when bypass is disabled |
| `--layer_profile_dump 1` | Enable NPD layer profiling |
| `--preload 1` | Preload coefficients into VIP SRAM |
| `--op_segment 10,20` | Run only operations 10 through 20 |
| `--layer_dump -1` | Dump every layer; indices select specific layers |

Use several iterations for stable timing. The tool reports graph creation,
preparation, execution time, profile inference time, and cycle count. Those
measurements are board results, unlike the much slower x86 Vivante simulation.

