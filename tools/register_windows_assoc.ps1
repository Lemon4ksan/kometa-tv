# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Lemon4ksan

<#
.SYNOPSIS
    Register or unregister per-user (HKCU) Windows file associations for Kometa TV.

.DESCRIPTION
    Registers KometaTV.MediaFile under HKCU:\Software\Classes and adds OpenWithProgids
    entries for .mp4, .mkv, .webm, .gif, .webp, .apng, .ivf, and .h264 without requiring
    Administrator privileges.

.PARAMETER ExePath
    Path to kometa-tv.exe. Defaults to kometa-tv.exe beside this script or ..\bin\kometa-tv.exe.

.PARAMETER Unregister
    Remove Kometa TV HKCU ProgID, application registration, and OpenWithProgids entries.
#>

[CmdletBinding()]
param(
    [string]$ExePath = "",
    [switch]$Unregister
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$ProgId = "KometaTV.MediaFile"
$AppKeyName = "kometa-tv.exe"
$Extensions = @(".mp4", ".mkv", ".webm", ".gif", ".webp", ".apng", ".ivf", ".h264")

$ClassesRoot = "HKCU:\Software\Classes"
$ProgIdKey = Join-Path $ClassesRoot $ProgId
$AppRegKey = Join-Path $ClassesRoot "Applications\$AppKeyName"

function Notify-ShellAssocChanged {
    try {
        Add-Type -Namespace "KtvWin32" -Name "ShellNotify" -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("shell32.dll")]
public static extern void SHChangeNotify(int wEventId, uint uFlags, System.IntPtr dwItem1, System.IntPtr dwItem2);
"@ -ErrorAction SilentlyContinue | Out-Null
        [KtvWin32.ShellNotify]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
    } catch {
        Write-Verbose "SHChangeNotify skipped: $_"
    }
}

function Resolve-KometaExe {
    param([string]$Requested)
    if (-not [string]::IsNullOrWhiteSpace($Requested)) {
        $resolved = (Resolve-Path -LiteralPath $Requested).Path
        if (-not (Test-Path -LiteralPath $resolved -PathType Leaf)) {
            throw "kometa-tv.exe not found at: $Requested"
        }
        return $resolved
    }

    $candidates = @(
        (Join-Path $PSScriptRoot "kometa-tv.exe"),
        (Join-Path $PSScriptRoot "..\bin\kometa-tv.exe")
    )
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    throw "Unable to locate kometa-tv.exe. Pass -ExePath <path\to\kometa-tv.exe>."
}

if ($Unregister) {
    foreach ($ext in $Extensions) {
        $openWithKey = Join-Path $ClassesRoot "$ext\OpenWithProgids"
        if (Test-Path -LiteralPath $openWithKey) {
            Remove-ItemProperty -LiteralPath $openWithKey -Name $ProgId -ErrorAction SilentlyContinue
        }
        $appSupported = Join-Path $AppRegKey "SupportedTypes"
        if (Test-Path -LiteralPath $appSupported) {
            Remove-ItemProperty -LiteralPath $appSupported -Name $ext -ErrorAction SilentlyContinue
        }
    }

    if (Test-Path -LiteralPath $ProgIdKey) {
        Remove-Item -LiteralPath $ProgIdKey -Recurse -Force
    }
    if (Test-Path -LiteralPath $AppRegKey) {
        Remove-Item -LiteralPath $AppRegKey -Recurse -Force
    }

    Notify-ShellAssocChanged
    Write-Output "Unregistered Kometa TV HKCU file associations ($($Extensions -join ', '))."
    exit 0
}

$ResolvedExe = Resolve-KometaExe -Requested $ExePath
$OpenCmd = "`"$ResolvedExe`" `"%1`""

# Register ProgID: HKCU:\Software\Classes\KometaTV.MediaFile
New-Item -Path $ProgIdKey -Force | Out-Null
Set-Item -LiteralPath $ProgIdKey -Value "Kometa TV Media File"
New-ItemProperty -LiteralPath $ProgIdKey -Name "FriendlyTypeName" -Value "Kometa TV Media File" -PropertyType String -Force | Out-Null

$defaultIconKey = Join-Path $ProgIdKey "DefaultIcon"
New-Item -Path $defaultIconKey -Force | Out-Null
Set-Item -LiteralPath $defaultIconKey -Value "$ResolvedExe,0"

$progOpenKey = Join-Path $ProgIdKey "shell\open"
New-Item -Path $progOpenKey -Force | Out-Null
Set-Item -LiteralPath $progOpenKey -Value "Open with Kometa TV"

$progCmdKey = Join-Path $progOpenKey "command"
New-Item -Path $progCmdKey -Force | Out-Null
Set-Item -LiteralPath $progCmdKey -Value $OpenCmd

# Register Applications\kometa-tv.exe for Open With dialogs
New-Item -Path $AppRegKey -Force | Out-Null
New-ItemProperty -LiteralPath $AppRegKey -Name "FriendlyAppName" -Value "Kometa TV" -PropertyType String -Force | Out-Null
$appCmdKey = Join-Path $AppRegKey "shell\open\command"
New-Item -Path $appCmdKey -Force | Out-Null
Set-Item -LiteralPath $appCmdKey -Value $OpenCmd
$supportedTypesKey = Join-Path $AppRegKey "SupportedTypes"
New-Item -Path $supportedTypesKey -Force | Out-Null

foreach ($ext in $Extensions) {
    $openWithKey = Join-Path $ClassesRoot "$ext\OpenWithProgids"
    New-Item -Path $openWithKey -Force | Out-Null
    New-ItemProperty -LiteralPath $openWithKey -Name $ProgId -Value "" -PropertyType String -Force | Out-Null
    New-ItemProperty -LiteralPath $supportedTypesKey -Name $ext -Value "" -PropertyType String -Force | Out-Null
}

Notify-ShellAssocChanged
Write-Output "Registered Kometa TV HKCU file associations for: $($Extensions -join ', ')"
Write-Output "Executable: $ResolvedExe"
