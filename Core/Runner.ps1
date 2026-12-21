<#
.SYNOPSIS
    依流程執行某個時機的插件。
.DESCRIPTION
    步驟依流程檔順序執行；任一插件失敗 (包含非終止錯誤) 立即停止，後續步驟不執行。
    reboot 步驟只屬於目標機的首次登入流程，由首次登入執行器逐步呼叫 Invoke-WinBuildStep 處理。
#>
function Invoke-WinBuildHook {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Pipeline,
        [Parameter(Mandatory)][string]$Hook,
        [Parameter(Mandatory)][hashtable]$Context,
        [scriptblock]$DataHandler
    )

    foreach ($step in @($Pipeline[$Hook])) {
        if ($step.Kind -eq 'Reboot') {
            throw "$Hook 流程中的 reboot 步驟必須由目標機的首次登入執行器處理"
        }
        Invoke-WinBuildStep -Step $step -Hook $Hook -Context $Context -DataHandler $DataHandler
    }
}

<#
.SYNOPSIS
    執行單一插件步驟。
.DESCRIPTION
    腳本入口以 `param($Context)` 接收執行資訊：呼叫端傳入的 $Context 複本，加上
    Plugin (插件名稱)、PluginDir、Config (插件的 config.psd1) 與 Hook。腳本的輸出原樣傳回呼叫端。
    資料入口 (<時機>.psd1) 讀入後交給 -DataHandler，以 `param($Data, $Context)` 接收；
    該時機不接受資料入口時不傳 -DataHandler，遇到資料入口即報錯。
    任何錯誤 (包含非終止錯誤) 都中止，並指出插件與時機。
#>
function Invoke-WinBuildStep {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Step,
        [Parameter(Mandatory)][string]$Hook,
        [Parameter(Mandatory)][hashtable]$Context,
        [scriptblock]$DataHandler
    )

    # 插件腳本繼承此設定：任何錯誤都中止，避免只套用一半。
    $ErrorActionPreference = 'Stop'

    $stepContext = $Context.Clone()
    $stepContext.Plugin = $Step.Name
    $stepContext.PluginDir = $Step.Plugin.Path
    $stepContext.Config = $Step.Plugin.Config
    $stepContext.Hook = $Hook
    $entryName = Split-Path -Path $Step.Entry.Path -Leaf

    if ($Step.Entry.Kind -eq 'Data') {
        if (-not $DataHandler) {
            throw "插件 '$($Step.Name)' 的 $entryName 是資料入口，但 $Hook 時機不接受資料入口"
        }
        try {
            $data = Import-PowerShellDataFile -LiteralPath $Step.Entry.Path -ErrorAction Stop
        }
        catch {
            throw "插件 '$($Step.Name)' 的 $entryName 無法讀取：$($_.Exception.Message)"
        }
    }

    Write-Verbose "$Hook：執行插件 '$($Step.Name)' ($entryName)"
    try {
        if ($Step.Entry.Kind -eq 'Data') {
            & $DataHandler $data $stepContext
        }
        else {
            & $Step.Entry.Path -Context $stepContext
        }
    }
    catch {
        throw "插件 '$($Step.Name)' 的 $Hook 入口 ($entryName) 執行失敗：$($_.Exception.Message)"
    }
}
