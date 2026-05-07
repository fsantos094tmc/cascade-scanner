# Contributing to Cascade Scanner

Thanks for your interest in improving Cascade Scanner. This is a small, focused tool — pull requests should keep it that way.

## Ground rules

1. **Stay PowerShell-pure on the Windows scanner.** No Python, no .NET assemblies, no external CLI dependencies for `cascade-scanner.ps1`. The whole point is "one script, no installs." Companion utilities under `tools/` may use other languages where appropriate (e.g. the Python voice renderer).
2. **Keep the YAML output spec-compliant.** If you change the output, update [`docs/SPEC.md`](docs/SPEC.md) and bump `spec_version`.
3. **Backwards compatibility matters.** Other tools consume this YAML. Adding optional fields is fine. Removing fields or changing semantics requires a major version bump.

## Areas where contributions are welcome

### High value
- **Additional GPU model entries** in the VRAM correction table. WMI under-reports VRAM on most consumer GPUs. The more known models we cover, the more accurate scans become.
- **New model definitions** in `$ModelData`. Add layer math for newer Ollama-compatible models (Qwen, Gemma, DeepSeek, etc.).
- **Linux/macOS port.** A Bash or Python implementation that produces the same YAML format. Lives in a sibling `cascade-scanner-posix` repo or a `scanners/` subdirectory — discuss first.

### Medium value
- **PDF report generator** that consumes the YAML and produces a branded report. Could be a separate companion tool.
- **JSON output mode** (`-Format json`) as an alternative to YAML for tools that prefer it.
- **Better unit detection** — handle edge cases like multi-GPU systems, eGPUs, and integrated+discrete configurations.

### Documentation
- More worked examples in `examples/` covering different hardware classes
- Translations of `README.md`
- Tutorials for using the YAML output to drive a manual deployment

## How to submit a change

1. Fork the repo
2. Create a feature branch (`git checkout -b feature/your-change`)
3. Make your change. Test on at least one Windows machine.
4. If your change affects output, regenerate `examples/sample_config.yaml`
5. Open a pull request with a clear description of what changed and why

## Testing

There is no automated test suite (yet). Manual smoke test:

```powershell
.\cascade-scanner.ps1 -OutputPath ".\test.yaml"
# Inspect test.yaml — should match the spec in docs/SPEC.md
```

If you contribute a test harness, that would be welcome.

## Code style

- 4-space indentation
- Camel case for variables (`$ModelData`, `$VRAM_MB`)
- Verb-Noun for functions (`Get-GPULayers`)
- Comments above each section explaining intent

## Reporting bugs

Open an issue with:
- Windows version (`winver`)
- PowerShell version (`$PSVersionTable.PSVersion`)
- GPU + CPU + RAM
- The YAML output (or full error message)
- What you expected vs. what happened

## License

By contributing, you agree your contributions are licensed under the [MIT License](LICENSE).
