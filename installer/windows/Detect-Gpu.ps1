[CmdletBinding()]
param(
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

function Get-WindowsRelease {
    $os = Get-CimInstance Win32_OperatingSystem
    $version = [Environment]::OSVersion.Version
    $caption = [string]$os.Caption
    $build = [int]$os.BuildNumber

    if ($build -lt 19044) { $family = 'unsupported' }
    elseif ($build -lt 22000) { $family = 'windows10' }
    else { $family = 'windows11' }

    [pscustomobject]@{
        Caption = $caption
        Version = $version.ToString()
        Build = $build
        Family = $family
        Supported = ($family -ne 'unsupported')
    }
}

function Get-GpuInventory {
    $items = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)
    $result = foreach ($gpu in $items) {
        $pnp = [string]$gpu.PNPDeviceID
        $name = [string]$gpu.Name
        $vendor = 'unknown'
        $vendorId = ''

        if ($pnp -match 'VEN_([0-9A-Fa-f]{4})') {
            $vendorId = $Matches[1].ToUpperInvariant()
            switch ($vendorId) {
                '10DE' { $vendor = 'nvidia' }
                '1002' { $vendor = 'amd' }
                '1022' { $vendor = 'amd' }
                '8086' { $vendor = 'intel' }
            }
        }

        if ($vendor -eq 'unknown') {
            if ($name -match 'NVIDIA|GeForce|Quadro|RTX|GTX') { $vendor = 'nvidia' }
            elseif ($name -match 'AMD|Radeon|FirePro') { $vendor = 'amd' }
            elseif ($name -match 'Intel|Arc|UHD|Iris') { $vendor = 'intel' }
        }

        $kind = 'unknown'
        if ($name -match 'UHD|Iris|Vega|Radeon Graphics|Graphics$|Integrated') { $kind = 'integrated' }
        elseif ($name -match 'GeForce|RTX|GTX|Radeon RX|Arc A[0-9]') { $kind = 'discrete' }

        [pscustomobject]@{
            Name = $name
            Vendor = $vendor
            VendorId = $vendorId
            Kind = $kind
            DriverVersion = [string]$gpu.DriverVersion
            PnpDeviceId = $pnp
        }
    }

    if (-not $result) {
        $result = @([pscustomobject]@{
            Name = 'Microsoft Basic Display Adapter / no GPU detected'
            Vendor = 'unknown'
            VendorId = ''
            Kind = 'unknown'
            DriverVersion = ''
            PnpDeviceId = ''
        })
    }

    return @($result)
}


function Get-PerformanceProfile {
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $memory = Get-CimInstance Win32_ComputerSystem
    $ramGB = [math]::Round(([double]$memory.TotalPhysicalMemory / 1GB), 1)
    $cores = [int]$cpu.NumberOfCores
    $threads = [int]$cpu.NumberOfLogicalProcessors

    if ($ramGB -lt 8) {
        $tier = 'low-memory'
        $message = 'Memory is below 8 GB. Large models may fail to load or use paging; use small models and close other applications.'
    } elseif ($ramGB -lt 16 -or $cores -lt 4) {
        $tier = 'entry'
        $message = 'Entry-level system profile. Prefer smaller models, lower resolution and fewer simultaneous tasks.'
    } else {
        $tier = 'standard'
        $message = 'System resources appear suitable for trying standard workflows; actual speed still depends on model size and the verified compute backend.'
    }

    [pscustomobject]@{
        CpuName = [string]$cpu.Name
        PhysicalCores = $cores
        LogicalProcessors = $threads
        RamGB = $ramGB
        Tier = $tier
        Message = $message
    }
}

function Get-BackendDecision($Windows, $Gpus) {
    $nvidia = @($Gpus | Where-Object Vendor -eq 'nvidia')
    $amd = @($Gpus | Where-Object Vendor -eq 'amd')
    $intel = @($Gpus | Where-Object Vendor -eq 'intel')

    # Prefer vendor acceleration only when the OS/backend combination is supported.
    # Otherwise use CPU; never install a mismatched CUDA/ROCm/XPU wheel.
    if ($nvidia.Count -gt 0) {
        $smi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
        if ($smi) {
            try {
                $null = & $smi.Source --query-gpu=name --format=csv,noheader 2>$null
                if ($LASTEXITCODE -eq 0) {
                    return [pscustomobject]@{ Backend='cuda-candidate'; Reason='NVIDIA driver responds. Final CUDA selection must pass the PyTorch runtime probe.'; AccelerationPossible=$false }
                }
            } catch {}
        }
        return [pscustomobject]@{ Backend='cpu'; Reason='NVIDIA hardware found, but a working NVIDIA driver was not confirmed. CPU fallback selected.'; AccelerationPossible=$false }
    }

    if ($amd.Count -gt 0) {
        if ($Windows.Family -eq 'windows11') {
            return [pscustomobject]@{ Backend='amd-rocm-check'; Reason='AMD GPU found on Windows 11. Exact GPU and driver support must be verified before enabling ROCm; otherwise use CPU.'; AccelerationPossible=$false }
        }
        return [pscustomobject]@{ Backend='cpu'; Reason='AMD GPU found, but the selected ROCm Windows package targets Windows 11. CPU fallback selected on Windows 10.'; AccelerationPossible=$false }
    }

    if ($intel.Count -gt 0) {
        return [pscustomobject]@{ Backend='intel-xpu-check'; Reason='Intel graphics found. Verify the exact GPU, driver and PyTorch XPU runtime before enabling acceleration; otherwise use CPU.'; AccelerationPossible=$false }
    }

    return [pscustomobject]@{ Backend='cpu'; Reason='No supported accelerator detected. CPU mode is available.'; AccelerationPossible=$false }
}

$windows = Get-WindowsRelease
$gpus = Get-GpuInventory
$decision = Get-BackendDecision -Windows $windows -Gpus $gpus
$performance = Get-PerformanceProfile

if ($decision.Backend -ne 'cuda-candidate' -and $decision.Backend -ne 'amd-rocm-check' -and $decision.Backend -ne 'intel-xpu-check') {
    $decision | Add-Member -NotePropertyName PerformanceWarning -NotePropertyValue 'CPU mode: the application can run, but AI generation and 3D reconstruction may be substantially slower than on a compatible GPU. Actual speed depends on CPU, RAM, model and settings.'
}


$result = [pscustomobject]@{
    SchemaVersion = 1
    Windows = $windows
    Gpus = $gpus
    Performance = $performance
    Selection = $decision
}

if ($Json) {
    $result | ConvertTo-Json -Depth 6
} else {
    Write-Host "OS: $($windows.Caption) (build $($windows.Build))"
    foreach ($gpu in $gpus) {
        Write-Host ("GPU: {0} | vendor={1} | type={2} | driver={3}" -f $gpu.Name,$gpu.Vendor,$gpu.Kind,$gpu.DriverVersion)
    }
    Write-Host "CPU: $($performance.CpuName) | cores=$($performance.PhysicalCores) | threads=$($performance.LogicalProcessors)"
    Write-Host "RAM: $($performance.RamGB) GB | profile=$($performance.Tier)"
    Write-Host "Performance: $($performance.Message)"
    Write-Host "Selected backend: $($decision.Backend)"
    Write-Host "Reason: $($decision.Reason)"
    if ($decision.PerformanceWarning) { Write-Warning $decision.PerformanceWarning }
}
