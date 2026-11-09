param(
  [Parameter(Mandatory)][string]$Makensis,
  [Parameter(Mandatory)][string]$WixDirectory,
  [Parameter(Mandatory)][string]$Maintenance
)

$ErrorActionPreference = 'Stop'
$helper = (Resolve-Path -LiteralPath $Maintenance).Path
$temp = [IO.Path]::GetTempPath().TrimEnd('\')
$root = Join-Path $temp ('relink-installer-fixture-' + [Guid]::NewGuid().ToString('N'))
$payload = Join-Path $root 'payload'
$registry = 'HKCU:\Software\' + [IO.Path]::GetFileName($root)
$custom = Join-Path $root 'Chosen Location'
$relocated = Join-Path $root 'New Location'
$desktop = Join-Path $root 'Desktop/Sky Relink.lnk'
$startMenu = Join-Path $root 'StartMenu/Sky Relink.lnk'
$startup = Join-Path $root 'Startup/Sky Relink.lnk'
$data = Join-Path $root 'LocalAppData/SkyRelink'
$cache = Join-Path $data 'routing'
$neighbor = Join-Path $root 'unrelated'
$junction = Join-Path $root 'junction'
$msiExec = Join-Path $env:SystemRoot 'System32/msiexec.exe'
$packages = @()

function Invoke-Fixture([string]$Executable, [string[]]$Arguments, [int]$Expected = 0) {
  $process = Start-Process -FilePath $Executable -ArgumentList $Arguments -WorkingDirectory $root -WindowStyle Hidden -Wait -PassThru
  try {
    if ($process.ExitCode -ne $Expected) {
      $log = Join-Path $root 'install.log'
      if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 75 | Write-Host }
      throw "Fixture expected $Expected, got $($process.ExitCode): $Executable $Arguments"
    }
  } finally { $process.Dispose() }
}

function Invoke-Msi([string]$Operation, [string]$Package, [string[]]$Properties = @(), [int]$Expected = 0) {
  $argsForMsi = @($Operation, ('"{0}"' -f $Package), '/qn', '/norestart',
    '/l*v', ('"{0}"' -f (Join-Path $root 'install.log'))) + $Properties
  Invoke-Fixture $msiExec $argsForMsi $Expected
}

function Assert-Exists([string]$Path, [bool]$Expected) {
  if ((Test-Path -LiteralPath $Path) -ne $Expected) {
    throw "Unexpected presence of $Path (expected $Expected)"
  }
}

