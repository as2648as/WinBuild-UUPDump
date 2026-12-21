BeforeAll {
    . (Join-Path $PSScriptRoot 'Plugin.ps1')
    . (Join-Path $PSScriptRoot 'Pipeline.ps1')
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')

    # 在 TestDrive 建立插件資料夾；$Files 為「檔名 = 內容」。
    function Add-TestPlugin([string]$Name, [hashtable]$Files) {
        $dir = Join-Path $TestDrive "Plugins\$Name"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        foreach ($file in $Files.Keys) {
            Set-Content -LiteralPath (Join-Path $dir $file) -Value $Files[$file] -Encoding UTF8
        }
    }

    # 會把自己的名稱寫進執行紀錄的入口腳本。
    function Get-LoggingScript([string]$Name) {
        "param(`$Context) Add-Content -LiteralPath `$Context.LogPath -Value '$Name'"
    }

    function Get-TestPipeline([string]$Content) {
        Set-Content -LiteralPath $pipelinePath -Value $Content -Encoding UTF8
        Get-WinBuildPipeline -Path $pipelinePath -Plugin @(Find-WinBuildPlugin -Path $pluginsDir) -WarningAction SilentlyContinue
    }

    function Get-RunLog {
        if (Test-Path -LiteralPath $logPath) { @(Get-Content -LiteralPath $logPath) } else { @() }
    }
}

