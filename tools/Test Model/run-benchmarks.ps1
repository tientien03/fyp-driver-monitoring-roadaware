param(
    [ValidateRange(1, 64)]
    [int]$Threads = 4,

    [ValidateRange(1, 10000)]
    [int]$Runs = 30,

    [string]$ModelFolder = (Join-Path $PSScriptRoot 'models')
)

$ErrorActionPreference = 'Stop'

$adb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
$benchmarkTool = Join-Path $PSScriptRoot 'tools\benchmark_model'
$remoteTool = '/data/local/tmp/driver_benchmark_model'
$remoteModelFolder = '/data/local/tmp/driver_models'

function Invoke-Adb {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)

    & $adb @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "ADB command failed: $($Arguments -join ' ')"
    }
}

function Invoke-ModelBenchmark {
    param(
        [string]$ModelPath,
        [int]$ThreadCount,
        [int]$RunCount
    )

    # Windows PowerShell treats native stderr output as an error record.
    $previousPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = @(
            & $adb shell $remoteTool "--graph=$ModelPath" "--num_threads=$ThreadCount" `
                --warmup_runs=5 --warmup_min_secs=0 "--num_runs=$RunCount" `
                --min_secs=0 --max_secs=120 --use_xnnpack=true 2>&1
        )
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousPreference
    }

    [pscustomobject]@{
        ExitCode = $exitCode
        Output   = $output
    }
}

if (-not (Test-Path -LiteralPath $adb -PathType Leaf)) {
    throw "ADB was not found: $adb"
}
if (-not (Test-Path -LiteralPath $benchmarkTool -PathType Leaf)) {
    throw "Benchmark tool was not found: $benchmarkTool"
}

$devices = @(& $adb devices | Select-String '\sdevice$')
if ($LASTEXITCODE -ne 0 -or $devices.Count -ne 1) {
    throw 'Connect exactly one Android phone and allow USB debugging.'
}

$modelRoot = (Resolve-Path -LiteralPath $ModelFolder).Path
$models = @(
    Get-ChildItem -LiteralPath $modelRoot -Recurse -File -Filter '*.tflite' |
        Where-Object {
            $_.FullName -notlike '*\android-test\*' -and
            $_.FullName -notlike '*\archive\*'
        } |
        Sort-Object FullName
)

if ($models.Count -eq 0) {
    throw "No .tflite models found in $modelRoot"
}

$resultFolder = Get-Date -Format 'yyyyMMdd_HHmmss_fff'
$resultPath = Join-Path (Join-Path $PSScriptRoot 'results') $resultFolder
New-Item -ItemType Directory -Path $resultPath -Force | Out-Null

Write-Host "Found $($models.Count) model(s):"
$models | ForEach-Object { Write-Host "  $($_.FullName)" }
Write-Host "Results: $resultPath"

Invoke-Adb push $benchmarkTool $remoteTool
Invoke-Adb shell mkdir -p $remoteModelFolder
Invoke-Adb shell chmod 755 $remoteTool

$deviceInfo = @(
    (& $adb shell getprop ro.product.model)
    (& $adb shell getprop ro.build.fingerprint)
)
$deviceInfo | Set-Content -LiteralPath (Join-Path $resultPath 'device.txt')

$results = for ($index = 0; $index -lt $models.Count; $index++) {
    $model = $models[$index]
    $number = $index + 1
    $name = $model.FullName.Substring($modelRoot.TrimEnd('\').Length).TrimStart('\')
    $tag = '{0:D3}_{1}' -f $number, ($name -replace '[^a-zA-Z0-9._-]', '_')
    $remoteModel = "$remoteModelFolder/model_$number.tflite"
    $logPath = Join-Path $resultPath "${tag}_cpu${Threads}.txt"

    Write-Host "[$number/$($models.Count)] $name"
    Invoke-Adb push $model.FullName $remoteModel

    $benchmark = Invoke-ModelBenchmark `
        -ModelPath $remoteModel `
        -ThreadCount $Threads `
        -RunCount $Runs

    $benchmark.Output | Set-Content -LiteralPath $logPath
    $benchmark.Output | ForEach-Object { Write-Host $_ }

    $logText = $benchmark.Output -join "`n"
    $timing = [regex]::Match($logText, 'Inference \(avg\):\s*([\d.]+)')

    if ($benchmark.ExitCode -ne 0 -or -not $timing.Success) {
        Write-Warning "Benchmark failed for $name. See $logPath"
        [pscustomobject]@{
            Model         = $name
            Threads       = $Threads
            RequestedRuns = $Runs
            MeanMs        = $null
            InferenceFPS  = $null
            Status        = 'FAILED'
        }
        continue
    }

    $meanMs = [double]::Parse(
        $timing.Groups[1].Value,
        [Globalization.CultureInfo]::InvariantCulture
    ) / 1000

    [pscustomobject]@{
        Model         = $name
        Threads       = $Threads
        RequestedRuns = $Runs
        MeanMs        = [Math]::Round($meanMs, 3)
        InferenceFPS  = [Math]::Round(1000 / $meanMs, 2)
        Status        = 'OK'
    }
}

$csvPath = Join-Path $resultPath "benchmark_cpu${Threads}.csv"
$results | Export-Csv -LiteralPath $csvPath -NoTypeInformation
$results | Format-Table -AutoSize
Write-Host "CSV saved to: $csvPath"
