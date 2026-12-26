# 安裝期間在公用桌面放置「安裝軟體清單.ps1」(可編輯的 winget 套件清單) 與以系統管理員執行它的「安裝軟體」捷徑。
# 清單已存在時保留不覆蓋；config.psd1 的 DesktopPackages 為空時不放置。
#Requires -Version 5.1
param($Context)

$ErrorActionPreference = 'Stop'
. (Join-Path $Context.PluginDir 'Winget.Helpers.ps1')

$packages = @($Context.Config.DesktopPackages | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
if ($packages.Count -eq 0) {
    Write-WinBuildLog -Source 'Winget' -Message '沒有設定桌面安裝清單 (DesktopPackages)，略過'
    return
}

$desktop = Get-WingetDesktopPath
$listPath = Join-Path $desktop '安裝軟體清單.ps1'
if (Test-Path -LiteralPath $listPath -PathType Leaf) {
    Write-WinBuildLog -Source 'Winget' -Message "桌面已有 $listPath，保留不覆蓋"
}
else {
    $text = Get-WingetListScript -Package $packages -AppRoot $Context.Config.AppRoot -GameRoot $Context.Config.GameRoot -Game $Context.Config.Games -FolderName $Context.Config.FolderNames `
        -InstallerPath (Join-Path $Context.PluginDir 'Install-DesktopPackage.ps1')
    # Windows PowerShell 5.1 需要 BOM 才能正確讀取中文。
    [IO.File]::WriteAllText($listPath, $text, (New-Object System.Text.UTF8Encoding $true))
}
Add-WingetDesktopShortcut -Path (Join-Path $desktop '安裝軟體.lnk') -ListPath $listPath
Write-WinBuildLog -Source 'Winget' -Message "已在公用桌面放置安裝軟體捷徑與清單 ($($packages.Count) 個套件)"
