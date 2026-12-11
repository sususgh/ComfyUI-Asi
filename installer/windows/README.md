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


## Performance disclosure (required UI behavior)

The installer and first-run screen must show hardware detection and performance as separate facts:

- "Integrated graphics detected" means only that the adapter was identified. It does not mean GPU compute is supported.
- CUDA, ROCm or Intel XPU may be shown as active only after a real PyTorch runtime probe successfully executes a small tensor operation on that device.
- If the runtime probe fails, select CPU and visibly label the application "CPU mode".
- CPU mode remains installable. The UI must warn: "The application can run in CPU mode, but AI generation and 3D reconstruction may be substantially slower than on a compatible GPU. Actual speed depends on CPU, RAM, model size and settings."
- Do not display fabricated FPS, speed multipliers, GPU utilization, VRAM use or "GPU accelerated" badges.
- Show CPU model, core/thread count, installed RAM and a conservative resource profile. Resource profiles are guidance only, not performance guarantees.
- If memory is under 8 GB, warn that large models may fail to load or cause heavy paging. Recommend smaller models and closing other applications.
- If memory is 8–16 GB or CPU core count is low, recommend smaller models, lower resolution and fewer simultaneous tasks.
- Show the detected adapter name, vendor, driver version and the verified runtime backend separately.

Windows 10 client support ended on 2025-10-14 for Home/Pro 22H2. The installer may still support compatible Windows 10 systems as requested, but must show a security notice and must not imply Microsoft still provides normal security updates. Windows 10 LTSC editions have separate lifecycle dates.