try {
  foreach ($folder in "$payload/data", "$payload/engines", "$root/Startup", $neighbor) {
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
  }
  foreach ($file in 'sky_relink.exe','relink_awg_worker.exe','flutter_windows.dll','data/app','engines/component') {
    Set-Content -LiteralPath (Join-Path $payload $file) -Value 'isolated fixture'
  }
  Copy-Item -LiteralPath $helper -Destination "$payload/relink_setup_maintenance.exe"
  foreach ($version in '0.2.28','0.3.0','0.3.1') {
    $output = Join-Path $root "setup-$version.exe"
    Set-Content -LiteralPath "$payload/data/app" -Value $version
    $options = @{
      Makensis = $Makensis
      WixDirectory = $WixDirectory
      BuildDirectory = $payload
      Output = $output
      FixtureRoot = $root
      FixtureVersion = $version
    }
    & "$PSScriptRoot/package_installer.ps1" @options | Out-Host
    $packages += [IO.Path]::ChangeExtension($output, '.msi')
  }

  Invoke-Msi /i $packages[0]
  Assert-Exists "$root/Sky Relink/sky_relink.exe" $true
  Assert-Exists $startMenu $true
  Assert-Exists $desktop $false
  Invoke-Msi /x $packages[0]
  Assert-Exists $startMenu $false
  Assert-Exists "$root/Sky Relink/sky_relink.exe" $false
  'Default installation and removal PASS'

  Invoke-Msi /i $packages[0] @("INSTALLFOLDER=""$custom""", 'DESKTOP=1', 'STARTMENU=0')
  Assert-Exists "$custom/sky_relink.exe" $true
  Assert-Exists $desktop $true
  Assert-Exists $startMenu $false
  Set-Content -LiteralPath "$custom/unrelated.txt" -Value 'unrelated'
  Invoke-Fixture (Join-Path $root 'setup-0.3.0.exe') @('/S')
  Assert-Exists "$custom/sky_relink.exe" $true
  Invoke-Msi /i $packages[0] -Expected 1603
  if ((Get-Content -LiteralPath "$custom/data/app") -ne '0.3.0') {
    throw 'The installed files do not match the upgraded release'
  }
  Assert-Exists $desktop $true
  Assert-Exists $startMenu $false
  Invoke-Msi /i $packages[2] @("INSTALLFOLDER=""$relocated""", 'DESKTOP=0', 'STARTMENU=1')
  Assert-Exists "$custom/sky_relink.exe" $false
  Assert-Exists "$custom/unrelated.txt" $true
  Assert-Exists "$relocated/sky_relink.exe" $true
  Assert-Exists $desktop $false
  Assert-Exists $startMenu $true
  $shell = New-Object -ComObject WScript.Shell
  if ($shell.CreateShortcut($startMenu).TargetPath -ine (Join-Path $relocated 'sky_relink.exe')) {
    throw 'Shortcut still points to the old installation'
  }
  Invoke-Msi /x $packages[2]
  Assert-Exists "$relocated/sky_relink.exe" $false
  Assert-Exists $startMenu $false
  Assert-Exists $registry $false
  'Custom folder, EXE upgrade, saved shortcuts and relocation PASS'

  Set-Content -LiteralPath "$neighbor/keep.txt" -Value 'unrelated'
  New-Item -ItemType Junction -Path $junction -Target $neighbor | Out-Null
  Invoke-Fixture $helper @('PrepareInstall', ('"{0}\."' -f $neighbor)) 1
  Invoke-Fixture $helper @('PrepareInstall', ('"{0}\."' -f $junction)) 1
  Invoke-Fixture $helper @('PrepareInstall', ('"{0}\new\."' -f $root))
  Assert-Exists "$neighbor/keep.txt" $true
  'Folder validation PASS'

  foreach ($keepCache in 0,1) {
    foreach ($keepData in 0,1) {
      New-Item -ItemType Directory -Path $cache -Force | Out-Null
      Set-Content -LiteralPath "$cache/fixture" -Value 'cache'
      Set-Content -LiteralPath "$data/profiles.bin" -Value 'profiles'
      (Get-Item -LiteralPath "$data/profiles.bin").IsReadOnly = $true
      $shortcut = $shell.CreateShortcut($startup)
      $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32/notepad.exe'
      $shortcut.Description = 'Sky Relink startup v1 11'
      $shortcut.Save()
      Invoke-Fixture $helper @('RemoveUser', $keepCache, $keepData, '--fixture', ('"{0}"' -f $root))
      Assert-Exists "$cache/fixture" ($keepCache -eq 1)
      Assert-Exists "$data/profiles.bin" ($keepData -eq 1)
      Assert-Exists $startup $false
      if ($keepData) { (Get-Item -LiteralPath "$data/profiles.bin").IsReadOnly = $false }
    }
  }
  'Native profile and cache removal options PASS'
} finally {
  foreach ($package in $packages) {
    $cleanupArgs = @('/x', ('"{0}"' -f $package), '/qn', '/norestart')
    $cleanup = Start-Process -FilePath $msiExec -ArgumentList $cleanupArgs -WindowStyle Hidden -Wait -PassThru
    $cleanup.Dispose()
  }
  if (Test-Path -LiteralPath $junction) { [IO.Directory]::Delete($junction, $false) }
  if ((Test-Path -LiteralPath $root) -and [IO.Path]::GetDirectoryName($root) -ieq $temp -and
      [IO.Path]::GetFileName($root) -match '^relink-installer-fixture-[0-9a-f]{32}$') {
    Remove-Item -LiteralPath $root -Recurse -Force
  }
}
