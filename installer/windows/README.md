# Windows installer GPU detection

The installer bootstrapper uses `Detect-Gpu.ps1` to inventory display adapters and identify the Windows release before choosing a runtime.

## Supported OS policy

- Windows 10 22H2 (build 19045) and newer Windows 10 builds: supported target.
- Windows 11 (build 22000+) supported target.
- Older Windows 10 builds: stop with an actionable upgrade message rather than installing an unverified Python/PyTorch stack.

## GPU selection policy

- NVIDIA: detect the adapter and verify that `nvidia-smi` responds. This is only a CUDA candidate; the installer must still run a PyTorch CUDA availability probe before selecting CUDA.
- AMD: Windows 11 ROCm is a candidate only. Exact GPU and driver support must be checked against the selected ROCm/PyTorch build. Windows 10 uses CPU fallback unless a separately validated backend is added.
- Intel integrated graphics and Intel Arc: XPU is a candidate only after exact device, driver and PyTorch XPU runtime checks. If any check fails, use CPU.
- Other integrated graphics, unsupported adapters, and machines without a supported accelerator: CPU mode.

Integrated graphics are not a blocker for installation. CPU mode must remain available on every supported Windows machine. The installer must never label an accelerator as active until the runtime probe succeeds.

## Output

Run:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\installer\windows\Detect-Gpu.ps1 -Json
```

The JSON output is versioned with `SchemaVersion` for use by the installer UI and diagnostics.
