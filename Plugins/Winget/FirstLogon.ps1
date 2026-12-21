# 首次登入由 SYSTEM 委派互動使用者執行 winget，並依結果暫停失敗流程。
#Requires -Version 5.1
param($Context)

$ErrorActionPreference = 'Stop'
$stateDir = Get-WinBuildRuntimePath -Name State
New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
$resultPath = Join-Path $stateDir ('winget-result-{0}.json' -f [Guid]::NewGuid().ToString('N'))
$workerPath = Join-Path $Context.PluginDir 'Invoke-WingetWorker.ps1'
$packages = @($Context.Config.Packages | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
$arguments = '-ResultPath "{0}" -RuntimeRoot "{1}"' -f $resultPath, $Context.RuntimeRoot

try {
    Write-WinBuildLog -Source 'Winget' -Message "以使用者身分啟動 winget 安裝工作 ($($packages.Count) 個套件)，等待完成..."
    $exitCode = Invoke-WinBuildAsUser -FilePath $workerPath -ArgumentList $arguments
    if (-not (Test-Path -LiteralPath $resultPath -PathType Leaf)) {
        throw ('winget 安裝工作未產生結果檔 (LastTaskResult=0x{0:X8})' -f [int]$exitCode)
    }

    $result = Get-Content -LiteralPath $resultPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $failed = @()
    foreach ($item in @($result.packages)) {
        $code = '0x{0:X8}' -f [int]$item.exitCode
        if ($item.ok) {
            Write-WinBuildLog -Source 'Winget' -Message "  [$($item.id)] OK ($code $($item.message))"
        }
        else {
            Write-WinBuildLog -Source 'Winget' -Message "  [$($item.id)] 失敗 ($code)" -Level ERROR
            $failed += "$($item.id) ($code)"
        }
    }
    if ($result.error) {
        throw "winget 安裝流程中止：$($result.error)"
    }
    if ($failed.Count -gt 0) {
        throw "winget 套件安裝失敗：$($failed -join ', ')"
    }
    Write-WinBuildLog -Source 'Winget' -Message 'winget 套件全部安裝完成'
}
finally {
    Remove-Item -LiteralPath $resultPath -Force -ErrorAction SilentlyContinue
}
