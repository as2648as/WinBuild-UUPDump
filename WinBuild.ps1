#Requires -Version 7.4
<#
.SYNOPSIS
    WinBuild 入口。不帶參數列出所有任務；`.\WinBuild.ps1 -<任務>` 執行該任務。
.PARAMETER Show
    顯示流程與檢查結果，不建置。
.PARAMETER Build
    建置：執行 Offline 與 Iso 時機，封裝成可開機 ISO 放到 <OutputPath>\。來源為 -IsoPath 指定的 ISO；
    沒指定時依 -UupId 或互動選擇組建，從快取取得乾淨 ISO (沒有則下載並轉換)。需要系統管理員與 Windows ADK 部署工具。
.PARAMETER Download
    只取得乾淨 ISO (快取沒有則下載並轉換)，不做客製化。需要系統管理員。
.PARAMETER IsoPath
    -Build 的來源 ISO；不能與 -UupId 同時使用。
.PARAMETER UupId
    UUP dump 網址或組建 ID；不指定時互動選擇。
.PARAMETER SettingsPath
    建置設定檔，預設為根目錄的 settings.psd1。
.PARAMETER PipelinePath
    流程檔路徑，預設為根目錄的 pipeline.psd1。
.PARAMETER PluginPath
    插件資料夾，預設為根目錄的 Plugins\。
.PARAMETER WorkPath
    工作資料夾 (含乾淨 ISO 快取 Cache\)，預設為根目錄的 Work\。
.PARAMETER OutputPath
    產出 ISO 的資料夾，預設為根目錄的 Output\。
#>
# 任務開關只用來選取參數集，由 $PSCmdlet.ParameterSetName 分派，不會直接讀取變數。
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Show', Justification = '任務開關以參數集分派')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Build', Justification = '任務開關以參數集分派')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Download', Justification = '任務開關以參數集分派')]
[CmdletBinding(DefaultParameterSetName = 'List')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Show')][switch]$Show,
    [Parameter(Mandatory, ParameterSetName = 'Build')][switch]$Build,
    [Parameter(Mandatory, ParameterSetName = 'Download')][switch]$Download,
    [Parameter(ParameterSetName = 'Build')][string]$IsoPath,
    [Parameter(ParameterSetName = 'Build')][Parameter(ParameterSetName = 'Download')][string]$UupId,
    [string]$SettingsPath = (Join-Path $PSScriptRoot 'settings.psd1'),
    [string]$PipelinePath = (Join-Path $PSScriptRoot 'pipeline.psd1'),
    [string]$PluginPath = (Join-Path $PSScriptRoot 'Plugins'),
    [string]$WorkPath = (Join-Path $PSScriptRoot 'Work'),
    [string]$OutputPath = (Join-Path $PSScriptRoot 'Output')
)

$ErrorActionPreference = 'Stop'

foreach ($file in 'Plugin', 'Pipeline', 'Runner', 'Registry', 'Deploy', 'Image', 'Iso', 'Settings', 'Uup', 'Cache') {
    . (Join-Path $PSScriptRoot "Core\$file.ps1")
}

# 讀取插件與流程檔並檢查；有問題時印出並以結束碼 1 離開。警告不算失敗。
function Read-Pipeline([string]$PipelinePath, [string]$PluginPath) {
    try {
        $plugins = @(Find-WinBuildPlugin -Path $PluginPath)
        Get-WinBuildPipeline -Path $PipelinePath -Plugin $plugins
    }
    catch {
        $Host.UI.WriteErrorLine($_.Exception.Message)
        exit 1
    }
}

function Show-Pipeline([System.Collections.IDictionary]$Pipeline) {
    $lines = @(Format-WinBuildPipeline -Pipeline $Pipeline)
    if ($lines.Count -eq 0) { '流程中沒有任何步驟' } else { $lines }
}

# 依 -UupId 或互動選擇組建，取得乾淨 ISO；取消時回傳 $null，失敗時印出原因並以結束碼 1 離開。
function Get-CleanIso([string]$UupId, [string]$SettingsPath, [string]$WorkPath) {
    try {
        $settings = Read-WinBuildSettingFile -Path $SettingsPath
        Resolve-WinBuildCleanIso -Settings $settings -UupId $UupId -CacheRoot (Join-Path $WorkPath 'Cache')
    }
    catch {
        $Host.UI.WriteErrorLine($_.Exception.Message)
        exit 1
    }
}

function Invoke-Build([string]$IsoPath, [string]$UupId, [System.Collections.IDictionary]$Pipeline, [string]$SettingsPath, [string]$WorkPath, [string]$OutputPath) {
    Show-Pipeline $Pipeline | Out-Host
    $source = if ($IsoPath) { $IsoPath } else { Get-CleanIso $UupId $SettingsPath $WorkPath }
    if (-not $source) {
        Write-Host '已取消'
        return
    }
    try {
        $iso = Invoke-WinBuild -IsoPath $source -Pipeline $Pipeline -Context @{} -WorkPath $WorkPath -OutputPath $OutputPath
    }
    catch {
        $Host.UI.WriteErrorLine($_.Exception.Message)
        exit 1
    }
    Write-Host "完成：$iso" -ForegroundColor Green
}

function Invoke-Download([string]$UupId, [string]$SettingsPath, [string]$WorkPath) {
    $iso = Get-CleanIso $UupId $SettingsPath $WorkPath
    if ($iso) { Write-Host "乾淨 ISO：$iso" -ForegroundColor Green } else { Write-Host '已取消' }
}

$tasks = [ordered]@{
    Show     = '顯示流程與檢查結果，不建置（-PipelinePath、-PluginPath 可指定其他流程檔與插件資料夾）'
    Build    = '建置客製化 ISO 到 Output\：-IsoPath <ISO> 指定來源；或 -UupId <網址或 ID>、不帶參數互動選擇組建（需要系統管理員與 Windows ADK 部署工具）'
    Download = '只取得乾淨 ISO 到 Work\Cache\（快取沒有則下載並轉換）：可加 -UupId <網址或 ID>（需要系統管理員）'
}

switch ($PSCmdlet.ParameterSetName) {
    'List' {
        Write-Host '用法：.\WinBuild.ps1 -<任務>'
        Write-Host ''
        foreach ($name in $tasks.Keys) {
            Write-Host ('  -{0,-9} {1}' -f $name, $tasks[$name])
        }
    }
    'Show' { Show-Pipeline (Read-Pipeline $PipelinePath $PluginPath) }
    'Build' {
        if ($IsoPath -and $UupId) {
            $Host.UI.WriteErrorLine('-IsoPath 與 -UupId 只能擇一')
            exit 1
        }
        # 先檢查流程，避免下載轉換後才發現流程檔有錯。
        Invoke-Build $IsoPath $UupId (Read-Pipeline $PipelinePath $PluginPath) $SettingsPath $WorkPath $OutputPath
    }
    'Download' { Invoke-Download $UupId $SettingsPath $WorkPath }
}
