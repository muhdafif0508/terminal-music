# Sets up terminal-music for Windows PowerShell:
#   - installs yt-dlp and mpv with winget if they are missing
#   - puts mpv on your user PATH
#   - loads music.ps1 from your PowerShell profile
# Safe to run again; it skips anything that's already done.

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$mpvDir = 'C:\Program Files\MPV Player'

# Files from a downloaded ZIP are marked as "from the internet" and won't
# load under the RemoteSigned policy until they're unblocked.
Get-ChildItem $here -Filter '*.ps1' | Unblock-File

# Use the saved PATH, in case this window was opened before a recent install.
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' +
            [Environment]::GetEnvironmentVariable('Path', 'User')

function Install-IfMissing([string]$Command, [string]$Id) {
    if (Get-Command $Command -ErrorAction SilentlyContinue) {
        Write-Host "$Command is already installed."
        return
    }
    Write-Host "Installing $Id ..."
    winget install --id $Id -e --accept-source-agreements --accept-package-agreements
}

Install-IfMissing 'yt-dlp' 'yt-dlp.yt-dlp'
Install-IfMissing 'mpv' 'shinchiro.mpv'

# The mpv installer doesn't add itself to PATH.
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
if ((Test-Path "$mpvDir\mpv.exe") -and $userPath -notlike "*$mpvDir*") {
    [Environment]::SetEnvironmentVariable('Path', "$userPath;$mpvDir", 'User')
    Write-Host "Added $mpvDir to your PATH."
}

# Load the commands in every new PowerShell window.
$script = Join-Path $here 'music.ps1'
if (-not (Test-Path $PROFILE)) { New-Item -ItemType File -Path $PROFILE -Force | Out-Null }
$current = Get-Content $PROFILE -Raw
if ($current -and $current.Contains($script)) {
    Write-Host 'Your profile already loads terminal-music.'
} else {
    $line = ". '" + $script.Replace("'", "''") + "'"
    Add-Content -Path $PROFILE -Value "`r`n# terminal-music`r`n$line" -Encoding UTF8
    Write-Host "Added terminal-music to $PROFILE"
}

$policy = Get-ExecutionPolicy -Scope CurrentUser
if ($policy -in 'Undefined', 'Restricted', 'AllSigned') {
    Write-Host ''
    Write-Host "Your execution policy ($policy) may stop the profile from loading. To allow it, run:"
    Write-Host '  Set-ExecutionPolicy -Scope CurrentUser RemoteSigned'
}

Write-Host ''
Write-Host 'Done. Open a new PowerShell window and try: play lofi hip hop'
