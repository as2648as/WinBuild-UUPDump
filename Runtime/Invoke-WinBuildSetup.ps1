# Setup 時機：由 SetupComplete.cmd 以 SYSTEM 呼叫一次。不可重新開機，也不讓錯誤中斷 Windows 安裝。
Import-Module (Join-Path $PSScriptRoot 'WinBuild.Runtime.psm1') -Force
Invoke-WinBuildSetupRunner
exit 0
