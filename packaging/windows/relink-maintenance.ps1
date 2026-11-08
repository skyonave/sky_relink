param(
  [Parameter(Mandatory)][ValidateSet('PrepareInstall','Remove')][string]$Operation,
  [ValidateSet('0','1')][string]$CleanCache = '1',
  [ValidateSet('0','1')][string]$CleanData = '1',
  [string]$FixtureRoot
)

$ErrorActionPreference = 'Stop'

function Get-OwnedPath([string]$Parent, [string]$Name) {
  if (!$Parent -or [IO.Path]::GetFileName($Name) -cne $Name -or $Name -in '.', '..') {
    throw 'Invalid Relink directory'
  }
  $root = [IO.Path]::GetFullPath($Parent).TrimEnd('\')
  $path = [IO.Path]::GetFullPath([IO.Path]::Combine($root, $Name))
  if ([IO.Path]::GetDirectoryName($path) -ine $root) { throw 'Invalid Relink directory' }
  return $path
}

function Remove-OwnedEntry([string]$Path) {
  $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
  if (!$item) {
    if ([IO.Directory]::Exists($Path) -or [IO.File]::Exists($Path)) {
      throw 'Cannot inspect a Relink path'
    }
    return
  }
  $link = ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0
  if ($item.PSIsContainer) {
    if (!$link) {
      foreach ($child in [IO.Directory]::EnumerateFileSystemEntries($Path)) {
        Remove-OwnedEntry (Get-OwnedPath $Path ([IO.Path]::GetFileName($child)))
      }
    }
    [IO.Directory]::Delete($Path, $false)
  } else {
    if (!$link -and $item.IsReadOnly) { $item.IsReadOnly = $false }
    [IO.File]::Delete($Path)
  }
}

function Assert-RegularDirectory([string]$Path) {
  $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
  if ($item -and (!$item.PSIsContainer -or
      ($item.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
    throw 'Unexpected Relink directory type'
  }
}

function Get-RelinkClients {
  Get-CimInstance Win32_Process -Filter "Name='sky_relink.exe'"
}

function Stop-InstalledClient([string]$Executable) {
  $running = @(Get-RelinkClients | Where-Object { $_.ExecutablePath -ieq $Executable })
  if (!$running.Count) { return }
  $launcher = Start-Process -FilePath $Executable -ArgumentList '--shutdown' `
    -WorkingDirectory ([IO.Path]::GetDirectoryName($Executable)) -WindowStyle Hidden -PassThru
  if (!$launcher.WaitForExit(3000) -or $launcher.ExitCode -ne 0) {
    throw 'Close Sky Relink from the tray and retry.'
  }
  $deadline = [DateTime]::UtcNow.AddSeconds(8)
  while (@(Get-RelinkClients | Where-Object { $_.ExecutablePath -ieq $Executable }).Count) {
    if ([DateTime]::UtcNow -ge $deadline) { throw 'Close Sky Relink from the tray and retry.' }
    Start-Sleep -Milliseconds 150
  }
}

function Remove-RelinkService([string]$TunnelDirectory) {
  $service = Get-CimInstance Win32_Service -Filter "Name='SkyRelinkTunnel'"
  if (!$service) { return }
  $worker = Get-OwnedPath $TunnelDirectory 'relink_awg_worker.exe'
  if ($service.PathName -notmatch ('^"' + [Regex]::Escape($worker) + '" --service [0-9]+$')) {
    throw 'SkyRelinkTunnel has an unexpected executable.'
  }
  $controller = Get-Service -Name 'SkyRelinkTunnel'
  try {
    if ($controller.Status -ne 'Stopped') {
      if ($controller.Status -ne 'StopPending') { $controller.Stop() }
      $controller.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(9))
    }
  } finally { $controller.Dispose() }
  & "$env:SystemRoot\System32\sc.exe" delete SkyRelinkTunnel | Out-Null
  if ($LASTEXITCODE -notin 0,1060,1072) { throw 'Cannot delete the Relink tunnel service.' }
  $deadline = [DateTime]::UtcNow.AddSeconds(4)
  while (Get-CimInstance Win32_Service -Filter "Name='SkyRelinkTunnel'") {
    if ([DateTime]::UtcNow -ge $deadline) { throw 'Windows is still releasing the Relink service.' }
    Start-Sleep -Milliseconds 150
  }
}

function Remove-RelinkAdapters {
  $adapters = @(Get-NetAdapter -IncludeHidden | Where-Object {
    $_.Name -in 'SkyRelinkTunnel','SkyRelinkRules'
  })
  foreach ($adapter in $adapters) {
    if ($adapter.PnPDeviceID -notmatch '^SWD\\WINTUN\\\{[0-9a-f-]{36}\}$') {
      throw 'A Relink-named adapter is not a Wintun adapter.'
    }
    & "$env:SystemRoot\System32\pnputil.exe" /remove-device $adapter.PnPDeviceID | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Cannot remove the Relink adapter.' }
    $id = $adapter.InterfaceGuid
    if (Get-NetAdapter -IncludeHidden | Where-Object { $_.InterfaceGuid -eq $id }) {
      throw 'Windows is still releasing the Relink adapter.'
    }
  }
}

function Remove-StartupLink([string]$StartupDirectory) {
  $link = Get-OwnedPath $StartupDirectory 'Sky Relink.lnk'
  if ([IO.File]::Exists($link)) {
    $shell = New-Object -ComObject WScript.Shell
    if ($shell.CreateShortcut($link).Description -cmatch '^Sky Relink startup v1 [01][01]$') {
      [IO.File]::Delete($link)
    }
  }
}

try {
  if ($FixtureRoot) {
    $base = [IO.Path]::GetFullPath($FixtureRoot).TrimEnd('\')
    if ([IO.Path]::GetDirectoryName($base) -ine [IO.Path]::GetTempPath().TrimEnd('\') -or
        [IO.Path]::GetFileName($base) -notmatch '^relink-installer-fixture-[0-9a-f]{32}$') {
      throw 'Invalid installer fixture root'
    }
    Assert-RegularDirectory $base
    $programFiles = Get-OwnedPath $base 'Program Files'
    $local = Get-OwnedPath $base 'LocalAppData'
    $startup = Get-OwnedPath $base 'Startup'
  } else {
    $programFiles = $env:ProgramW6432
    if (!$programFiles) { $programFiles = $env:ProgramFiles }
    $local = [Environment]::GetFolderPath('LocalApplicationData')
    $startup = [Environment]::GetFolderPath('Startup')
  }
  $app = Get-OwnedPath $programFiles 'Sky Relink'
  $engines = Get-OwnedPath $programFiles 'SkyRelinkEngines'
  $tunnel = Get-OwnedPath $programFiles 'SkyRelinkTunnel'
  $data = Get-OwnedPath $local 'SkyRelink'
  Assert-RegularDirectory $programFiles
  Assert-RegularDirectory $app

  if (!$FixtureRoot) { Stop-InstalledClient (Get-OwnedPath $app 'sky_relink.exe') }
  if ($Operation -eq 'PrepareInstall') { exit 0 }

  Assert-RegularDirectory $data
  if (!$FixtureRoot) {
    if (@(Get-RelinkClients).Count) { throw 'Close all Sky Relink instances and retry.' }
    Remove-RelinkService $tunnel
    $workers = Get-CimInstance Win32_Process -Filter "Name='relink_awg_worker.exe' OR Name='mihomo.exe' OR Name='sing-box.exe'"
    foreach ($worker in $workers) {
      $path = $worker.ExecutablePath
      if ($path -and [IO.Path]::GetDirectoryName($path) -in $engines,$tunnel,$app) {
        throw 'Windows is still releasing a Relink component.'
      }
    }
    Remove-RelinkAdapters
  }

  Remove-StartupLink $startup
  Remove-OwnedEntry $engines
  Remove-OwnedEntry $tunnel
  if ($CleanCache -eq '1') { Remove-OwnedEntry (Get-OwnedPath $data 'routing') }
  if ([IO.Directory]::Exists($data)) {
    if ($CleanData -eq '1') {
      foreach ($child in [IO.Directory]::EnumerateFileSystemEntries($data)) {
        $name = [IO.Path]::GetFileName($child)
        if ($name -ine 'routing') { Remove-OwnedEntry (Get-OwnedPath $data $name) }
      }
    }
    if ([IO.Directory]::GetFileSystemEntries($data).Length -eq 0) {
      [IO.Directory]::Delete($data, $false)
    }
  }
  Remove-OwnedEntry $app
  exit 0
} catch {
  [Console]::WriteLine($_.Exception.Message)
  exit 1
}
