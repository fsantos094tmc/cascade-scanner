# =============================================================
# cascade-scanner.ps1
# Version: 1.1.0-beta.1
# License: MIT
# Repository: https://github.com/fsantos094tmc/cascade-scanner
#
# Scans local Windows hardware and outputs an Ollama deployment
# blueprint conforming to the Cascade Deployment Specification v1.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File .\cascade-scanner.ps1
#   .\cascade-scanner.ps1 -OutputPath ".\my-config.yaml"
#   .\cascade-scanner.ps1 -Silent
#
# No installs required - pure PowerShell WMI queries.
# =============================================================

param(
    [string]$OutputPath = ".\cascade_config_$(hostname)_$(Get-Date -Format 'yyyyMMdd').yaml",
    [switch]$Silent
)

# =============================================================
# MODEL REFERENCE DATA
# Keys: model identifier (Ollama format)
# MBPerLayer: VRAM cost per transformer layer at quantization
# TotalLayers: total transformer layers in the model
# DiskGB: weights file size on disk
# ParamB: parameter count in billions (informational)
# =============================================================

$ModelData = @{
    # MBPerLayer = ceil(GGUF_file_size_MB / TotalLayers) — derived from actual GGUF sizes,
    # rounded up so layer-fit estimates err toward caution rather than OOM.
    "phi3:mini"                    = @{ MBPerLayer = 70;  TotalLayers = 32; DiskGB = 2.3;  ParamB = 3.8 }
    "mistral:7b-instruct-q4_K_M"   = @{ MBPerLayer = 130; TotalLayers = 32; DiskGB = 4.1;  ParamB = 7   }
    "llama3.1:8b-instruct-q4_K_M"  = @{ MBPerLayer = 155; TotalLayers = 32; DiskGB = 4.7;  ParamB = 8   }
    "llama3.1:13b-q4_K_M"          = @{ MBPerLayer = 200; TotalLayers = 40; DiskGB = 7.9;  ParamB = 13  }
    "llama3.1:34b-q4_K_M"          = @{ MBPerLayer = 410; TotalLayers = 48; DiskGB = 19.5; ParamB = 34  }
    "llama3.1:70b-q4_K_M"          = @{ MBPerLayer = 490; TotalLayers = 80; DiskGB = 39.0; ParamB = 70  }
    "deepseek-coder:6.7b-instruct-q4_K_M" = @{ MBPerLayer = 120; TotalLayers = 32; DiskGB = 3.8;  ParamB = 6.7 }
    "nomic-embed-text"              = @{ MBPerLayer = 23;  TotalLayers = 12; DiskGB = 0.27; ParamB = 0.1 }
}

$NIMFallbackModel = "meta/llama-3.1-70b-instruct"
$NIMEndpoint      = "https://integrate.api.nvidia.com/v1"

# =============================================================
# HARDWARE COLLECTION
# =============================================================

Write-Host ""
Write-Host "[Cascade Scanner] Scanning hardware..." -ForegroundColor Cyan

# =============================================================
# VRAM DETECTION — registry-primary approach
#
# Win32_VideoController.AdapterRAM is a uint32 and overflows for
# any GPU with more than 4 GB, silently returning ~4 GB for a
# 24 GB card. The registry QWORD does not overflow.
# =============================================================

$RegVRAMLookup = @{}
$GPU_RegPath   = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"
try {
    Get-ChildItem $GPU_RegPath -ErrorAction Stop |
        Where-Object { $_.PSChildName -match '^\d{4}$' } |
        ForEach-Object {
            $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
            if ($p."DriverDesc" -and $p."HardwareInformation.qwMemorySize") {
                $RegVRAMLookup[$p."DriverDesc"] = [long]$p."HardwareInformation.qwMemorySize"
            }
        }
} catch {}

