# 套用目前使用者的外觀、工作列與輸入偏好設定。
param($Context)

$registryRoot = 'HKCU:'
if ($Context.RegistryRoot) { $registryRoot = $Context.RegistryRoot }
$source = 'Personalization'
$isLiveRun = $registryRoot -eq 'HKCU:'

$groups = @(
    @{
        Name  = '深色模式'
        Path  = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize'
        Type  = 'DWord'
        Items = [ordered]@{
            'AppsUseLightTheme'    = 0
            'SystemUsesLightTheme' = 0
        }
    }
    @{
        Name  = '純色黑桌面 (桌布)'
        Path  = 'Control Panel\Desktop'
        Type  = 'String'
        Items = [ordered]@{
            'Wallpaper'      = ''
            'WallpaperStyle' = '0'
            'TileWallpaper'  = '0'
        }
    }
    @{
        Name  = '純色黑桌面 (背景色)'
        Path  = 'Control Panel\Colors'
        Type  = 'String'
        Items = [ordered]@{ 'Background' = '0 0 0' }
    }
    @{
        Name  = '工作列隱藏搜尋框'
        Path  = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Search'
        Type  = 'DWord'
        Items = [ordered]@{
            'SearchboxTaskbarMode'      = 0
            'SearchboxTaskbarModeCache' = 1
        }
    }
    @{
        Name  = '工作列與檔案總管行為'
        Path  = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
        Type  = 'DWord'
        Items = [ordered]@{
            'ShowTaskViewButton'     = 0   # 隱藏工作檢視按鈕
            'TaskbarAl'              = 0   # 圖示靠左
            'MMTaskbarMode'          = 2   # 多螢幕依視窗位置顯示工作列應用程式
            'HideFileExt'            = 0   # 顯示已知副檔名
            'Hidden'                 = 1   # 顯示隱藏檔案
            'LaunchTo'               = 1   # 檔案總管開啟為「此電腦」
            'SnapAssist'             = 0
            'EnableSnapAssistFlyout' = 0
            'EnableSnapBar'          = 0
            'EnableTaskGroups'       = 0
        }
    }
    @{
        Name  = '檔案總管不顯示常用或最近項目'
        Path  = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer'
        Type  = 'DWord'
        Items = [ordered]@{
            'ShowFrequent' = 0
            'ShowRecent'   = 0
        }
    }
    @{
        Name  = '滑鼠取消增強指標精確度'
        Path  = 'Control Panel\Mouse'
        Type  = 'String'
        Items = [ordered]@{
            'MouseSpeed'      = '0'
            'MouseThreshold1' = '0'
            'MouseThreshold2' = '0'
        }
    }
    @{
        Name  = '關閉相黏鍵'
        Path  = 'Control Panel\Accessibility\StickyKeys'
        Type  = 'String'
        Items = [ordered]@{ 'Flags' = '506' }
    }
    @{
        Name  = '關閉切換鍵'
        Path  = 'Control Panel\Accessibility\ToggleKeys'
        Type  = 'String'
        Items = [ordered]@{ 'Flags' = '58' }
    }
    @{
        Name  = '關閉篩選鍵'
        Path  = 'Control Panel\Accessibility\Keyboard Response'
        Type  = 'String'
        Items = [ordered]@{ 'Flags' = '122' }
    }
    @{
        Name  = '登入時啟用 NumLock'
        Path  = 'Control Panel\Keyboard'
        Type  = 'String'
        Items = [ordered]@{ 'InitialKeyboardIndicators' = '2' }
    }
    @{
        Name  = '注音輸入法預設英數模式'
        Path  = 'Software\Microsoft\IME\15.0\IMETC'
        Type  = 'String'
        Items = [ordered]@{ 'Default Input Mode' = '0x00000001' }
    }
    @{
        Name  = '關閉不安全檔案安全性警告'
        Path  = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Zones\3'
        Type  = 'DWord'
        Items = [ordered]@{ '1806' = 0 }
    }
)

$applied = 0
$failed = 0
foreach ($group in $groups) {
    $fullPath = Join-Path $registryRoot $group.Path
    try {
        if (-not (Test-Path -LiteralPath $fullPath)) {
            New-Item -Path $fullPath -Force | Out-Null
        }
        foreach ($item in $group.Items.GetEnumerator()) {
            New-ItemProperty -LiteralPath $fullPath -Name $item.Key -Value $item.Value -PropertyType $group.Type -Force | Out-Null
        }
        $applied++
    }
    catch {
        $failed++
        Write-WinBuildLog -Source $source -Message "[$($group.Name)] 失敗：$($_.Exception.Message)" -Level ERROR
    }
}

try {
    $classicMenuKey = Join-Path $registryRoot 'SOFTWARE\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'
    if (-not (Test-Path -LiteralPath $classicMenuKey)) {
        New-Item -Path $classicMenuKey -Force | Out-Null
    }
    Set-Item -LiteralPath $classicMenuKey -Value '' -Force
    $applied++
}
catch {
    $failed++
    Write-WinBuildLog -Source $source -Message "[舊版右鍵選單] 失敗：$($_.Exception.Message)" -Level ERROR
}

Write-WinBuildLog -Source $source -Message "已套用 $applied 組設定，失敗 $failed 組 (RegistryRoot=$registryRoot)"
if ($failed -gt 0) { throw "個人化設定有 $failed 組失敗" }

if ($isLiveRun -and (Get-Process -Name explorer -ErrorAction SilentlyContinue)) {
    try {
        if (-not ('WinBuildShell.Native' -as [type])) {
            Add-Type -Namespace WinBuildShell -Name Native -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool SystemParametersInfoW(uint uiAction, uint uiParam, string pvParam, uint fWinIni);

[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern IntPtr SendMessageTimeoutW(IntPtr hWnd, uint Msg, IntPtr wParam, string lParam,
    uint fuFlags, uint uTimeout, out IntPtr lpdwResult);
'@
        }

        [void][WinBuildShell.Native]::SystemParametersInfoW(0x0014, 0, '', 0x03)
        $result = [IntPtr]::Zero
        [void][WinBuildShell.Native]::SendMessageTimeoutW([IntPtr]0xFFFF, 0x001A, [IntPtr]::Zero,
            'ImmersiveColorSet', 0x0002, 1000, [ref]$result)

        Write-WinBuildLog -Source $source -Message '偵測到 Explorer 已執行，已廣播設定變更'
    }
    catch {
        Write-WinBuildLog -Source $source -Message "廣播設定變更失敗：$($_.Exception.Message)" -Level WARN
    }
}
