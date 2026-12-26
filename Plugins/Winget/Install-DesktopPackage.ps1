# 桌面「安裝軟體清單.ps1」呼叫的安裝程式：以系統管理員身分用 winget 同時安裝清單中的套件，顯示進度與結果。
#Requires -Version 5.1
# $AppRoot、$GameRoot、$Game、$FolderName 決定安裝位置 (見 Winget.Helpers.ps1 的 Get-WingetInstallLocation)；舊版清單沒有傳入根目錄時裝到預設位置，沒有傳入 $FolderName 時以識別碼為資料夾名稱。
param(
    [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Package,
    [string]$AppRoot,
    [string]$GameRoot,
    [string[]]$Game,
    [hashtable]$FolderName,
    [Parameter(Mandatory)][string]$ListPath
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Host.UI.RawUI.WindowTitle = 'WinBuild 安裝軟體'

$principal = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    # 不是從捷徑啟動 (例如右鍵「用 PowerShell 執行」)：以系統管理員身分重新執行清單。
    Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs `
        -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$ListPath`""
    return
}

$runtimeModule = Join-Path (Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent) 'Runtime\WinBuild.Runtime.psm1'
if (Test-Path -LiteralPath $runtimeModule -PathType Leaf) { Import-Module $runtimeModule -Force }
. (Join-Path $PSScriptRoot 'Winget.Helpers.ps1')

function Write-DesktopStatus {
    param([Parameter(Mandatory)][string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO')

    $color = @{ INFO = 'Gray'; WARN = 'Yellow'; ERROR = 'Red' }[$Level]
    Write-Host ('{0:HH:mm:ss} {1}' -f (Get-Date), $Message) -ForegroundColor $color
    if (Get-Command Write-WinBuildLog -ErrorAction SilentlyContinue) {
        Write-WinBuildLog -Source 'Winget.Desktop' -Message $Message -Level $Level
    }
}

$logDirectory = Join-Path $env:TEMP 'WinBuild-winget'
try {
    Write-Host "WinBuild 安裝軟體：清單 $ListPath" -ForegroundColor Cyan
    $winget = Get-WingetPath
    if (-not $winget) { throw '找不到 winget。請確認首次登入設定已完成，或從 Microsoft Store 安裝「應用程式安裝程式」。' }

    $results = @()
    $packages = @($Package | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($packages.Count -eq 0) {
        Write-DesktopStatus -Message '清單中沒有要安裝的軟體。' -Level WARN
    }
    else {
        Write-DesktopStatus -Message "更新 winget 來源，準備同時安裝 $($packages.Count) 個套件..."
        Sync-WingetSource -Winget $winget
        $results = @(Install-WingetPackage -Winget $winget -Id $packages -AppRoot $AppRoot -GameRoot $GameRoot -Game $Game -FolderName $FolderName -LogDirectory $logDirectory -OnStatus {
                param($Message, $Level)
                Write-DesktopStatus -Message $Message -Level $Level
            })
    }

    $failed = @($results | Where-Object { -not $_.ok })
    if ($failed.Count -eq 0) {
        Write-Host "`n完成：$($results.Count) 個套件全部成功。" -ForegroundColor Green
    }
    else {
        Write-Host "`n完成：$($results.Count - $failed.Count) 個成功，$($failed.Count) 個失敗：" -ForegroundColor Red
        foreach ($item in $failed) { Write-Host ('  {0} (0x{1:X8})' -f $item.id, [int]$item.exitCode) -ForegroundColor Red }
        Write-Host "各套件的 winget 輸出：$logDirectory" -ForegroundColor Yellow
    }
}
catch {
    Write-DesktopStatus -Message "安裝中止：$($_.Exception.Message)" -Level ERROR
}
Read-Host "`n按 Enter 關閉" | Out-Null
