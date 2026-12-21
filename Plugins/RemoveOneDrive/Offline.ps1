#Requires -Version 7.4
# 移除內建 OneDrive：刪除新使用者首次登入時安裝 OneDrive 的 OneDriveSetup.exe，
# 並以官方原則 DisableFileSyncNGSC 在機器層級封鎖，避免之後重新佈署。
# 來源：https://www.tenforums.com/installation-upgrade/20916-remove-onedrive-windows-10-image.html
param($Context)

Invoke-WinBuildRegistryData -MountDir $Context.MountDir -Data @{
    registry = @(@{ hive = 'Software'; path = 'Policies\Microsoft\Windows\OneDrive'; values = @{ DisableFileSyncNGSC = 1 } })
}

foreach ($relative in 'Windows\System32\OneDriveSetup.exe', 'Windows\SysWOW64\OneDriveSetup.exe') {
    $path = Join-Path $Context.MountDir $relative
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
    try {
        Remove-Item -LiteralPath $path -Force -ErrorAction Stop
    }
    catch {
        # 映像中的檔案由 TrustedInstaller 擁有：取得擁有權並授予 Administrators 完全控制後重試。
        & takeown.exe /F $path /A | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "無法取得 $relative 的擁有權" }
        & icacls.exe $path /grant '*S-1-5-32-544:F' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "無法授予 $relative 的存取權限" }
        Remove-Item -LiteralPath $path -Force -ErrorAction Stop
    }
    "已刪除 $relative"
}
