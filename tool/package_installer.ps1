param(
  [Parameter(Mandatory)][string]$Makensis,
  [Parameter(Mandatory)][string]$WixDirectory,
  [Parameter(Mandatory)][string]$BuildDirectory,
  [Parameter(Mandatory)][string]$Output,
  [string]$FixtureRoot,
  [int]$FixtureBuild
)

$ErrorActionPreference = 'Stop'
$compiler = (Resolve-Path -LiteralPath $Makensis).Path
$wix = (Resolve-Path -LiteralPath $WixDirectory).Path
$payload = (Resolve-Path -LiteralPath $BuildDirectory).Path
$outputPath = [IO.Path]::GetFullPath($Output)
$msiPath = [IO.Path]::ChangeExtension($outputPath, '.msi')
$root = (Resolve-Path -LiteralPath "$PSScriptRoot/..").Path
$source = Join-Path $root 'packaging/windows'
if (!(Test-Path -LiteralPath (Join-Path $payload 'relink_setup_maintenance.exe') -PathType Leaf)) {
  throw 'Build Relink with the native setup maintenance helper first'
}
function New-InstallerGuid([string]$Key) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $hash = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Key))
    return [Guid]::new([byte[]]$hash[0..15]).ToString()
  } finally { $sha.Dispose() }
}

$registryRoot = 'HKLM'
$registryKey = 'Software\SkyRelink'
$desktop = 'DesktopFolder'
$startMenu = 'ProgramMenuFolder'
$identity = 'SkyRelink.Windows.x64'
$extra = @()
if ($FixtureRoot) {
  if (!$FixtureBuild) { throw 'FixtureBuild is required' }
  $FixtureRoot = (Resolve-Path -LiteralPath $FixtureRoot).Path
  $registryRoot = 'HKCU'
  $registryKey = 'Software\' + [IO.Path]::GetFileName($FixtureRoot)
  $desktop = 'ShortcutDesktop'
  $startMenu = 'ShortcutStartMenu'
  $identity = $registryKey
  $extra = @("-dFixtureRoot=$FixtureRoot")
  $version = "0.1.0+$FixtureBuild"
} else {
  $version = (Get-Item -LiteralPath (Join-Path $payload 'sky_relink.exe')).VersionInfo.ProductVersion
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
}
if ($version -notmatch '^(\d+)\.(\d+)\.(\d+)\+(\d+)$') { throw 'Invalid Relink build version' }
$major = [int]$Matches[1]
$minor = [int]$Matches[2]
$patch = [int]$Matches[3]
$build = [int]$Matches[4]
if ($major -gt 255 -or $minor -gt 255 -or $patch -gt 64 -or $build -gt 999) {
  throw 'Version exceeds the Windows Installer version range'
}
$msiVersion = "$major.$minor.$($patch * 1000 + $build)"
$outputDirectory = [IO.Path]::GetDirectoryName($outputPath)
$staging = Join-Path $outputDirectory ('wix-' + [Guid]::NewGuid().ToString('N'))
$stagePayload = Join-Path $staging 'payload'
New-Item -ItemType Directory -Path $stagePayload -Force | Out-Null
try {
  foreach ($entry in 'sky_relink.exe', 'relink_awg_worker.exe', 'flutter_windows.dll', 'data', 'engines') {
    Copy-Item -LiteralPath (Join-Path $payload $entry) -Destination $stagePayload -Recurse
  }
  $harvest = Join-Path $staging 'payload.wxs'
  $harvestArgs = @('dir', $stagePayload, '-nologo', '-ag', '-sreg', '-scom',
    '-srd', '-dr', 'INSTALLFOLDER', '-cg', 'Payload', '-var', 'var.Payload', '-out', $harvest)
  & "$wix/heat.exe" @harvestArgs
  if ($LASTEXITCODE -ne 0) { throw 'WiX could not inventory the Relink payload' }
  $defines = @(
    "-dPayload=$stagePayload",
    "-dMaintenance=$payload\relink_setup_maintenance.exe",
    "-dProductVersion=$msiVersion",
    "-dProductCode=$(New-InstallerGuid "$identity.product.$version")",
    "-dUpgradeCode=$(New-InstallerGuid "$identity.upgrade")",
    "-dRegistrationGuid=$(New-InstallerGuid "$identity.registration")",
    "-dDesktopGuid=$(New-InstallerGuid "$identity.desktop")",
    "-dStartMenuGuid=$(New-InstallerGuid "$identity.startMenu")",
    "-dRegistryRoot=$registryRoot",
    "-dRegistryKey=$registryKey",
    "-dDesktopDirectory=$desktop",
    "-dStartMenuDirectory=$startMenu"
  )
  $sources = @("$source/product.wxs", "$source/setup_ui.wxs", $harvest)
  & "$wix/candle.exe" -nologo -arch x64 @defines @extra -out "$staging\\" @sources
  if ($LASTEXITCODE -ne 0) { throw 'WiX could not compile the Relink package' }
  $objects = @("$staging/product.wixobj", "$staging/setup_ui.wixobj", "$staging/payload.wixobj")
  & "$wix/light.exe" -nologo -ext WixUIExtension -cultures:ru-ru -out $msiPath @objects
  if ($LASTEXITCODE -ne 0) { throw 'WiX could not build the Relink MSI' }
} finally {
  $resolved = (Resolve-Path -LiteralPath $staging).Path
  if ([IO.Path]::GetDirectoryName($resolved) -ieq $outputDirectory -and
      [IO.Path]::GetFileName($resolved) -match '^wix-[a-f0-9]{32}$') {
    Remove-Item -LiteralPath $resolved -Recurse -Force
  }
}
$icon = Join-Path $root 'windows/runner/resources/app_icon.ico'
& $compiler /INPUTCHARSET UTF8 "/DMSI=$msiPath" "/DICON=$icon" "/DOUTPUT=$outputPath" "$source/installer.nsi"
if ($LASTEXITCODE -ne 0) { throw 'NSIS could not build Sky Relink' }
Get-Item -LiteralPath $msiPath, $outputPath
