param(
  [Parameter(Mandatory)][string]$MihomoBinary,
  [Parameter(Mandatory)][string]$SingBoxDirectory,
  [Parameter(Mandatory)][string]$MihomoLicense,
  [string]$BuildDirectory = (Join-Path $PSScriptRoot '../build/windows/x64/runner/Release')
)

$ErrorActionPreference = 'Stop'
$build = (Resolve-Path -LiteralPath $BuildDirectory).Path
$singBox = (Resolve-Path -LiteralPath $SingBoxDirectory).Path
$files = [ordered]@{
  'mihomo.exe' = (Resolve-Path -LiteralPath $MihomoBinary).Path
  'relink_awg_worker.exe' = (Join-Path $build 'relink_awg_worker.exe')
  'sing-box.exe' = (Join-Path $singBox 'sing-box.exe')
  'libcronet.dll' = (Join-Path $singBox 'libcronet.dll')
}
$expected = @{
  'mihomo.exe' = 'a4fbf2b8bc2b5416ce2d0d392ac59f2e0a234ea4fcf635b66bd21e62ea9641b9'
  'sing-box.exe' = '8f30682ee198855440d2a7fe070d5d3653793b2d01bb8c85eea88f93bbe7c8b9'
  'libcronet.dll' = '3217c6260fbca5f16072e0b79735742f40109a63bb0ff88fd6b96dd6b54a2928'
}
$destination = New-Item -ItemType Directory -Force -Path (Join-Path $build 'engines/proxy')
$manifest = [ordered]@{}
foreach ($entry in $files.GetEnumerator()) {
  $hash = (Get-FileHash -LiteralPath $entry.Value).Hash.ToLowerInvariant()
  if ($expected.ContainsKey($entry.Key) -and $expected[$entry.Key] -ne $hash) {
    throw "Pinned engine checksum mismatch: $($entry.Key)"
  }
  Copy-Item -LiteralPath $entry.Value -Destination (Join-Path $destination.FullName $entry.Key) -Force
  $manifest[$entry.Key] = $hash
}
Copy-Item -LiteralPath $MihomoLicense -Destination (Join-Path $destination.FullName 'MIHOMO-LICENSE') -Force
Copy-Item -LiteralPath (Join-Path $singBox 'LICENSE') -Destination (Join-Path $destination.FullName 'SING-BOX-LICENSE') -Force
$manifest | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $destination.FullName 'manifest.json') -Encoding utf8NoBOM
@'
Sky Relink Windows protocol components

mihomo v1.19.33, https://github.com/MetaCubeX/mihomo
sing-box v1.14.4, https://github.com/SagerNet/sing-box
Cronet DLL distributed in the official sing-box v1.14.4 Windows release.

The unmodified upstream binaries are checksum-pinned by this packaging script.
The native supervisor is built from windows/runner in this repository.
See the accompanying upstream licenses and their source repositories.
'@ | Set-Content -LiteralPath (Join-Path $destination.FullName 'THIRD-PARTY-NOTICES.txt') -Encoding utf8NoBOM
Write-Output $destination.FullName
