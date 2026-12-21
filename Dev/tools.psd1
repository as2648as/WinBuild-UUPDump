# 開發工具與允許的版本範圍（NuGet 範圍語法：[最低,上限) 表示含最低、不含上限）。
# 由 `.\dev.ps1 -Restore` 下載到 .tools\，pwsh 7 與 Windows PowerShell 5.1 共用同一份。
@{
    Pester           = '[6.2,7.0)'
    PSScriptAnalyzer = '[1.25,2.0)'
}