Describe 'Invoke-WinBuildHook' -Tag Target {
    BeforeEach {
        $pluginsDir = Join-Path $TestDrive 'Plugins'
        $pipelinePath = Join-Path $TestDrive 'pipeline.psd1'
        $logPath = Join-Path $TestDrive 'run.log'
        Remove-Item -LiteralPath $pluginsDir, $pipelinePath, $logPath -Recurse -Force -ErrorAction SilentlyContinue

        $context = @{ LogPath = $logPath; Lang = 'zh-tw'; Build = '28000.3086'; Arch = 'amd64'; MountDir = 'X:\mount' }
    }

    Context '執行順序' {
        It '依流程檔順序只執行該時機的插件' {
            Add-TestPlugin 'A' @{ 'Offline.ps1' = (Get-LoggingScript 'A') }
            Add-TestPlugin 'B' @{ 'Offline.ps1' = (Get-LoggingScript 'B'); 'Iso.ps1' = (Get-LoggingScript 'B-Iso') }
            $pipeline = Get-TestPipeline "@{ Iso = @('B'); Offline = @('B', 'A') }"

            Invoke-WinBuildHook -Pipeline $pipeline -Hook 'Offline' -Context $context

            Get-RunLog | Should-BeCollection @('B', 'A')
        }

        It '重複列出的插件執行兩次' {
            Add-TestPlugin 'A' @{ 'Offline.ps1' = (Get-LoggingScript 'A') }
            Add-TestPlugin 'B' @{ 'Offline.ps1' = (Get-LoggingScript 'B') }
            $pipeline = Get-TestPipeline "@{ Offline = @('A', 'B', 'A') }"

            Invoke-WinBuildHook -Pipeline $pipeline -Hook 'Offline' -Context $context

            Get-RunLog | Should-BeCollection @('A', 'B', 'A')
        }

        It '時機沒有步驟時什麼都不做' {
            Add-TestPlugin 'A' @{ 'Offline.ps1' = (Get-LoggingScript 'A') }
            $pipeline = Get-TestPipeline "@{ Offline = @('A') }"

            Invoke-WinBuildHook -Pipeline $pipeline -Hook 'Iso' -Context $context

            Get-RunLog | Should-BeCollection @()
        }
    }

    Context '執行資訊' {
        It '入口腳本收到呼叫端資訊加上插件名稱、插件資料夾、插件設定與時機' {
            Add-TestPlugin 'Kms' @{ 'Offline.ps1' = 'param($Context) $Context'; 'config.psd1' = "@{ server = 'kms.example.invalid' }" }
            $pipeline = Get-TestPipeline "@{ Offline = @('Kms') }"

            $received = Invoke-WinBuildHook -Pipeline $pipeline -Hook 'Offline' -Context $context

            $received.Plugin | Should-Be 'Kms'
            $received.PluginDir | Should-Be (Join-Path $pluginsDir 'Kms')
            $received.Config.server | Should-Be 'kms.example.invalid'
            $received.Hook | Should-Be 'Offline'
            $received.Lang | Should-Be 'zh-tw'
            $received.MountDir | Should-Be 'X:\mount'
        }

        It '不修改呼叫端傳入的資訊' {
            Add-TestPlugin 'Kms' @{ 'Offline.ps1' = 'param($Context) $Context.Lang = ''en-us''' }
            $pipeline = Get-TestPipeline "@{ Offline = @('Kms') }"

            Invoke-WinBuildHook -Pipeline $pipeline -Hook 'Offline' -Context $context

            $context.Lang | Should-Be 'zh-tw'
            $context.ContainsKey('PluginDir') | Should-BeFalse
        }
    }

    Context '失敗處理' {
        It '插件擲出例外時停止，後續插件不執行，並指出插件與時機' {
            Add-TestPlugin 'A' @{ 'Offline.ps1' = (Get-LoggingScript 'A') }
            Add-TestPlugin 'B' @{ 'Offline.ps1' = "param(`$Context) throw 'boom'" }
            Add-TestPlugin 'C' @{ 'Offline.ps1' = (Get-LoggingScript 'C') }
            $pipeline = Get-TestPipeline "@{ Offline = @('A', 'B', 'C') }"

            { Invoke-WinBuildHook -Pipeline $pipeline -Hook 'Offline' -Context $context } |
                Should-Throw -ExceptionMessage "*'B'*Offline*boom*"
            Get-RunLog | Should-BeCollection @('A')
        }

        It '插件的非終止錯誤也視為失敗' {
            $ErrorActionPreference = 'Continue'
            Add-TestPlugin 'B' @{ 'Offline.ps1' = "param(`$Context) Write-Error 'oops'" }
            Add-TestPlugin 'C' @{ 'Offline.ps1' = (Get-LoggingScript 'C') }
            $pipeline = Get-TestPipeline "@{ Offline = @('B', 'C') }"

            { Invoke-WinBuildHook -Pipeline $pipeline -Hook 'Offline' -Context $context 2>$null } |
                Should-Throw -ExceptionMessage "*'B'*oops*" -AllowNonTerminatingError
            Get-RunLog | Should-BeCollection @()
        }

        It 'reboot 步驟不由此執行器處理' {
            Add-TestPlugin 'A' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'A') }
            $pipeline = Get-TestPipeline "@{ FirstLogon = @('reboot', 'A') }"

            { Invoke-WinBuildHook -Pipeline $pipeline -Hook 'FirstLogon' -Context $context } | Should-Throw -ExceptionMessage '*reboot*'
            Get-RunLog | Should-BeCollection @()
        }
    }

    Context '資料入口' {
        It '資料入口交給呼叫端提供的資料處理程序' {
            Add-TestPlugin 'Tweaks' @{ 'Offline.psd1' = '@{ value = 42 }' }
            $pipeline = Get-TestPipeline "@{ Offline = @('Tweaks') }"
            $handled = @{}

            Invoke-WinBuildHook -Pipeline $pipeline -Hook 'Offline' -Context $context -DataHandler {
                param($Data, $Context)
                $handled.Value = $Data.value
                $handled.PluginDir = $Context.PluginDir
            }

            $handled.Value | Should-Be 42
            $handled.PluginDir | Should-Be (Join-Path $pluginsDir 'Tweaks')
        }

        It '沒有資料處理程序時報錯並指出插件與檔案' {
            Add-TestPlugin 'Tweaks' @{ 'Offline.psd1' = '@{ value = 42 }' }
            $pipeline = Get-TestPipeline "@{ Offline = @('Tweaks') }"

            { Invoke-WinBuildHook -Pipeline $pipeline -Hook 'Offline' -Context $context } |
                Should-Throw -ExceptionMessage "*'Tweaks'*Offline.psd1*"
        }

        It '資料檔格式錯誤時報錯並指出插件' {
            $ErrorActionPreference = 'Continue'
            Add-TestPlugin 'Tweaks' @{ 'Offline.psd1' = '@{ value = ' }
            $pipeline = Get-TestPipeline "@{ Offline = @('Tweaks') }"

            { Invoke-WinBuildHook -Pipeline $pipeline -Hook 'Offline' -Context $context -DataHandler { } 2>$null } |
                Should-Throw -ExceptionMessage "*'Tweaks'*Offline.psd1*" -AllowNonTerminatingError
        }
    }
}
