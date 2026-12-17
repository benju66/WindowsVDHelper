<#
.SYNOPSIS
  Starts a Windows Sandbox for Claude and puts it on its own virtual desktop, so Claude can use a computer there
  while you keep working on your own desktops.

.DESCRIPTION
  Double-click ClaudeSandbox.cmd instead of running this directly. No admin rights needed (except once, to turn on
  Windows Sandbox).

  Why a sandbox: virtual desktops share one mouse, keyboard and screen, so Claude's computer use (which takes
  screenshots and clicks) would act on whatever desktop you are looking at. Windows Sandbox is a separate,
  throwaway Windows with its own mouse, keyboard and screen; Claude works inside it, and its window lives on the
  "Claude" desktop.

  What it does:
    - creates %USERPROFILE%\ClaudeSandbox with three folders the sandbox can see:
        Inbox   files for Claude          (read-only in the sandbox)
        Outbox  files Claude gives back    (read-write)
        Setup   the sandbox's start script and an Installer folder (read-only in the sandbox)
      Nothing else on your computer is visible in the sandbox.
    - starts the sandbox; inside, it installs the Claude desktop app from Setup\Installer if you saved the
      installer there, or opens claude.com/download
    - with Windows VD Helper running: creates a desktop named "Claude" (if there is none) and moves the sandbox
      window there

  The sandbox is wiped when you close it: you sign in to Claude (and turn on computer use) each time.
  Windows Sandbox needs Windows 10/11 Pro, Enterprise or Education.

.PARAMETER Root
  The folder for Inbox, Outbox and Setup. Default: %USERPROFILE%\ClaudeSandbox

.PARAMETER DesktopName
  The virtual desktop the sandbox goes to. Default: Claude

.PARAMETER MemoryMB
  The sandbox's memory. Default: 8192

.PARAMETER Clipboard
  Share the clipboard with the sandbox (off by default: whatever you copy would be readable inside it).

