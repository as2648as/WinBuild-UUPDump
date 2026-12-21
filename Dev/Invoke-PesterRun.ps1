<#
.SYNOPSIS
    由 `.\dev.ps1 -Test` 在獨立行程中呼叫，以 .tools\ 內的 Pester 執行測試。
.DESCRIPTION
    同一支腳本供 pwsh 7 與 Windows PowerShell 5.1 使用，因此必須相容 5.1。
    以 -File 執行而非 -EncodedCommand：5.1 在輸出被重新導向時，會無視 -OutputFormat Text
    把資訊串流寫成 CLIXML。
.PARAMETER Path
    測試檔完整路徑，以 | 分隔 (Windows 檔名不允許 |)。
.PARAMETER Tag
    只執行帶有此標記的測試；省略則全部執行。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Path,
    [string]$Tag
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot '..\.tools\Pester') -Force

$config = New-PesterConfiguration
$config.Run.Path = $Path -split '\|'
$config.Run.Exit = $true
# Filtered 認不得中文系統的「位於」堆疊行，會印出整串 Pester 內部呼叫；FirstLine 只留測試檔的失敗位置。
$config.Output.StackTraceVerbosity = 'FirstLine'
if ($Tag) { $config.Filter.Tag = $Tag }
Invoke-Pester -Configuration $config