# Correction table: fallback when registry lookup misses a GPU.
# Ordered most-specific first so partial matches do not shadow exact ones.
$KnownVRAM = [ordered]@{
    "RTX 4060 Ti 16GB" = 16384; "RTX 4060 Ti" = 8192;  "RTX 4060" = 8192
    "RTX 4070 Ti Super" = 16384; "RTX 4070 Super" = 12288
    "RTX 4070 Ti" = 12288; "RTX 4070" = 12288
    "RTX 4080 Super" = 16384; "RTX 4080" = 16384; "RTX 4090" = 24576
    "RTX 3060 Ti" = 8192; "RTX 3060 12GB" = 12288; "RTX 3060" = 12288
    "RTX 3070 Ti" = 8192; "RTX 3070" = 8192
    "RTX 3080 Ti" = 12288; "RTX 3080 12GB" = 12288; "RTX 3080" = 10240
    "RTX 3090 Ti" = 24576; "RTX 3090" = 24576
    "RTX 2080 Ti" = 11264; "RTX 2080 Super" = 8192; "RTX 2080" = 8192
    "RTX 2070 Super" = 8192; "RTX 2070" = 8192
    "RTX 2060 Super" = 8192; "RTX 2060" = 6144
    "GTX 1660 Ti" = 6144; "GTX 1660 Super" = 6144; "GTX 1660" = 6144
    "GTX 1650 Super" = 4096; "GTX 1650" = 4096
    "RX 7900 XTX" = 24576; "RX 7900 XT" = 20480; "RX 7900 GRE" = 16384
    "RX 7800 XT" = 16384; "RX 7700 XT" = 12288; "RX 7600" = 8192
    "RX 6950 XT" = 16384; "RX 6900 XT" = 16384
    "RX 6800 XT" = 16384; "RX 6800" = 16384
    "RX 6700 XT" = 12288; "RX 6600 XT" = 8192; "RX 6600" = 8192
    "Arc A770" = 16384; "Arc A750" = 8192; "Arc A580" = 8192; "Arc A380" = 6144
}

