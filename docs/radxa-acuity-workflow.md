# Radxa Cubie Acuity workflow

Source: [Radxa ACUITY Toolkit usage example](https://docs.radxa.com/en/cubie/a7s/app-dev/npu-dev/cubie-acuity-usage).

This is a concise, repository-oriented adaptation of the Radxa guide. It covers
MobileNetV2 trained on ImageNet in Keras format and targets the VIP9000 NPU
family.

## Target selection

| Boards | SoC | NPU version | NPU software |
| --- | --- | --- | --- |
| Cubie A5E | T527 | `v2` | v1.13 |
| Cubie A7A, A7Z, A7S | A733 | `v3` | v2.0 |

The NPU version selects the Vivante simulator configuration. `v2` maps to
`VIP9000NANOSI_PLUS_PID0X10000016`; `v3` maps to
`VIP9000NANODI_PLUS_PID0X1000003B`.

## Required model inputs

The `MobileNetV2_Imagenet` directory contains:

- `MobileNetV2_Imagenet.h5`: source Keras model.
- `MobileNetV2_Imagenet_inputmeta.yml`: input preprocessing configuration.
- `MobileNetV2_Imagenet_postprocess_file.yml`: output processing configuration.
- `dataset.txt`: calibration image list.
- `inputs_outputs.txt`: optional input/output node arguments used during import.
- `space_shuttle_224x224.jpg`: example calibration and inference input.

For conventional ImageNet preprocessing on byte-valued RGB input, the guide
uses:

```yaml
mean:
  - 123.675
  - 116.28
  - 103.53
scale:
  - 0.01712
  - 0.01751
  - 0.01743
```

These values implement `(pixel - mean) * scale`, derived from ImageNet mean
`[0.485, 0.456, 0.406]` and standard deviation
`[0.229, 0.224, 0.225]`.

## Conversion stages

1. **Import** parses the Keras graph and weights into Acuity `.json` and
   `.data` files, and can generate input/postprocessing templates.
2. **Quantize** consumes the calibration dataset and generates a `.quantize`
   file.
3. **Inference** runs the float or quantized representation on the CPU so its
   Top-5 results can be checked before export.
4. **Export** creates a cross-platform OpenVX project. Quantized exports also
   produce an `_nbg_unify` project containing `network_binary.nb`.
5. **Simulate** builds `makefile.linux`, loads the Vivante simulator libraries,
   and executes the generated runner with its model data and test image.
6. **Deploy** copies `network_binary.nb` to the board for `vpm_run` or an
   application using the AWNN API.

## Quantization choices

| CLI choice | Acuity qtype | Quantizer | Notes |
| --- | --- | --- | --- |
| `float` | float | none | No quantization; exported project is named `fp16` |
| `uint8` | uint8 | asymmetric affine | Fast, but the guide's single sample loses accuracy |
| `int16` | int16 | dynamic fixed point | Higher precision |
| `pcq` | int8 | per-channel symmetric affine | Good accuracy in the guide's sample |
| `bf16` | qbfloat16 | qbfloat16 | Broad dynamic range |

The guide reports that its space-shuttle test image is classified correctly by
float, PCQ, and INT16, while UINT8 produces an incorrect Top-1 result. That
single example is a smoke test, not a full accuracy evaluation; validate against
a representative ImageNet validation set before selecting a production format.

Do not quantize a source model that is already quantized.

## Generated projects

For a PCQ export:

```text
MobileNetV2_Imagenet/wksp/
├── MobileNetV2_Imagenet_pcq/
└── MobileNetV2_Imagenet_pcq_nbg_unify/
    └── network_binary.nb
```

The OpenVX project performs hardware JIT compilation when initialized. NBG is
precompiled machine code, so it has lower initialization overhead and is the
artifact normally copied to the board. Simulation time is not representative
of actual NPU latency.

