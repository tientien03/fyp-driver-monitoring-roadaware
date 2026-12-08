# Downloads the on-device AI model into the Android assets so it is
# pre-installed in the APK (docs/10_analytics_and_ai_tips.md). The file is
# about 940 MB and is not kept in git. Run once before `flutter build apk`.
$ErrorActionPreference = 'Stop'
# The progress bar makes a large download very slow in Windows PowerShell.
$ProgressPreference = 'SilentlyContinue'
$dir = Join-Path $PSScriptRoot '..\android\app\src\main\assets\llm'
$file = Join-Path $dir 'Qwen2.5-1.5B-Instruct-Q4_0.gguf'
$url = 'https://huggingface.co/bartowski/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/Qwen2.5-1.5B-Instruct-Q4_0.gguf'
$sha = 'a5ab77ebbd1d6d70250ff415339935bebac619b7acc508f71545f08231369dc1'
New-Item -ItemType Directory -Force $dir | Out-Null
# Only one model is packaged: remove an older one (e.g. SmolLM2).
Get-ChildItem $dir -Filter *.gguf | Where-Object { $_.Name -ne (Split-Path $file -Leaf) } | Remove-Item
if (-not (Test-Path $file) -or (Get-FileHash $file -Algorithm SHA256).Hash.ToLower() -ne $sha) {
  Invoke-WebRequest -Uri $url -OutFile $file
}
if ((Get-FileHash $file -Algorithm SHA256).Hash.ToLower() -ne $sha) {
  Remove-Item $file
  throw 'Model file failed its SHA-256 check.'
}
Write-Host "Model ready: $file"