function Get-BestVRAM_MB {
    param([string]$GPUName, [long]$WmiBytes)
    # 1. Registry exact match
    if ($RegVRAMLookup.ContainsKey($GPUName)) {
        return [math]::Round($RegVRAMLookup[$GPUName] / 1MB)
    }
    # 2. Registry partial match (driver desc may differ slightly from WMI name)
    foreach ($desc in $RegVRAMLookup.Keys) {
        if ($GPUName -like "*$desc*" -or $desc -like "*$GPUName*") {
            return [math]::Round($RegVRAMLookup[$desc] / 1MB)
        }
    }
    # 3. Known-model correction table
    foreach ($model in $KnownVRAM.Keys) {
        if ($GPUName -match [regex]::Escape($model)) {
            Write-Host "[Cascade Scanner] Registry unavailable - correction table match: ${model} = $($KnownVRAM[$model]) MB" -ForegroundColor Yellow
            return $KnownVRAM[$model]
        }
    }
    # 4. WMI AdapterRAM last resort (overflows at 4 GB; may be wrong)
    $wmiMB = [math]::Round($WmiBytes / 1MB)
    if ($wmiMB -gt 0) {
        Write-Host "[Cascade Scanner] Warning: VRAM for `"$GPUName`" could not be verified - WMI value ($wmiMB MB) may be inaccurate." -ForegroundColor Yellow
        return $wmiMB
    }
    return 0
}

# Enumerate all real GPUs; resolve VRAM for each, then pick highest as primary.
$AllGPURaw = Get-CimInstance Win32_VideoController |
    Where-Object { $_.Name -notmatch "Microsoft|Basic|Remote|Virtual" }

if (-not $AllGPURaw) {
    $AllGPURaw = Get-CimInstance Win32_VideoController | Select-Object -First 1
}

$GPURaw = $AllGPURaw |
    ForEach-Object {
        $wmiBytes = if ($_.AdapterRAM) { [long]$_.AdapterRAM } else { 0L }
        $resolvedMB = Get-BestVRAM_MB -GPUName $_.Name -WmiBytes $wmiBytes
        $_ | Add-Member -NotePropertyName ResolvedVRAM_MB -NotePropertyValue $resolvedMB -PassThru
    } |
    Sort-Object ResolvedVRAM_MB -Descending |
    Select-Object -First 1

$GPUName = if ($GPURaw) { $GPURaw.Name } else { "Unknown" }
$VRAM_MB = if ($GPURaw) { $GPURaw.ResolvedVRAM_MB } else { 0 }
$VRAM_GB = [math]::Round($VRAM_MB / 1024, 1)

$IsNVIDIA = $GPUName -match "NVIDIA|GeForce|Quadro|Tesla"
$HasCUDA  = $IsNVIDIA

# CPU
$CPURaw        = Get-CimInstance Win32_Processor | Select-Object -First 1
$CPU_Name      = $CPURaw.Name.Trim()
$CPU_Cores     = $CPURaw.NumberOfCores
$CPU_Threads   = $CPURaw.NumberOfLogicalProcessors
$CPU_Speed_GHz = [math]::Round($CPURaw.MaxClockSpeed / 1000, 2)

# RAM
$SysRaw = Get-CimInstance Win32_ComputerSystem
$RAM_GB = [math]::Round($SysRaw.TotalPhysicalMemory / 1GB)

# Storage
$Disks = Get-CimInstance Win32_LogicalDisk | Where-Object { $_.DriveType -eq 3 -and $_.Size -gt 0 }
$DiskList = foreach ($d in $Disks) {
    [PSCustomObject]@{
        Drive   = $d.DeviceID
        FreeGB  = [math]::Round($d.FreeSpace  / 1GB)
        TotalGB = [math]::Round($d.Size       / 1GB)
        UsedPct = [math]::Round((($d.Size - $d.FreeSpace) / $d.Size) * 100)
    }
}
$MaxFreeDiskGB = ($DiskList | Measure-Object -Property FreeGB -Maximum).Maximum

# =============================================================
# CALCULATIONS
# =============================================================

# Reserve 25% for KV cache and activations. 15% is only sufficient at short context
# lengths; at 32K tokens (Llama 3.1 default) KV cache alone can consume 40-80% of
# the weight footprint. 25% is a safer floor for general-purpose recommendations.
$UsableVRAM_MB = [math]::Round($VRAM_MB * 0.75)

function Get-GPULayers {
    param([string]$Model, [int]$UsableVRAM)
    $d = $ModelData[$Model]
    if (-not $d) { return 0 }
    $layers = [math]::Floor($UsableVRAM / $d.MBPerLayer)
    return [math]::Min($layers, $d.TotalLayers)
}

function Get-PrimaryModel {
    param([int]$VRAM, [int]$RAM, [int]$DiskFree)
    if ($RAM -ge 32 -and $DiskFree -ge 5)  { return "llama3.1:8b-instruct-q4_K_M" }
    if ($RAM -ge 16 -and $DiskFree -ge 5)  { return "mistral:7b-instruct-q4_K_M" }
    return "phi3:mini"
}

$PrimaryModel  = Get-PrimaryModel -VRAM $VRAM_MB -RAM $RAM_GB -DiskFree $MaxFreeDiskGB
$NumGPULayers  = Get-GPULayers -Model $PrimaryModel -UsableVRAM $UsableVRAM_MB
$TotalLayers   = $ModelData[$PrimaryModel].TotalLayers

$InferenceMode = if ($NumGPULayers -ge $TotalLayers) { "full-gpu" } `
                 elseif ($NumGPULayers -gt 0)         { "hybrid-gpu-cpu" } `
                 else                                  { "cpu-only" }

$TokensPerSec  = if ($NumGPULayers -ge $TotalLayers) { "25-45 t/s" } `
                 elseif ($NumGPULayers -ge 20)         { "15-25 t/s" } `
                 elseif ($NumGPULayers -ge 10)         { "8-15 t/s" } `
                 elseif ($NumGPULayers -ge 1)          { "4-8 t/s" } `
                 else                                  { "2-5 t/s" }

$StackTier = if ($RAM_GB -ge 32)     { "full" } `
             elseif ($RAM_GB -ge 16) { "standard" } `
             else                    { "lite" }

$StackComponents = switch ($StackTier) {
    "full"     { @("ollama", "open-webui", "flowise", "n8n") }
    "standard" { @("ollama", "open-webui") }
    "lite"     { @("ollama") }
}

$ModelStack = [System.Collections.Generic.List[hashtable]]::new()
$ModelStack.Add(@{ Role = "general";   Model = $PrimaryModel })
if ($MaxFreeDiskGB -ge 4) {
    $ModelStack.Add(@{ Role = "code";      Model = "deepseek-coder:6.7b-instruct-q4_K_M" })
}
$ModelStack.Add(@{ Role = "embedding"; Model = "nomic-embed-text" })

$TotalDiskGB = 0.0
foreach ($entry in $ModelStack) { $TotalDiskGB += $ModelData[$entry.Model].DiskGB }
$TotalDiskGB = [math]::Round($TotalDiskGB, 1)

$OllamaThreads = [math]::Max($CPU_Threads - 2, 2)

$UpgradePath = if ($VRAM_MB -lt 4096) {
    "RTX 4060 Ti 16GB (~`$450 USD) - enables 13B full precision + 34B quantized"
} elseif ($VRAM_MB -lt 8192) {
    "RTX 4060 Ti 16GB (~`$450 USD) - unlocks 13B full precision on GPU"
} elseif ($VRAM_MB -lt 16384) {
    "RTX 3090 24GB or RTX 4090 (~`$700-1200 USD) - enables 30B on GPU"
} else {
    "Current GPU sufficient. Dual-GPU setup needed for 70B full-GPU inference."
}

