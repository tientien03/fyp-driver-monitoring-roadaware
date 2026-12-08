# On-device TFLite latency benchmark for the bundled behaviour models.
#
# Uses TensorFlow's official benchmark_model tool over adb, so it measures the
# raw model (no camera, JPEG decode or app overhead) on the connected phone,
# for CPU (1 and 4 threads) and the GPU delegate.
#
# Usage (PowerShell, phone connected with USB debugging):
#   powershell -ExecutionPolicy Bypass -File tools\benchmark_on_device.ps1
#   powershell -ExecutionPolicy Bypass -File tools\benchmark_on_device.ps1 -Runs 100
#
# Results are written to tools\model_eval\on_device_benchmark.md.

param(
    [int]$Runs = 50,
    [string]$Serial = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$out = Join-Path $root "tools\model_eval"
New-Item -ItemType Directory -Force $out | Out-Null

$adb = @("adb")
if ($Serial) { $adb += @("-s", $Serial) }
function Invoke-Adb { & $adb[0] $adb[1..($adb.Length)] @args }

$abi = (Invoke-Adb shell getprop ro.product.cpu.abi).Trim()
if ($abi -ne "arm64-v8a") { throw "Expected an arm64-v8a phone, found '$abi'." }
$device = (Invoke-Adb shell getprop ro.product.model).Trim()

$tool = Join-Path $out "android_aarch64_benchmark_model"
if (-not (Test-Path $tool)) {
    Write-Host "Downloading TFLite benchmark_model..."
    Invoke-WebRequest -UseBasicParsing -OutFile $tool `
        "https://storage.googleapis.com/tensorflow-nightly-public/prod/tensorflow/release/lite/tools/nightly/latest/android_aarch64_benchmark_model"
}
$remoteDir = "/data/local/tmp/roadaware_bench"
Invoke-Adb shell mkdir -p $remoteDir | Out-Null
Invoke-Adb push $tool "$remoteDir/benchmark_model" | Out-Null
Invoke-Adb shell chmod +x "$remoteDir/benchmark_model" | Out-Null

$configs = @(
    @{ Name = "CPU 1 thread";  Args = "--num_threads=1" },
    @{ Name = "CPU 4 threads"; Args = "--num_threads=4" },
    @{ Name = "GPU delegate";  Args = "--use_gpu=true" }
)

$rows = @()
foreach ($model in Get-ChildItem (Join-Path $root "assets\models") -Filter *.tflite) {
    Invoke-Adb push $model.FullName "$remoteDir/$($model.Name)" | Out-Null
    foreach ($config in $configs) {
        Write-Host "Benchmarking $($model.Name) - $($config.Name)..."
        $log = Invoke-Adb shell "$remoteDir/benchmark_model --graph=$remoteDir/$($model.Name) --num_runs=$Runs --warmup_runs=5 $($config.Args) 2>&1"
        $text = $log -join "`n"
        $avg = if ($text -match "Inference \(avg\): ([\d.e+]+)") { [double]$Matches[1] / 1000 } else { $null }
        $init = if ($text -match "Init: ([\d.e+]+)") { [double]$Matches[1] / 1000 } else { $null }
        $mem = if ($text -match "Peak memory footprint \(MB\): init=([\d.]+) overall=([\d.]+)") { $Matches[2] } else { "-" }
        $rows += [pscustomobject]@{
            Model = $model.Name
            Backend = $config.Name
            AvgMs = if ($avg) { [math]::Round($avg, 1) } else { "failed" }
            FPS = if ($avg) { [math]::Round(1000 / $avg, 1) } else { "-" }
            InitMs = if ($init) { [math]::Round($init, 1) } else { "-" }
            PeakMemMB = $mem
        }
    }
}
Invoke-Adb shell rm -rf $remoteDir | Out-Null

$lines = @(
    "# On-device TFLite benchmark ($device, $Runs runs)",
    "",
    "| Model | Backend | Avg inference (ms) | FPS | Init (ms) | Peak memory (MB) |",
    "|---|---|---:|---:|---:|---:|"
)
foreach ($r in $rows) {
    $lines += "| $($r.Model) | $($r.Backend) | $($r.AvgMs) | $($r.FPS) | $($r.InitMs) | $($r.PeakMemMB) |"
}
$lines += ""
$lines += "Raw model only: excludes camera capture, JPEG encode/decode and YOLO post-processing done by the app."
$report = Join-Path $out "on_device_benchmark.md"
$lines | Set-Content -Encoding utf8 $report
$rows | Format-Table -AutoSize
Write-Host "Report written to $report"
