#Requires -Version 7.4
<#
.SYNOPSIS
    開發入口。不帶參數列出所有任務；`.\dev.ps1 -<任務>` 執行該任務（可用 Tab 補完）。
#>
# 任務開關只用來選取參數集，由 $PSCmdlet.ParameterSetName 分派，不會直接讀取變數。
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Restore', Justification = '任務開關以參數集分派')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Test', Justification = '任務開關以參數集分派')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Lint', Justification = '任務開關以參數集分派')]
[CmdletBinding(DefaultParameterSetName = 'List')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Restore')][switch]$Restore,
    [Parameter(Mandatory, ParameterSetName = 'Test')][switch]$Test,
    [Parameter(Mandatory, ParameterSetName = 'Lint')][switch]$Lint
)

$ErrorActionPreference = 'Stop'

$DevDir = Join-Path $PSScriptRoot 'Dev'
$ToolsDir = Join-Path $PSScriptRoot '.tools'
$WindowsPowerShellModulePath = "$env:ProgramFiles\WindowsPowerShell\Modules;$env:SystemRoot\system32\WindowsPowerShell\v1.0\Modules"

# 依 Dev\tools.psd1 把開發工具下載到 .tools\；已有符合版本範圍者略過。
# 工具放在專案內而非全域安裝：pwsh 7 與 5.1 的模組路徑不同，
# 且 Windows 內建舊版 Pester 3.4.0，以完整路徑載入 .tools\ 可避開兩者。
function Invoke-Restore([switch]$Quiet) {
    $required = Import-PowerShellDataFile -LiteralPath (Join-Path $DevDir 'tools.psd1')
    New-Item -ItemType Directory -Force -Path $ToolsDir | Out-Null

    foreach ($name in $required.Keys) {
        $range = $required[$name]
        $installed = Get-InstalledPSResource -Name $name -Version $range -Path $ToolsDir -ErrorAction SilentlyContinue |
            Sort-Object Version -Descending | Select-Object -First 1
        if ($installed) {
            if (-not $Quiet) { Write-Host "$name $($installed.Version) 已存在" }
            continue
        }
        # -IncludeXml 寫入套件中繼資料，下次 Get-InstalledPSResource 才認得出已下載的版本。
        $saved = Save-PSResource -Name $name -Version $range -Path $ToolsDir -Repository PSGallery -TrustRepository -IncludeXml -PassThru
        Write-Host "$name $($saved.Version) 已下載"
    }
}

# 專案內的檔案清單：交給 git 判斷，自動排除 .gitignore 與 .git/info/exclude 中的項目 (Work\、Output\、.tools\ 等)。
function Get-ProjectFile([string[]]$Pattern) {
    $previous = [Console]::OutputEncoding
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    try {
        $files = git -C $PSScriptRoot -c core.quotepath=false ls-files --cached --others --exclude-standard -- @Pattern
    }
    finally {
        [Console]::OutputEncoding = $previous
    }
    $files | ForEach-Object { Join-Path $PSScriptRoot $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }
}

# 在獨立行程執行 Dev\Invoke-PesterRun.ps1，避免模組留在目前的工作階段；回傳是否全部通過。
# Start-Process 不會替引數加引號，路徑含空白時需自行包上雙引號。
function Invoke-PesterProcess([string]$Exe, [string[]]$Files, [string]$Tag) {
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $DevDir 'Invoke-PesterRun.ps1')`"", '-Path', "`"$($Files -join '|')`"")
    if ($Tag) { $arguments += '-Tag', $Tag }
    $process = Start-Process -FilePath $Exe -ArgumentList $arguments -NoNewWindow -Wait -PassThru
    return $process.ExitCode -eq 0
}