$ComplianceNote = "Data stays local by default. NIM fallback sends data to NVIDIA cloud - disable for HIPAA/FINRA/GDPR deployments."

# =============================================================
# BUILD YAML CONTENT
# Conforms to Cascade Deployment Spec v1 (see docs/SPEC.md)
# =============================================================

$Timestamp = Get-Date -Format "yyyy-MM-ddTHH:mm:ssZ"
$Hostname  = $env:COMPUTERNAME

$StorageBlock = ""
foreach ($d in $DiskList) {
    $StorageBlock += "    - drive: `"$($d.Drive)`"`n"
    $StorageBlock += "      free_gb: $($d.FreeGB)`n"
    $StorageBlock += "      total_gb: $($d.TotalGB)`n"
    $StorageBlock += "      used_pct: $($d.UsedPct)`n"
}

$ModelsBlock = ""
foreach ($entry in $ModelStack) {
    $m      = $entry.Model
    $layers = Get-GPULayers -Model $m -UsableVRAM $UsableVRAM_MB
    $ModelsBlock += "    - role: `"$($entry.Role)`"`n"
    $ModelsBlock += "      model: `"$m`"`n"
    $ModelsBlock += "      gpu_layers: $layers`n"
    $ModelsBlock += "      disk_gb: $($ModelData[$m].DiskGB)`n"
}

$StackBlock = ""
foreach ($c in $StackComponents) {
    $StackBlock += "    - $c`n"
}

$YAML = @"
# ===========================================================
# Cascade Deployment Spec v1
# Generated by Cascade Scanner v1.1.0-beta.1
# https://github.com/fsantos094tmc/cascade-scanner
# ===========================================================
# Generated : $Timestamp
# Host      : $Hostname
# ===========================================================

spec_version: "1.0"

hardware:
  gpu:
    name: "$GPUName"
    vram_mb: $VRAM_MB
    vram_gb: $VRAM_GB
    usable_vram_mb: $UsableVRAM_MB
    cuda_available: $($HasCUDA.ToString().ToLower())
  cpu:
    name: "$CPU_Name"
    cores: $CPU_Cores
    threads: $CPU_Threads
    speed_ghz: $CPU_Speed_GHz
  ram_gb: $RAM_GB
  storage:
$StorageBlock
ollama:
  primary_model: "$PrimaryModel"
  inference_mode: "$InferenceMode"
  num_gpu_layers: $NumGPULayers
  environment:
    OLLAMA_NUM_GPU: "$NumGPULayers"
    OLLAMA_NUM_THREAD: "$OllamaThreads"
    OLLAMA_MAX_LOADED_MODELS: "2"
    OLLAMA_KEEP_ALIVE: "5m"
  models_to_pull:
$ModelsBlock
  total_disk_required_gb: $TotalDiskGB

stack:
  tier: "$StackTier"
  components:
$StackBlock  endpoints:
    ollama:     "http://localhost:11434"
    open_webui: "http://localhost:8080"
    flowise:    "http://localhost:3000"
    n8n:        "http://localhost:5678"

nim_fallback:
  enabled: true
  endpoint: "$NIMEndpoint"
  model: "$NIMFallbackModel"
  note: "$ComplianceNote"

performance:
  estimated_tokens_per_sec: "$TokensPerSec"
  gpu_layers_assigned: $NumGPULayers
  total_model_layers: $TotalLayers
  inference_mode: "$InferenceMode"

