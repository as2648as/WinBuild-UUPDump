# 每位使用者首次登入時加入 en-US 語言與美式鍵盤，讓非英文系統可切換到美式鍵盤。
# 透過 Windows 的語言清單 API 設定，語言與輸入法清單才會一致 (只寫登錄檔會出現沒有輸入法的 en-US)。
param($Context)

$ErrorActionPreference = 'Stop'
$source = $Context.Plugin
$usKeyboard = '0409:00000409'

$list = Get-WinUserLanguageList
$english = $list | Where-Object { $_.LanguageTag -eq 'en-US' } | Select-Object -First 1
if ($english -and @($english.InputMethodTips) -contains $usKeyboard) {
    Write-WinBuildLog -Source $source -Message 'en-US 美式鍵盤已存在，略過'
    return
}

if (-not $english) {
    $english = (New-WinUserLanguageList -Language 'en-US')[0]
    $list.Add($english)
}
if (@($english.InputMethodTips) -notcontains $usKeyboard) {
    $english.InputMethodTips.Add($usKeyboard)
}
Set-WinUserLanguageList -LanguageList $list -Force
Write-WinBuildLog -Source $source -Message '已加入 en-US 美式鍵盤'
