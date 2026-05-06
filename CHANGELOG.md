# Changelog

All notable changes to Cascade Scanner are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project adheres to [Semantic Versioning](https://semver.org/).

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
