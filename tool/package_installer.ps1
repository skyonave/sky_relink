param(
  [Parameter(Mandatory)][string]$Makensis,
  [Parameter(Mandatory)][string]$BuildDirectory,
  [Parameter(Mandatory)][string]$Output
)

$ErrorActionPreference = 'Stop'
$compiler = (Resolve-Path -LiteralPath $Makensis).Path
$payload = (Resolve-Path -LiteralPath $BuildDirectory).Path
$outputPath = [IO.Path]::GetFullPath($Output)
$root = (Resolve-Path -LiteralPath "$PSScriptRoot/..").Path
$script = Join-Path $root 'packaging/windows/installer.nsi'
$version = (Get-Item -LiteralPath (Join-Path $payload 'sky_relink.exe')).VersionInfo.ProductVersion
if ($version -notmatch '^\d+\.\d+\.\d+\+\d+$') { throw 'Invalid Relink build version' }
foreach ($package in 'amneziawg', 'proxy') {
  $directory = Join-Path $payload "engines/$package"
  $manifest = Get-Content -LiteralPath (Join-Path $directory 'manifest.json') -Raw | ConvertFrom-Json
  foreach ($entry in $manifest.PSObject.Properties) {
    if ([IO.Path]::GetFileName($entry.Name) -cne $entry.Name -or
        (Get-FileHash -LiteralPath (Join-Path $directory $entry.Name)).Hash -ine $entry.Value) {
      throw "Invalid Relink component: $package/$($entry.Name)"
    }
  }
}
New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($outputPath)) -Force | Out-Null
& $compiler /INPUTCHARSET UTF8 "/DVERSION=$version" "/DPAYLOAD=$payload" "/DOUTPUT=$outputPath" $script
if ($LASTEXITCODE -ne 0) { throw 'NSIS could not build Sky Relink' }
Get-Item -LiteralPath $outputPath
