# Changelog

All notable changes to Cascade Scanner are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project adheres to [Semantic Versioning](https://semver.org/).

## [1.1.0-beta.1] - 2026-05-16

### Fixed
- **VRAM detection rewritten to use registry QWORD as primary source.**
  `Win32_VideoController.AdapterRAM` is a `uint32` and silently overflows for any GPU
  with more than 4 GB, returning ~4 GB for a 24 GB card. The registry key
  `HardwareInformation.qwMemorySize` is a 64-bit value and does not overflow.
  The existing model-name correction table is retained as a fallback for machines
  where the registry key is absent or the driver is not installed.
- **Corrected per-layer VRAM estimates for all six models.**
  Previous values were derived from parameter counts and were 35–52 % too low for
  most models, causing the scanner to recommend more GPU layers than actually fit in
  VRAM (leading to silent CPU fallback or OOM). Values are now derived from
  `ceil(GGUF file size in MB / layer count)`, which matches actual loaded weight size:

  | Model | Old MB/layer | New MB/layer | Source |
  |---|---|---|---|
  | phi3:mini | 65 | 70 | 2.2 GB / 32 L |
  | mistral:7b-instruct-q4_K_M | 95 | 130 | 4.1 GB / 32 L |
  | llama3.1:8b-instruct-q4_K_M | 110 | 155 | 4.9 GB / 32 L |
  | llama3.1:13b-q4_K_M | 180 | 200 | 7.9 GB / 40 L |
  | llama3.1:34b-q4_K_M | 450 | 410 | 19.5 GB / 48 L |
  | llama3.1:70b-q4_K_M | 580 | 490 | 39 GB / 80 L |

- **VRAM headroom increased from 15 % to 25 %.**
  15 % is only sufficient at short context lengths (≤ 4K tokens). At 32K tokens
  (Llama 3.1's default context window), KV cache can consume 40–80 % of the weight
  footprint. 25 % is a safer conservative floor for general-purpose recommendations.
- **Correction table expanded and ordered by specificity.**
  Added AMD RX 6000/7000 and Intel Arc entries. Entries are now ordered
  most-specific first (e.g. `RTX 4060 Ti 16GB` before `RTX 4060 Ti` before `RTX 4060`)
  so that partial-match shadowing cannot produce wrong VRAM values.

## [1.0.0] - 2026-05-06

### Added
- Initial public release
- Pure PowerShell hardware scanner for Windows 10 / 11
- VRAM correction lookup table for common NVIDIA consumer GPUs (1650 through 4090)
- GPU layer math for `phi3:mini`, `mistral:7b`, `llama3.1:8b`, `llama3.1:13b`, `llama3.1:34b`, `llama3.1:70b`
- YAML output conforming to Cascade Deployment Spec v1
- Inference mode classification (`full-gpu` / `hybrid-gpu-cpu` / `cpu-only`)
- Stack tier selection based on RAM thresholds
- NVIDIA NIM cloud fallback configuration with compliance note
- Upgrade path recommendation
- Console summary output with `-Silent` flag for headless usage
