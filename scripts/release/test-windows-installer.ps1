param(
  [string]$InstallerScript = "$PSScriptRoot/../../target/debug/nsis/x64/installer.nsi",
  [string]$MakeNsis = "$env:LOCALAPPDATA/tauri/NSIS/makensis.exe"
)

# Exercise the generated Tauri installer and the real hooks. Redirect HKCU and
# shell folders so installation, repair and removal never touch the user's app.
$ErrorActionPreference = 'Stop'
$InstallerScript = (Resolve-Path -LiteralPath $InstallerScript).Path
$sourceDir = Split-Path -Parent $InstallerScript
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ("asterjot-installer-" + [guid]::NewGuid().ToString('N'))
$registryPath = 'Software\AsterJotInstallerTests\' + [guid]::NewGuid().ToString('N')
$desktopDir = Join-Path $sandbox 'Desktop'
$programsDir = Join-Path $sandbox 'Programs'
$installDir = Join-Path $sandbox 'App'
$setup = Join-Path $sandbox 'installer-smoke.exe'
$product = 'AsterJot'
$desktopLink = Join-Path $desktopDir "$product.lnk"
$startLink = Join-Path $programsDir "$product.lnk"
$appId = 'app.stardeskbox.desktop'

function Invoke-Installer([string]$File, [string]$Arguments) {
  $process = Start-Process -FilePath $File -ArgumentList $Arguments -WindowStyle Hidden -PassThru
  if (-not $process.WaitForExit(30000)) {
    $process.Kill()
    throw "Installer timed out: $Arguments"
  }
  if ($process.ExitCode -ne 0) { throw "Installer exited with $($process.ExitCode): $Arguments" }
}

function Assert-Shortcuts {
  $shell = New-Object -ComObject WScript.Shell
  $shellApp = New-Object -ComObject Shell.Application
  foreach ($link in @($desktopLink, $startLink)) {
    if (-not (Test-Path -LiteralPath $link)) { throw "Missing shortcut: $link" }
    $shortcut = $shell.CreateShortcut($link)
    if ($shortcut.TargetPath -ne (Join-Path $installDir 'asterjot-desktop.exe')) {
      throw "Wrong shortcut target: $($shortcut.TargetPath)"
    }
    $folder = $shellApp.Namespace((Split-Path -Parent $link))
    $item = $folder.ParseName((Split-Path -Leaf $link))
    if ($item.ExtendedProperty('System.AppUserModel.ID') -ne $appId) {
      throw "Wrong AppUserModelID: $link"
    }
  }
}