.PARAMETER Background
  Stay on your current desktop instead of going to the Claude desktop (once you're signed in in the sandbox).
#>
param(
    [string] $Root = (Join-Path $env:USERPROFILE 'ClaudeSandbox'),
    [string] $DesktopName = 'Claude',
    [ValidateRange(2048, 65536)][int] $MemoryMB = 8192,
    [switch] $Clipboard,
    [switch] $Background
)

$ErrorActionPreference = 'Stop'
$sandboxRoot = 'C:\Claude' # where the folders appear inside the sandbox
# The sandbox window: its process name differs between Windows versions, its title is "Windows Sandbox"
$windowProcessPattern = 'WindowsSandbox*'

#region Windows Sandbox available?

$sandboxExe = Join-Path $env:windir 'System32\WindowsSandbox.exe'
if (-not (Test-Path $sandboxExe) -and -not (Get-Command 'wsb.exe' -ErrorAction SilentlyContinue)) {
    $edition = (Get-CimInstance Win32_OperatingSystem).Caption
    Write-Host "Windows Sandbox is not turned on ($edition)." -ForegroundColor Yellow
    if ($edition -match 'Home') {
        Write-Host 'Windows Home has no Windows Sandbox: it needs Windows 10/11 Pro, Enterprise or Education.'
        return
    }
    Write-Host 'Turning it on needs admin rights and a restart. It also needs virtualization turned on in the BIOS/UEFI.'
    $answer = Read-Host 'Turn on Windows Sandbox now? (y/n)'
    if ($answer -match '^y') {
        Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile', '-Command', 'Enable-WindowsOptionalFeature -Online -FeatureName Containers-DisposableClientVM -All -NoRestart; pause'
        Write-Host 'Restart Windows, then run ClaudeSandbox.cmd again.' -ForegroundColor Green
    }
    return
}

#endregion

#region Windows VD Helper (the control channel, through the app's command line)

$appExe = $null
$appPathFile = Join-Path $env:APPDATA 'WindowsVirtualDesktopHelper\app-path.txt'
if (Test-Path $appPathFile) {
    $candidate = (Get-Content $appPathFile -Raw).Trim()
    if ($candidate -and (Test-Path $candidate)) { $appExe = $candidate }
}

# Sends one request to the running app (see Source\App\ControlServer.cs), returns the answer, or $null if the app
# isn't running. Throws if the app answers with an error.
function Invoke-VDHelper([hashtable] $request) {
    if (-not $appExe) { return $null }
    $json = ConvertTo-Json $request -Compress
    # One command line argument: quotes escaped, and backslashes before a quote (or at the end) doubled
    $arg = '"' + (($json -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1') + '"'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $appExe
    $psi.Arguments = '--send ' + $arg
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.CreateNoWindow = $true
    $process = [System.Diagnostics.Process]::Start($psi)
    $output = $process.StandardOutput.ReadToEnd()
    $process.WaitForExit()
    if ($process.ExitCode -eq 2) { return $null } # not running
    if (-not $output) { throw "Windows VD Helper did not answer ($($request.cmd))" }
    $response = $output | ConvertFrom-Json
    if (-not $response.ok) { throw "Windows VD Helper: $($response.error)" }
    return $response
}

function Get-SandboxWindows {
    $response = Invoke-VDHelper @{ cmd = 'windows' }
    if (-not $response) { return @() }
    return @($response.windows | Where-Object { $_.process -like $windowProcessPattern -or $_.title -eq 'Windows Sandbox' })
}

# The index of the desktop named $DesktopName, created if there is none. -1 if desktops can't be managed.
function Get-ClaudeDesktop {
    $status = Invoke-VDHelper @{ cmd = 'status' }
    if (-not $status) {
        Write-Host 'Windows VD Helper is not running: the sandbox opens on this desktop.' -ForegroundColor Yellow
        return -1
    }
    $existing = @($status.desktops | Where-Object { $_.name -eq $DesktopName })
    if ($existing.Count -gt 0) { return [int]$existing[0].index }
    if (-not $status.extended) {
        Write-Host "Creating desktops needs Windows 11 24H2 or later: the sandbox opens on this desktop." -ForegroundColor Yellow
        return -1
    }
    $created = Invoke-VDHelper @{ cmd = 'new'; switch = $false }
    Invoke-VDHelper @{ cmd = 'rename'; desktop = $created.desktop; name = $DesktopName } | Out-Null
    Write-Host "Created the desktop `"$DesktopName`"."
    return [int]$created.desktop
}

#endregion

#region Folders and the sandbox configuration

$inbox = Join-Path $Root 'Inbox'
$outbox = Join-Path $Root 'Outbox'
$setup = Join-Path $Root 'Setup'
$installerDir = Join-Path $setup 'Installer'
foreach ($dir in $inbox, $outbox, $setup, $installerDir) { New-Item -ItemType Directory -Force $dir | Out-Null }

# Runs inside the sandbox at logon (from the read-only Setup folder, so nothing in the sandbox can change it)
$logonScript = @'
$ErrorActionPreference = 'Continue'
$root = 'C:\Claude'
$desktop = [Environment]::GetFolderPath('Desktop')
$shell = New-Object -ComObject WScript.Shell
foreach ($folder in @(@('Inbox (read-only)', "$root\Inbox"), @('Outbox', "$root\Outbox"))) {
    $link = $shell.CreateShortcut((Join-Path $desktop ($folder[0] + '.lnk')))
    $link.TargetPath = $folder[1]
    $link.Save()
}
Set-Content (Join-Path $desktop 'Read me.txt') @"
This is a throwaway Windows (Windows Sandbox) for Claude. It is wiped when its window is closed.

1. Install the Claude desktop app (it starts by itself if its installer was saved in
   ClaudeSandbox\Setup\Installer on your computer; otherwise download it from claude.com/download).
2. Sign in, and turn on Computer use (Settings > System > Computer use, or Settings > Capabilities).
3. Give Claude its task. It can see only this sandbox.

Files: the Inbox folder holds what you put in ClaudeSandbox\Inbox on your computer (read-only here).
Anything saved to Outbox appears in ClaudeSandbox\Outbox on your computer.
"@
$installer = Get-ChildItem "$root\Setup\Installer" -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in '.msix', '.msixbundle', '.exe' } |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
$installed = $false
if ($installer) {
    try {
        # Copied first: installers may not run from a mapped folder
        $local = Join-Path $env:TEMP $installer.Name
        Copy-Item $installer.FullName $local -Force
        if ($installer.Extension -eq '.exe') {
            Start-Process $local
        } else {
            Add-AppxPackage -Path $local
            $app = Get-StartApps | Where-Object { $_.Name -like 'Claude*' } | Select-Object -First 1
            if ($app) { Start-Process ('shell:AppsFolder\' + $app.AppID) }
        }
        $installed = $true
    } catch {
        Add-Content (Join-Path $desktop 'Read me.txt') "`r`nThe installer failed: $($_.Exception.Message)"
    }
}
if (-not $installed) { Start-Process 'https://claude.com/download' }
'@
Set-Content -Path (Join-Path $setup 'sandbox-logon.ps1') -Value $logonScript -Encoding UTF8

function Get-XmlText([string] $text) { return [System.Security.SecurityElement]::Escape($text) }

$clipboardSetting = 'Disable'
if ($Clipboard) { $clipboardSetting = 'Enable' }
$wsb = @"
<Configuration>
  <vGPU>Enable</vGPU>
  <Networking>Enable</Networking>
  <MemoryInMB>$MemoryMB</MemoryInMB>
  <ClipboardRedirection>$clipboardSetting</ClipboardRedirection>
  <AudioInput>Disable</AudioInput>
  <VideoInput>Disable</VideoInput>
  <PrinterRedirection>Disable</PrinterRedirection>
  <MappedFolders>
    <MappedFolder>
      <HostFolder>$(Get-XmlText $inbox)</HostFolder>
      <SandboxFolder>$sandboxRoot\Inbox</SandboxFolder>
      <ReadOnly>true</ReadOnly>
    </MappedFolder>
    <MappedFolder>
      <HostFolder>$(Get-XmlText $outbox)</HostFolder>
      <SandboxFolder>$sandboxRoot\Outbox</SandboxFolder>
      <ReadOnly>false</ReadOnly>
    </MappedFolder>
    <MappedFolder>
      <HostFolder>$(Get-XmlText $setup)</HostFolder>
      <SandboxFolder>$sandboxRoot\Setup</SandboxFolder>
      <ReadOnly>true</ReadOnly>
    </MappedFolder>
  </MappedFolders>
  <LogonCommand>
    <Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $sandboxRoot\Setup\sandbox-logon.ps1</Command>
  </LogonCommand>
</Configuration>
"@
$wsbPath = Join-Path $Root 'Claude.wsb'
Set-Content -Path $wsbPath -Value $wsb -Encoding UTF8

#endregion

#region Start the sandbox and move its window to the Claude desktop

$target = Get-ClaudeDesktop
$follow = -not $Background
$before = @(Get-SandboxWindows)

if ($before.Count -gt 0) {
    # Only one sandbox can run at a time: bring the running one to the Claude desktop
    Write-Host 'The sandbox is already running.'
    if ($target -ge 0) {
        foreach ($window in $before) { Invoke-VDHelper @{ cmd = 'move'; hwnd = $window.hwnd; desktop = $target; follow = $false } | Out-Null }
        if ($follow) { Invoke-VDHelper @{ cmd = 'switch'; desktop = $target } | Out-Null }
    }
    return
}

if (-not (Get-ChildItem $installerDir -File -ErrorAction SilentlyContinue)) {
    Write-Host "Tip: save the Claude installer from claude.com/download in $installerDir and the sandbox installs it by itself."
}
Write-Host 'Starting Windows Sandbox...'
Start-Process -FilePath $wsbPath

if ($target -lt 0) { return }
# The window can take a while to appear, and may be replaced while the sandbox starts: every new sandbox window is
# moved, until none has appeared for a while
$known = @{}
foreach ($window in $before) { $known[[string]$window.hwnd] = $true }
$deadline = (Get-Date).AddSeconds(120)
$lastMoved = $null
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 700
    foreach ($window in Get-SandboxWindows) {
        if ($known.ContainsKey([string]$window.hwnd)) { continue }
        $known[[string]$window.hwnd] = $true
        try {
            Invoke-VDHelper @{ cmd = 'move'; hwnd = $window.hwnd; desktop = $target; follow = ($follow -and -not $lastMoved) } | Out-Null
            $lastMoved = Get-Date
        } catch {
            Write-Host "Could not move the sandbox window: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
    if ($lastMoved -and ((Get-Date) - $lastMoved).TotalSeconds -gt 15) { break }
}
if (-not $lastMoved) {
    Write-Host 'The sandbox window did not show up: move it to the Claude desktop yourself (tray menu or Ctrl+Shift+Win+Right).' -ForegroundColor Yellow
    return
}

$number = $target + 1
Write-Host "The sandbox is on the `"$DesktopName`" desktop (desktop $number)." -ForegroundColor Green
if ($number -le 9) { Write-Host "Ctrl+Alt+$number goes there, Ctrl+Alt+~ comes back to where you were." }
Write-Host 'Keep the sandbox window open (not minimized) while Claude works; closing it wipes the sandbox.'

#endregion
