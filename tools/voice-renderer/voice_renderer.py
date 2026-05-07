"""
voice_renderer.py
Render plain-text files to MP3 using Microsoft Edge's free neural TTS voices.

This tool was built for the Fourier Systems voice archive but works on any
folder of .txt files. Each text file becomes a same-named .mp3 in the output
directory.

License: MIT (same as cascade-scanner)
"""

from __future__ import annotations

import argparse
import asyncio
import os
import sys
from pathlib import Path

try:
    import edge_tts
except ImportError:
    print("ERROR: edge-tts not installed. Run: pip install edge-tts", file=sys.stderr)
    sys.exit(1)


DEFAULT_VOICE = "en-US-AriaNeural"
HEADER_MARKER = "=========================================================\n"


def strip_header(raw: str, marker: str = HEADER_MARKER) -> str:
    """Optionally drop everything before a separator line.

    The Fourier Systems voice archive uses a metadata header above a
    `=====...` separator line. Anything below that line is the spoken body.
    Pass --no-strip-header to disable this and render the entire file.
    """
    idx = raw.find(marker)
    if idx == -1:
        return raw.strip()
    return raw[idx + len(marker):].strip()


async def render_one(txt_path: Path, mp3_path: Path, voice: str, strip: bool) -> None:
    raw = txt_path.read_text(encoding="utf-8")
    body = strip_header(raw) if strip else raw.strip()

    if not body:
        print(f"[skip] {txt_path.name} - empty body after strip", file=sys.stderr)
        return

    print(f"[render] {txt_path.name} ({len(body)} chars) -> {mp3_path.name}")
    communicate = edge_tts.Communicate(body, voice)
    await communicate.save(str(mp3_path))


async def render_all(args: argparse.Namespace) -> None:
    in_dir = Path(args.input_dir).resolve()
    out_dir = Path(args.output_dir or args.input_dir).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    if not in_dir.exists():
        print(f"ERROR: input directory not found: {in_dir}", file=sys.stderr)
        sys.exit(1)

    txt_files = sorted(in_dir.glob("*.txt"))
    if not txt_files:
        print(f"No .txt files found in {in_dir}", file=sys.stderr)
        sys.exit(1)

    rendered = 0
    skipped = 0
    for txt in txt_files:
        mp3 = out_dir / f"{txt.stem}.mp3"
        if mp3.exists() and not args.force:
            print(f"[skip] {mp3.name} already exists (use --force to overwrite)")
            skipped += 1
            continue
        await render_one(txt, mp3, args.voice, not args.no_strip_header)
        rendered += 1

    print(f"\nDone. Rendered: {rendered}. Skipped: {skipped}. Output: {out_dir}")


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Render .txt files to .mp3 using Microsoft Edge neural TTS.",
        epilog="Requires: pip install edge-tts",
    )
    parser.add_argument(
        "input_dir",
        nargs="?",
        default=".",
        help="Directory containing .txt files (default: current directory)",
    )
    parser.add_argument(
        "-o", "--output-dir",
        help="Output directory for .mp3 files (default: same as input)",
    )
    parser.add_argument(
        "-v", "--voice",
        default=DEFAULT_VOICE,
        help=f"Edge TTS voice (default: {DEFAULT_VOICE}). Run --list-voices to see options.",
    )
    parser.add_argument(
        "--force",
        action="store_true",
        help="Re-render files even if .mp3 already exists",
    )
    parser.add_argument(
        "--no-strip-header",
        action="store_true",
        help="Render the entire .txt file instead of stripping content above the '=====' separator",
    )
    parser.add_argument(
        "--list-voices",
        action="store_true",
        help="List all available Edge TTS voices and exit",
    )
    args = parser.parse_args()

    if args.list_voices:
        async def _list():
            voices = await edge_tts.list_voices()
            for v in voices:
                print(f"{v['ShortName']:30} {v['Gender']:6} {v['Locale']:8} {v.get('FriendlyName', '')}")
        asyncio.run(_list())
        return

    asyncio.run(render_all(args))


if __name__ == "__main__":
    main()
