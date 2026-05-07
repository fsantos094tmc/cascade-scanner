# Cascade Scanner

**Know exactly what local AI your Windows machine can run — in 30 seconds.**

A pure PowerShell hardware assessment tool that scans any Windows workstation and produces a deployment-ready YAML blueprint for running open-source large language models locally with [Ollama](https://ollama.com).

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Platform: Windows](https://img.shields.io/badge/platform-Windows%2010%2F11-blue.svg)]()
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-blue.svg)]()
[![Spec: Cascade v1](https://img.shields.io/badge/spec-Cascade%20v1-green.svg)](docs/SPEC.md)

---

## What It Does

Cascade Scanner answers a question every IT consultant, MSP, and developer asks before deploying local AI: **"What model can this machine actually run, and how fast?"**

In one PowerShell command, it:

- Scans GPU (with VRAM correction for cards Windows under-reports), CPU, RAM, and storage
- Calculates how many model layers fit on the GPU for each candidate model
- Selects the optimal primary model based on hardware
- Generates a YAML deployment blueprint conforming to the [Cascade Deployment Specification v1](docs/SPEC.md)
- Estimates inference speed in tokens per second
- Recommends an upgrade path to unlock the next tier of capability

No installation. No dependencies. No telemetry. One script, one YAML file.

## Quick Start

```powershell
# Clone or download cascade-scanner.ps1, then:
powershell -ExecutionPolicy Bypass -File .\cascade-scanner.ps1
```

That's it. The script outputs a YAML config file in the current directory and prints a deployment recommendation summary to the console.

### Optional flags

```powershell
# Custom output path
.\cascade-scanner.ps1 -OutputPath "C:\my-config.yaml"

# Silent mode (YAML only, no console output)
.\cascade-scanner.ps1 -Silent
```

## Sample Output

See [`examples/sample_config.yaml`](examples/sample_config.yaml) for a full example. Excerpt:

```yaml
hardware:
  gpu:
    name: "NVIDIA GeForce RTX 4060 Ti"
    vram_mb: 16384
    cuda_available: true
  cpu:
    cores: 12
    threads: 24
  ram_gb: 32

ollama:
  primary_model: "llama3.1:8b-instruct-q4_K_M"
  inference_mode: "full-gpu"
  num_gpu_layers: 32
  environment:
    OLLAMA_NUM_GPU: "32"
    OLLAMA_NUM_THREAD: "22"

performance:
  estimated_tokens_per_sec: "25-45 t/s"

upgrade_path: "Current GPU sufficient. Dual-GPU setup needed for 70B full-GPU inference."
```

## How It Works

The scanner uses pure Windows Management Instrumentation (WMI) queries — no external dependencies, no installs, no admin rights required (most cases).

1. **GPU detection** — Queries `Win32_VideoController`, ranks adapters by VRAM, filters out virtual/Microsoft display drivers
2. **VRAM correction** — Cross-references GPU model name against a known-VRAM lookup table (Windows under-reports VRAM on Turing/Ampere/Ada cards via WMI)
3. **CPU + RAM + storage** — Standard `Win32_Processor`, `Win32_ComputerSystem`, `Win32_LogicalDisk` queries
4. **Model fit calculation** — For each candidate model, computes `floor(usable_vram_mb / mb_per_layer)`, capped at the model's total layer count
5. **Primary model selection** — Decides between `phi3:mini`, `mistral:7b`, and `llama3.1:8b` based on RAM and free disk space tiers
6. **YAML emission** — Writes the result conforming to the Cascade Deployment Spec v1

## The Cascade Deployment Spec

This scanner is the reference implementation of the **Cascade Deployment Specification** — an open standard for describing local AI deployments on Windows. The full spec is documented in [`docs/SPEC.md`](docs/SPEC.md).

If you're building a deployer, dashboard, or alternative scanner that produces or consumes this format, your tool can interoperate with any other Cascade-spec-compliant software.

## Why This Exists

Most "how to run local AI" guides give you commands to install Ollama. None of them tell you what model your specific hardware can run, how to tune Ollama for your CPU/GPU split, or what an upgrade actually unlocks. The math gets messy — VRAM minus headroom, divided by megabytes-per-layer at your chosen quantization, capped by total layers, and Windows lies about VRAM on consumer cards.

Cascade Scanner encodes that math so you don't have to. We open-sourced it because the assessment shouldn't be the moat — the **deployment, workflows, and ongoing operation** are. If you want to run the assessment yourself and self-deploy, this tool is yours, free, forever.

## Upgrade Path: Cascade Service

Cascade Scanner is the free entry point to the **Cascade Service** by Fourier Systems — a same-day, fully-managed local AI deployment for regulated small businesses (law firms, medical offices, financial advisors, accounting firms).

The Service includes everything the scanner identifies plus:

- Full Ollama + Open WebUI + Flowise + n8n stack deployment
- Five pre-built business automation workflows (document intake, financial briefings, client inquiry routing, competitive research, invoice processing)
- NVIDIA NIM cloud overflow integration
- Cascade Certification compliance attestation document
- Optional NVIDIA performance tier (vLLM, RAPIDS, Triton, NIM containers)

If you're a regulated SMB looking for managed local AI, [contact Fourier Systems](#about-fourier-systems).

## Companion Tools

The repository includes a small set of related utilities under [`tools/`](tools/):

- **[Voice Renderer](tools/voice-renderer/)** — render plain-text files (transcripts, memos, briefings) to MP3 using Microsoft Edge's free neural TTS voices. Originally built to generate the Fourier Systems voice memo archive; works on any folder of `.txt` files.

  ```bash
  pip install edge-tts
  python tools/voice-renderer/voice_renderer.py /path/to/transcripts --voice en-US-AriaNeural
  ```

## Contributing

Issues and pull requests welcome. See [`CONTRIBUTING.md`](CONTRIBUTING.md) for guidelines.

Areas where contributions are especially helpful:
- Additional GPU model entries for the VRAM correction table
- New model definitions in the model reference data block
- Linux/macOS port of the scanner (would require a different WMI replacement)
- PDF report generator (consumes the YAML, produces a branded report)

## License

MIT — see [`LICENSE`](LICENSE).

## About Fourier Systems

Fourier Systems (17630646 Canada Inc) is a Toronto-based technology services company specializing in local AI deployments for regulated small businesses. We build the Cascade Service: hardware-optimized, security-audited, on-premise AI for organizations that cannot put their data in the cloud.

- **Website:** _coming soon_
- **Contact:** _coming soon_
- **Cascade Service:** From $800 deployment + $99/month support

---

*Cascade Scanner is the open-source front door to the Cascade Service. Run it free, self-deploy, or upgrade to a managed deployment when you're ready.*
