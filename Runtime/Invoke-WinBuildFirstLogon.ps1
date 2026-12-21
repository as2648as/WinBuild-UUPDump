# 首次登入時機：由排程 WinBuild-FirstLogon 在使用者登入時以 SYSTEM 執行，直到全部完成後自我移除。
Import-Module (Join-Path $PSScriptRoot 'WinBuild.Runtime.psm1') -Force
Invoke-WinBuildFirstLogonRunner | Out-Null
exit 0