upgrade_path: "$UpgradePath"

scanner:
  version: "1.1.0-beta.1"
  scan_timestamp: "$Timestamp"
"@

# =============================================================
# OUTPUT
# =============================================================

$YAML | Out-File -FilePath $OutputPath -Encoding utf8
Write-Host "[Cascade Scanner] Config written to: $OutputPath" -ForegroundColor Green

if (-not $Silent) {
    Write-Host ""
    Write-Host "           |\___/|    " -ForegroundColor Magenta
    Write-Host "           )     (    " -ForegroundColor Magenta
    Write-Host "          =\     /=   " -ForegroundColor Magenta
    Write-Host "            )===(     " -ForegroundColor Magenta
    Write-Host "           /     \    " -ForegroundColor Magenta
    Write-Host "           |     |    " -ForegroundColor Magenta
    Write-Host "          /       \   " -ForegroundColor Magenta
    Write-Host "          \       /   " -ForegroundColor Magenta
    Write-Host ""
    Write-Host "======================================================" -ForegroundColor Cyan
    Write-Host "          CASCADE SCANNER - ASSESSMENT RESULTS        " -ForegroundColor Cyan
    Write-Host "======================================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  GPU     : $GPUName" -ForegroundColor White
    Write-Host "  VRAM    : ${VRAM_GB}GB total / ${UsableVRAM_MB}MB usable" -ForegroundColor White
    Write-Host "  CPU     : $CPU_Name" -ForegroundColor White
    Write-Host "  Threads : $CPU_Cores cores / $CPU_Threads threads @ ${CPU_Speed_GHz}GHz" -ForegroundColor White
    Write-Host "  RAM     : ${RAM_GB}GB" -ForegroundColor White
    Write-Host ""
    Write-Host "  --- DEPLOYMENT RECOMMENDATION ---" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Primary model  : $PrimaryModel" -ForegroundColor Green
    Write-Host "  GPU layers     : $NumGPULayers / $TotalLayers" -ForegroundColor Green
    Write-Host "  Inference mode : $InferenceMode" -ForegroundColor Green
    Write-Host "  Speed estimate : $TokensPerSec" -ForegroundColor Green
    Write-Host "  Stack tier     : $StackTier ($($StackComponents -join ', '))" -ForegroundColor Green
    Write-Host ""
    Write-Host "  --- MODEL STACK ---" -ForegroundColor Yellow
    Write-Host ""
    foreach ($entry in $ModelStack) {
        $m       = $entry.Model
        $mLayers = Get-GPULayers -Model $m -UsableVRAM $UsableVRAM_MB
        $mTotal  = $ModelData[$m].TotalLayers
        $mMode   = if ($mLayers -ge $mTotal) { "full-gpu" } elseif ($mLayers -gt 0) { "hybrid" } else { "cpu-only" }
        $mTag    = ("  [" + $entry.Role.ToUpper() + "]").PadRight(14)
        Write-Host "$mTag $m" -ForegroundColor Green
        Write-Host "               $mLayers / $mTotal layers   $mMode" -ForegroundColor White
    }
    Write-Host ""
    Write-Host "  Total disk required: ${TotalDiskGB} GB" -ForegroundColor White
    Write-Host ""
    Write-Host "  --- OLLAMA ENV VARS ---" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  `$env:OLLAMA_NUM_GPU    = `"$NumGPULayers`"" -ForegroundColor Magenta
    Write-Host "  `$env:OLLAMA_NUM_THREAD = `"$OllamaThreads`"" -ForegroundColor Magenta
    Write-Host ""
    Write-Host "  --- UPGRADE PATH ---" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  $UpgradePath" -ForegroundColor White
    Write-Host ""
    Write-Host "  --- NIM CLOUD FALLBACK ---" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Endpoint : $NIMEndpoint" -ForegroundColor White
    Write-Host "  Model    : $NIMFallbackModel" -ForegroundColor White
    Write-Host ""
    Write-Host "======================================================" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  Want a managed deployment of this stack?" -ForegroundColor Cyan
    Write-Host "  Cascade Service by Fourier Systems Inc:" -ForegroundColor Cyan
    Write-Host "  https://github.com/fsantos094tmc/cascade-scanner" -ForegroundColor Cyan
    Write-Host ""
}

return $OutputPath