try {
  New-Item -ItemType Directory -Path $sandbox, $desktopDir, $programsDir -Force | Out-Null
  $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($registryPath)
  # Avoid downloading WebView2 on machines without it during the isolated test.
  $webview = $key.CreateSubKey('Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}')
  $webview.SetValue('pv', '999.0.0.0')
  $webview.Dispose()
  $key.Dispose()

  $redirectRegistry = @'
  System::Call 'advapi32::RegOpenKeyExW(p 0x80000001, w "REGISTRY_PATH", i 0, i 0xf003f, *p .r0) i .r1'
  StrCmp $1 0 +2
    Abort
  System::Call 'advapi32::RegOverridePredefKey(p 0x80000001, p r0) i .r1'
  System::Call 'advapi32::RegCloseKey(p r0)'
  StrCmp $1 0 +2
    Abort
'@
  $redirectRegistry = $redirectRegistry.Replace('REGISTRY_PATH', $registryPath)
  $script = Get-Content -LiteralPath $InstallerScript -Raw
  if ($script -notmatch '!define INSTALLMODE "currentUser"') { throw 'Test requires the current-user installer' }
  $script = $script.Replace('Function .onInit', "Function .onInit`n$redirectRegistry")
  $script = $script.Replace('Function un.onInit', "Function un.onInit`n$redirectRegistry")
  $script = $script.Replace('SetCompressor /SOLID "lzma"', 'SetCompress off')
  $script = $script.Replace('!define OUTFILE "nsis-output.exe"', ('!define OUTFILE "' + $setup + '"'))
  # Includes contain the actual project hook and Tauri shortcut helpers.
  $hookMatch = [regex]::Match($script, '!include "([^"]*nsis-hooks\.nsh)"')
  if (-not $hookMatch.Success) { throw 'Generated installer does not include the project hooks' }
  $hookPath = Join-Path $sandbox 'nsis-hooks.nsh'
  $hook = Get-Content -LiteralPath $hookMatch.Groups[1].Value -Raw
  $hook = $hook.Replace('$DESKTOP', $desktopDir).Replace('$SMPROGRAMS', $programsDir)
  Set-Content -LiteralPath $hookPath -Value $hook -Encoding utf8
  $script = $script.Replace($hookMatch.Groups[1].Value, $hookPath)
  $script = $script.Replace('$DESKTOP', $desktopDir).Replace('$SMPROGRAMS', $programsDir)
  $script = '!addincludedir "' + $sourceDir + '"' + "`n" + $script
  $testScript = Join-Path $sandbox 'installer.nsi'
  Set-Content -LiteralPath $testScript -Value $script -Encoding utf8
  & $MakeNsis -INPUTCHARSET UTF8 -V2 $testScript
  if ($LASTEXITCODE -ne 0) { throw 'Failed to compile the isolated installer' }

  # This is also the path used after the legacy-name reinstall hook relaunches.
  Invoke-Installer $setup "/S /UPDATE /D=$installDir"
  Assert-Shortcuts
  Write-Output 'PASS: update/migration creates missing desktop and Start menu shortcuts with AppUserModelID'

  Remove-Item -LiteralPath $desktopLink, $startLink
  Invoke-Installer $setup "/S /UPDATE /D=$installDir"
  Assert-Shortcuts
  Write-Output 'PASS: reinstall repairs missing shortcuts'

  $desktopHash = (Get-FileHash -LiteralPath $desktopLink).Hash
  $startHash = (Get-FileHash -LiteralPath $startLink).Hash
  Invoke-Installer $setup "/P /UPDATE /D=$installDir"
  Assert-Shortcuts
  if ((Get-FileHash -LiteralPath $desktopLink).Hash -ne $desktopHash -or
      (Get-FileHash -LiteralPath $startLink).Hash -ne $startHash) {
    throw 'Update rewrote an existing shortcut'
  }
  Write-Output 'PASS: passive reinstall preserves existing shortcuts'

  Remove-Item -LiteralPath $desktopLink, $startLink
  Invoke-Installer $setup "/S /UPDATE /NS /D=$installDir"
  if ((Test-Path $desktopLink) -or (Test-Path $startLink)) { throw '/NS created shortcuts' }
  Write-Output 'PASS: explicit /NS still suppresses shortcuts'

  Invoke-Installer $setup "/S /D=$installDir"
  Assert-Shortcuts
  Write-Output 'PASS: normal silent installation creates shortcuts'

  $uninstallKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("$registryPath\Software\Microsoft\Windows\CurrentVersion\Uninstall\$product")
  if ($null -eq $uninstallKey) { throw 'Missing Installed apps registration' }
  if ($uninstallKey.GetValue('DisplayName') -ne $product) { throw 'Wrong Installed apps name' }
  $uninstallKey.Dispose()
  Write-Output 'PASS: Windows Installed apps registration'

  Invoke-Installer (Join-Path $installDir 'uninstall.exe') "/S _?=$installDir"
  if ((Test-Path $desktopLink) -or (Test-Path $startLink)) { throw 'Uninstall left shortcuts behind' }
  Write-Output 'PASS: uninstall removes shortcuts'
} finally {
  [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($registryPath, $false)
  # Only the GUID-named directory created above may be removed recursively.
  if ((Split-Path -Parent $sandbox) -ne ([IO.Path]::GetTempPath()).TrimEnd('\')) {
    throw "Unexpected sandbox path: $sandbox"
  }
  Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}
