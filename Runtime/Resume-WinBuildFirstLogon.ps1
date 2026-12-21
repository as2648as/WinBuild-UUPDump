# 桌面「WinBuild 繼續」捷徑：修正問題後，從失敗的步驟繼續首次登入設定。
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"" -Verb RunAs
    exit
}

Import-Module (Join-Path $PSScriptRoot 'WinBuild.Runtime.psm1') -Force
Resume-WinBuildFirstLogon
Start-ScheduledTask -TaskName 'WinBuild-FirstLogon'
Write-Host '已重新開始 WinBuild 首次登入設定，進度請見記錄：' (Join-Path (Get-WinBuildRuntimePath -Name Logs) 'winbuild.log')
Read-Host '按 Enter 關閉'
