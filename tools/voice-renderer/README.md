# Voice Renderer

A tiny companion tool to render plain-text files to MP3 using Microsoft Edge's free neural text-to-speech voices.

Originally built to generate the Fourier Systems voice memo archive (founder reasoning documents narrated for hands-free playback in the car), but it works on any folder of `.txt` files.

## Quick Start

```bash
# Install the only dependency
pip install edge-tts

# Render every .txt in the current directory to .mp3
python voice_renderer.py

# Render a specific folder
python voice_renderer.py /path/to/transcripts

# Custom voice
python voice_renderer.py /path/to/transcripts --voice en-US-GuyNeural

# List all available voices
python voice_renderer.py --list-voices
```

## What It Does

For every `*.txt` file in the input directory, the tool produces a `*.mp3` of the same name. By default it uses **`en-US-AriaNeural`** (warm, professional female voice), but Edge TTS exposes hundreds of voices in dozens of languages — see `--list-voices`.

Examples:

| Voice | Description |
|---|---|
| `en-US-AriaNeural` | Default. Warm, conversational female. |
| `en-US-GuyNeural` | Confident male. |
| `en-US-JennyNeural` | Friendly female narrator. |
| `en-CA-ClaraNeural` | Canadian female. |
| `en-GB-SoniaNeural` | British female. |

## Header Stripping (Fourier Systems Convention)

The voice archive uses a metadata header above a separator line. Anything above the line is treated as document metadata; only the content below the line is spoken.

Example transcript file:

```
THE LAUNCH KEYNOTE
Voice: en-US-AriaNeural
Generated: 2026-05-06
Length: ~12 minutes spoken

=========================================================

In 2026, every small business in this country has the same problem...
[the actual spoken content goes here]
```

The tool finds the `=====...` separator and renders only what comes after it. To disable this behaviour and render the entire file verbatim, pass `--no-strip-header`.

## CLI Reference

```text
usage: voice_renderer.py [-h] [-o OUTPUT_DIR] [-v VOICE] [--force]
                         [--no-strip-header] [--list-voices]
                         [input_dir]

positional arguments:
  input_dir             Directory containing .txt files (default: .)

options:
  -o, --output-dir      Output directory for .mp3 files (default: same as input)
  -v, --voice           Edge TTS voice (default: en-US-AriaNeural)
  --force               Re-render files even if .mp3 already exists
  --no-strip-header     Render the entire .txt file instead of stripping
                        content above the '=====' separator
  --list-voices         List all available Edge TTS voices and exit
```

## Behaviour

- **Idempotent** — by default, files where the `.mp3` already exists are skipped. Use `--force` to re-render.
- **No API key required** — Edge TTS is free and works without authentication.
- **No telemetry** — the script does not phone home or log usage.
- **Offline after first use** — Edge TTS streams audio from Microsoft's CDN, so an internet connection is required during rendering.

## Why This Exists

For founders, executives, and operators who want their own writing read back to them — for review, for memorization, for podcast-style commute consumption — manually copy-pasting into a TTS tool every time is tedious. Drop your text files in a folder, run one command, get an MP3 archive you can play on any device.

The Fourier Systems team uses this to convert long-form strategic memos into ~5–15 minute audio briefings. The full archive of 10 paired text + MP3 documents was built with this tool.

## License

MIT — same as the parent repository. See [`../../LICENSE`](../../LICENSE).
