param([Parameter(Mandatory)][string]$Makensis)

$ErrorActionPreference = 'Stop'
$compiler = (Resolve-Path -LiteralPath $Makensis).Path
$source = (Resolve-Path -LiteralPath "$PSScriptRoot/../packaging/windows/installer.nsi").Path
$temp = [IO.Path]::GetTempPath().TrimEnd('\')
$root = [IO.Path]::GetFullPath((Join-Path $temp ('relink-installer-fixture-' + [Guid]::NewGuid().ToString('N'))))
$payload = Join-Path $root 'payload'
$app = Join-Path $root 'Program Files/Sky Relink'
$data = Join-Path $root 'LocalAppData/SkyRelink'
$cache = Join-Path $data 'routing'
$setup = Join-Path $root 'Setup.exe'
$startMenu = Join-Path $root 'StartMenu/Sky Relink.lnk'
$startup = Join-Path $root 'Startup/Sky Relink.lnk'
$engines = Join-Path $root 'Program Files/SkyRelinkEngines'
$tunnel = Join-Path $root 'Program Files/SkyRelinkTunnel'
$neighbor = Join-Path $root 'unrelated'
$junction = Join-Path $app 'fixture-junction'

function Invoke-Fixture([string]$Executable, [string[]]$Arguments) {
  $process = Start-Process -FilePath $Executable -ArgumentList $Arguments `
    -WorkingDirectory $root -WindowStyle Hidden -Wait -PassThru
  try {
    if ($process.ExitCode -ne 0) { throw "Fixture failed ($($process.ExitCode)): $Executable" }
  } finally { $process.Dispose() }
}

function Assert-Exists([string]$Path, [bool]$Expected) {
  if ((Test-Path -LiteralPath $Path) -ne $Expected) {
    throw "Unexpected presence of $Path (expected $Expected)"
  }
}

try {
  foreach ($folder in "$payload/data","$payload/engines", "$root/Startup", $neighbor) {
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
  }
  foreach ($file in 'sky_relink.exe','relink_awg_worker.exe','flutter_windows.dll','data/app','engines/component') {
    Set-Content -LiteralPath (Join-Path $payload $file) -Value 'isolated fixture'
  }
  Set-Content -LiteralPath "$neighbor/keep.txt" -Value 'unrelated'
  & $compiler /V2 /INPUTCHARSET UTF8 '/DVERSION=0.1.0+23' "/DPAYLOAD=$payload" "/DOUTPUT=$setup" "/DFIXTURE_ROOT=$root" $source
  if ($LASTEXITCODE -ne 0) { throw 'Could not compile installer fixture' }
  foreach ($keepCache in $false,$true) {
    foreach ($keepData in $false,$true) {
      Invoke-Fixture $setup @('/S')
      Assert-Exists "$app/sky_relink.exe" $true
      Assert-Exists $startMenu $true
      foreach ($folder in $cache,$engines,$tunnel) {
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        Set-Content -LiteralPath "$folder/fixture" -Value 'owned'
      }
      Set-Content -LiteralPath "$data/profiles.bin" -Value 'profiles'
      Set-Content -LiteralPath "$data/process-rules.json" -Value 'rules'
      $shell = New-Object -ComObject WScript.Shell
      $shortcut = $shell.CreateShortcut($startup)
      $shortcut.TargetPath = Join-Path $env:SystemRoot 'System32/notepad.exe'
      $shortcut.Description = 'Sky Relink startup v1 11'
      $shortcut.Save()
      New-Item -ItemType Junction -Path $junction -Target $neighbor | Out-Null

      Invoke-Fixture $setup @('/S')
      Assert-Exists "$data/profiles.bin" $true
      Assert-Exists "$cache/fixture" $true
      Assert-Exists $startup $true

      $flags = @('/S')
      if ($keepCache) { $flags += '/KEEPCACHE' }
      if ($keepData) { $flags += '/KEEPDATA' }
      Invoke-Fixture "$app/Uninstall.exe" $flags
      foreach ($path in $app,$engines,$tunnel,$startMenu,$startup) { Assert-Exists $path $false }
      Assert-Exists "$neighbor/keep.txt" $true
      Assert-Exists "$cache/fixture" $keepCache
      Assert-Exists "$data/profiles.bin" $keepData
      Assert-Exists "$data/process-rules.json" $keepData
      Assert-Exists $data ($keepCache -or $keepData)
      "Installer fixture keepCache=$keepCache keepData=$keepData PASS"
    }
  }
} finally {
  if (Test-Path -LiteralPath $junction) {
    $item = Get-Item -LiteralPath $junction -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
      [IO.Directory]::Delete($junction, $false)
    }
  }
  if ((Test-Path -LiteralPath $root) -and [IO.Path]::GetDirectoryName($root) -ieq $temp -and
      [IO.Path]::GetFileName($root) -match '^relink-installer-fixture-[0-9a-f]{32}$') {
    Remove-Item -LiteralPath $root -Recurse -Force
  }
}
