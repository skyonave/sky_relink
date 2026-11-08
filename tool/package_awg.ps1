param(
  [Parameter(Mandatory)][string]$EngineDirectory,
  [string]$BuildDirectory = (Join-Path $PSScriptRoot '../build/windows/x64/runner/Release')
)

$ErrorActionPreference = 'Stop'
$engine = (Resolve-Path -LiteralPath $EngineDirectory).Path
$build = (Resolve-Path -LiteralPath $BuildDirectory).Path
$worker = Join-Path $build 'relink_awg_worker.exe'
$sourceFiles = @{
  'relink_awg_worker.exe' = $worker
  'tunnel.dll' = (Join-Path $engine 'tunnel.dll')
  'wintun.dll' = (Join-Path $engine 'wintun.dll')
  'AMNEZIAWG-NOTICE.md' = (Join-Path $engine 'AMNEZIAWG-NOTICE.md')
  'WINTUN-LICENSE.txt' = (Join-Path $engine 'WINTUN-LICENSE.txt')
}

foreach ($file in $sourceFiles.Values) {
  if (!(Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing runtime file: $file" }
}

$destination = New-Item -ItemType Directory -Force -Path (Join-Path $build 'engines/amneziawg')
$hashes = [ordered]@{}
foreach ($name in ($sourceFiles.Keys | Sort-Object)) {
  $file = Join-Path $destination.FullName $name
  Copy-Item -LiteralPath $sourceFiles[$name] -Destination $file
  $hashes[$name] = (Get-FileHash -LiteralPath $file).Hash.ToLowerInvariant()
}
& (Join-Path $destination.FullName 'relink_awg_worker.exe') --check
if ($LASTEXITCODE) { throw 'Windows could not load the embedded AmneziaWG API' }
$hashes | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $destination.FullName 'manifest.json') -Encoding utf8
Write-Output $destination.FullName