function Invoke-Test {
    # 登錄檔測試以 reg.exe 實際載入登錄檔，需要系統管理員；缺權限時直接阻擋，不讓部分測試被略過而誤以為通過。
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Host '測試需要系統管理員權限（登錄檔測試會實際載入登錄檔）：請以系統管理員身分開啟終端機再執行' -ForegroundColor Red
        exit 1
    }

    Invoke-Restore -Quiet
    $tests = @(Get-ProjectFile '*.Tests.ps1')
    if ($tests.Count -eq 0) {
        Write-Host '沒有測試檔 (*.Tests.ps1)'
        return
    }

    Write-Host "== PowerShell $($PSVersionTable.PSVersion)：全部測試 ==" -ForegroundColor Cyan
    $passed = Invoke-PesterProcess -Exe (Get-Process -Id $PID).Path -Files $tests

    # 目標機只有 Windows PowerShell 5.1；移除 pwsh 7 傳下來的模組路徑，避免載入 7 專用模組。
    Write-Host '== Windows PowerShell 5.1：Target 測試 ==' -ForegroundColor Cyan
    $previous = $env:PSModulePath
    $env:PSModulePath = $WindowsPowerShellModulePath
    try {
        $passed = (Invoke-PesterProcess -Exe 'powershell.exe' -Files $tests -Tag 'Target') -and $passed
    }
    finally {
        $env:PSModulePath = $previous
    }

    if (-not $passed) { exit 1 }
}

# 宣告 `#Requires -Version 7` 以上的檔案只在建置端執行，不需 5.1 相容；其餘一律視為可能在目標機執行。
function Test-BuildHostOnly([string]$Path) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
    $version = $ast.ScriptRequirements.RequiredPSVersion
    return $null -ne $version -and $version.Major -ge 7
}

function Invoke-Lint {
    Invoke-Restore -Quiet
    Import-Module (Join-Path $ToolsDir 'PSScriptAnalyzer') -Force
    $settingsPath = Join-Path $DevDir 'PSScriptAnalyzerSettings.psd1'
    $targetSettings = Import-PowerShellDataFile -LiteralPath $settingsPath
    $buildSettings = Import-PowerShellDataFile -LiteralPath $settingsPath
    foreach ($rule in @($buildSettings.Rules.Keys | Where-Object { $_ -like 'PSUseCompatible*' })) {
        $buildSettings.Rules[$rule].Enable = $false
    }

    $files = @(Get-ProjectFile '*.ps1', '*.psm1', '*.psd1')
    $issues = foreach ($file in $files) {
        $settings = if (Test-BuildHostOnly $file) { $buildSettings } else { $targetSettings }
        $excludeRules = @($settings.ExcludeRules)
        if ($file -like '*.Tests.ps1') {
            # Pester 的 BeforeEach 指派、It 使用，分析器看不出跨區塊使用而誤報「指派後未使用」。
            # 插件腳本呼叫的 Mock 在插件的範圍執行，只能用全域變數與測試交換狀態。
            $excludeRules += 'PSUseDeclaredVarsMoreThanAssignments', 'PSAvoidGlobalVars'
        }
        $fileSettings = $settings.Clone()
        $fileSettings.ExcludeRules = $excludeRules
        Invoke-ScriptAnalyzer -Path $file -Settings $fileSettings
    }

    if ($issues) {
        $issues | Format-Table -Wrap -Property Severity, RuleName,
            @{ Name = 'Location'; Expression = { [System.IO.Path]::GetRelativePath($PSScriptRoot, $_.ScriptPath) + ($_.Line ? ":$($_.Line)" : '') } },
            Message | Out-Host
        Write-Host "lint 失敗：$(@($issues).Count) 個問題" -ForegroundColor Red
        exit 1
    }
    Write-Host "lint 通過：$($files.Count) 個檔案" -ForegroundColor Green
}

$tasks = [ordered]@{
    Restore = '下載開發工具到 .tools\（版本見 Dev\tools.psd1，已存在則略過）'
    Test    = '執行所有 *.Tests.ps1（pwsh 7 全部；Windows PowerShell 5.1 只跑 Target 標記）'
    Lint    = 'PSScriptAnalyzer 靜態分析（規則見 Dev\PSScriptAnalyzerSettings.psd1）'
}

switch ($PSCmdlet.ParameterSetName) {
    'List' {
        Write-Host '用法：.\dev.ps1 -<任務>'
        Write-Host ''
        foreach ($name in $tasks.Keys) {
            Write-Host ('  -{0,-9} {1}' -f $name, $tasks[$name])
        }
    }
    'Restore' { Invoke-Restore }
    'Test' { Invoke-Test }
    'Lint' { Invoke-Lint }
}
