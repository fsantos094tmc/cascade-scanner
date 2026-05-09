# =============================================================
# cascade-scanner.ps1
# Version: 1.0.0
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
    "phi3:mini"                    = @{ MBPerLayer = 65;  TotalLayers = 32; DiskGB = 2.3;  ParamB = 3.8 }
    "mistral:7b-instruct-q4_K_M"   = @{ MBPerLayer = 95;  TotalLayers = 32; DiskGB = 4.1;  ParamB = 7   }
    "llama3.1:8b-instruct-q4_K_M"  = @{ MBPerLayer = 110; TotalLayers = 32; DiskGB = 4.7;  ParamB = 8   }
    "llama3.1:13b-q4_K_M"          = @{ MBPerLayer = 180; TotalLayers = 40; DiskGB = 7.9;  ParamB = 13  }
    "llama3.1:34b-q4_K_M"          = @{ MBPerLayer = 450; TotalLayers = 48; DiskGB = 19.5; ParamB = 34  }
    "llama3.1:70b-q4_K_M"          = @{ MBPerLayer = 580; TotalLayers = 80; DiskGB = 39.0; ParamB = 70  }
}

$NIMFallbackModel = "meta/llama-3.1-70b-instruct"
$NIMEndpoint      = "https://integrate.api.nvidia.com/v1"

# =============================================================
# HARDWARE COLLECTION
# =============================================================

Write-Host ""
Write-Host "[Cascade Scanner] Scanning hardware..." -ForegroundColor Cyan

# GPU - pick the one with the most VRAM
$GPURaw = Get-CimInstance Win32_VideoController |
    Where-Object { $_.AdapterRAM -gt 0 -and $_.Name -notmatch "Microsoft|Basic|Remote" } |
    Sort-Object AdapterRAM -Descending |
    Select-Object -First 1

if (-not $GPURaw) {
    $GPURaw = Get-CimInstance Win32_VideoController | Select-Object -First 1
}

$GPUName    = if ($GPURaw) { $GPURaw.Name } else { "Unknown" }
$VRAM_Bytes = if ($GPURaw -and $GPURaw.AdapterRAM) { $GPURaw.AdapterRAM } else { 0 }
$VRAM_MB    = [math]::Round($VRAM_Bytes / 1MB)
$VRAM_GB    = [math]::Round($VRAM_Bytes / 1GB, 1)

# WMI under-reports VRAM on many consumer NVIDIA cards.
# Cross-reference the GPU name against a known-VRAM lookup table.
if ($VRAM_MB -le 2048 -and $GPUName -match "1650|1660|2060|2070|2080|3060|3070|3080|3090|4060|4070|4080|4090") {
    Write-Host "[Cascade Scanner] WMI VRAM appears underreported - correcting via GPU model..." -ForegroundColor Yellow
    $KnownVRAM = @{
        "1650" = 4096; "1660" = 6144; "2060" = 6144; "2070" = 8192
        "2080" = 8192; "3060" = 12288; "3070" = 8192; "3080" = 10240
        "3090" = 24576; "4060" = 8192; "4060 Ti" = 8192; "4070" = 12288
        "4080" = 16384; "4090" = 24576
    }
    foreach ($key in $KnownVRAM.Keys) {
        if ($GPUName -match $key) {
            $VRAM_MB = $KnownVRAM[$key]
            $VRAM_GB = [math]::Round($VRAM_MB / 1024, 1)
            Write-Host "[Cascade Scanner] Corrected VRAM to ${VRAM_MB}MB based on GPU model." -ForegroundColor Yellow
            break
        }
    }
}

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
# Reserve 15% of VRAM for KV cache and activations.
# =============================================================

$UsableVRAM_MB = [math]::Round($VRAM_MB * 0.85)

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

$ModelsToPull = @("phi3:mini")
if ($PrimaryModel -ne "phi3:mini") { $ModelsToPull += $PrimaryModel }
if ($PrimaryModel -notmatch "mistral" -and $RAM_GB -ge 16) {
    $ModelsToPull += "mistral:7b-instruct-q4_K_M"
}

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
foreach ($m in $ModelsToPull) {
    $layers = Get-GPULayers -Model $m -UsableVRAM $UsableVRAM_MB
    $ModelsBlock += "    - model: `"$m`"`n"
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
# Generated by Cascade Scanner v1.0.0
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
  version: "1.0.0"
  scan_timestamp: "$Timestamp"
"@

# =============================================================
# OUTPUT
# =============================================================

$YAML | Out-File -FilePath $OutputPath -Encoding utf8
Write-Host "[Cascade Scanner] Config written to: $OutputPath" -ForegroundColor Green

if (-not $Silent) {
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
