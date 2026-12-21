# PerUser 時機：由 Active Setup 在每位使用者首次登入時以該使用者身分呼叫一次。
Import-Module (Join-Path $PSScriptRoot 'WinBuild.Runtime.psm1') -Force
Invoke-WinBuildPerUserRunner
exit 0
