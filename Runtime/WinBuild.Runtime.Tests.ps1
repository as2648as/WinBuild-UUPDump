BeforeAll {
    # 依目標機的部署配置 (<根目錄>\Runtime、<根目錄>\Core) 複製執行期，執行期根目錄即 $root。
    $root = Join-Path $TestDrive 'WinBuild'
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'Runtime'), (Join-Path $root 'Core') | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'WinBuild.Runtime.psm1') -Destination (Join-Path $root 'Runtime')
    foreach ($file in 'Plugin', 'Pipeline', 'Runner') {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot "..\Core\$file.ps1") -Destination (Join-Path $root 'Core')
    }
    Get-Module WinBuild.Runtime | Remove-Module -Force
    Import-Module (Join-Path $root 'Runtime\WinBuild.Runtime.psm1') -Force

    # 在 $root 建立目標機的執行期資料：插件與只含目標機時機的流程檔。
    function Add-TestPlugin([string]$Name, [hashtable]$Files) {
        $dir = Join-Path $root "Plugins\$Name"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        foreach ($file in $Files.Keys) {
            Set-Content -LiteralPath (Join-Path $dir $file) -Value $Files[$file] -Encoding UTF8
        }
    }

    function Write-TestPipeline([string]$Content) {
        Set-Content -LiteralPath (Join-Path $root 'pipeline.psd1') -Value $Content -Encoding UTF8
    }

    # 會把自己的名稱寫進執行紀錄的入口腳本。
    function Get-LoggingScript([string]$Name) {
        "param(`$Context) Add-Content -LiteralPath (Join-Path `$Context.RuntimeRoot 'run.log') -Value '$Name'"
    }

    function Get-RunLog {
        $path = Join-Path $root 'run.log'
        if (Test-Path -LiteralPath $path) { @(Get-Content -LiteralPath $path) } else { @() }
    }

    function Get-FirstLogonState {
        Get-Content -LiteralPath (Join-Path $root 'State\firstlogon.json') -Raw | ConvertFrom-Json
    }
}

AfterAll {
    Get-Module WinBuild.Runtime | Remove-Module -Force
}

Describe '目標機執行期' -Tag Target {
    BeforeEach {
        Get-ChildItem -LiteralPath $root -Exclude 'Runtime', 'Core' | Remove-Item -Recurse -Force

        Mock -ModuleName WinBuild.Runtime Show-WinBuildNotice {}
        Mock -ModuleName WinBuild.Runtime Get-WinBuildInteractiveUser { 'PC\Alice' }
        Mock -ModuleName WinBuild.Runtime Get-WinBuildLastBootTime { [DateTimeOffset]::Now.AddHours(-1).ToUnixTimeSeconds() }
        Mock -ModuleName WinBuild.Runtime Invoke-WinBuildReboot {}
        Mock -ModuleName WinBuild.Runtime Register-WinBuildFirstLogonTask {}
        Mock -ModuleName WinBuild.Runtime Unregister-WinBuildFirstLogonTask {}
        Mock -ModuleName WinBuild.Runtime Add-WinBuildResumeShortcut {}
        Mock -ModuleName WinBuild.Runtime Clear-WinBuildPerUserMark {}
        Mock -ModuleName WinBuild.Runtime Clear-WinBuildResumeShortcut {}
    }

    Context '記錄與插件狀態' {
        It '記錄寫入 Logs\winbuild.log，含層級與來源' {
            Write-WinBuildLog -Message '測試訊息' -Level WARN -Source 'Kms'

            Get-Content -LiteralPath (Join-Path $root 'Logs\winbuild.log') | Should-BeLikeString '*`[WARN `] `[Kms`] 測試訊息'
        }

        It '插件狀態可存入並讀回；沒有狀態時回傳 $null' {
            Get-WinBuildPluginState -Name 'Winget' | Should-BeNull

            Save-WinBuildPluginState -Name 'Winget' -State @{ Installed = @('Git.Git'); Count = 1 }

            $state = Get-WinBuildPluginState -Name 'Winget'
            $state.Count | Should-Be 1
            @($state.Installed) | Should-BeCollection @('Git.Git')
        }
    }

    Context 'Setup 執行器' {
        It '執行 Setup 插件；有 FirstLogon 步驟時註冊首次登入排程' {
            Add-TestPlugin 'A' @{ 'Setup.ps1' = (Get-LoggingScript 'A') }
            Add-TestPlugin 'B' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'B') }
            Write-TestPipeline "@{ Setup = @('A'); FirstLogon = @('B') }"

            Invoke-WinBuildSetupRunner

            Get-RunLog | Should-BeCollection @('A')
            Should-Invoke -ModuleName WinBuild.Runtime Register-WinBuildFirstLogonTask -Times 1 -Exactly
        }

        It '沒有 FirstLogon 步驟時不註冊排程' {
            Add-TestPlugin 'A' @{ 'Setup.ps1' = (Get-LoggingScript 'A') }
            Write-TestPipeline "@{ Setup = @('A') }"

            Invoke-WinBuildSetupRunner

            Should-NotInvoke -ModuleName WinBuild.Runtime Register-WinBuildFirstLogonTask
        }

        It 'Setup 失敗時記錄錯誤、不擲出，首次登入時暫停並說明' {
            Add-TestPlugin 'A' @{ 'Setup.ps1' = 'param($Context) throw "安裝期間壞掉"' }
            Add-TestPlugin 'B' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'B') }
            Write-TestPipeline "@{ Setup = @('A'); FirstLogon = @('B') }"

            Invoke-WinBuildSetupRunner
            Should-Invoke -ModuleName WinBuild.Runtime Register-WinBuildFirstLogonTask -Times 1 -Exactly
            Get-Content -LiteralPath (Join-Path $root 'Logs\winbuild.log') -Raw | Should-BeLikeString '*ERROR*安裝期間壞掉*'

            Invoke-WinBuildFirstLogonRunner | Should-Be 'Failed'
            Get-RunLog | Should-BeCollection @()
            (Get-FirstLogonState).LastError | Should-BeLikeString '*Setup*安裝期間壞掉*'

            Resume-WinBuildFirstLogon
            Invoke-WinBuildFirstLogonRunner | Should-Be 'Completed'
            Get-RunLog | Should-BeCollection @('B')
        }
    }

    Context 'FirstLogon 執行器' {
        It 'OOBE 暫時帳戶或沒有使用者登入時不執行' -ForEach @('PC\defaultuser0', $null) {
            $script:user = $_
            Mock -ModuleName WinBuild.Runtime Get-WinBuildInteractiveUser { $script:user }
            Add-TestPlugin 'A' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'A') }
            Write-TestPipeline "@{ FirstLogon = @('A') }"

            Invoke-WinBuildFirstLogonRunner | Should-Be 'Waiting'

            Get-RunLog | Should-BeCollection @()
        }

        It '依序執行全部步驟，完成後移除排程與捷徑並通知' {
            Add-TestPlugin 'A' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'A') }
            Add-TestPlugin 'B' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'B') }
            Write-TestPipeline "@{ FirstLogon = @('A', 'B') }"

            Invoke-WinBuildFirstLogonRunner | Should-Be 'Completed'

            Get-RunLog | Should-BeCollection @('A', 'B')
            (Get-FirstLogonState).Status | Should-Be 'Completed'
            Should-Invoke -ModuleName WinBuild.Runtime Unregister-WinBuildFirstLogonTask -Times 1 -Exactly
            Should-Invoke -ModuleName WinBuild.Runtime Clear-WinBuildResumeShortcut
            Should-Invoke -ModuleName WinBuild.Runtime Show-WinBuildNotice -ParameterFilter { $Text -like '*完成*' }
        }

        It '插件收到目標機執行資訊' {
            Add-TestPlugin 'A' @{ 'FirstLogon.ps1' = "param(`$Context) Set-Content -LiteralPath (Join-Path `$Context.RuntimeRoot 'context.txt') -Value `"`$(`$Context.Plugin)|`$(`$Context.Hook)|`$(`$Context.User)`"" }
            Write-TestPipeline "@{ FirstLogon = @('A') }"

            Invoke-WinBuildFirstLogonRunner | Out-Null

            Get-Content -LiteralPath (Join-Path $root 'context.txt') | Should-Be 'A|FirstLogon|PC\Alice'
        }

        It '插件可呼叫執行期函式：記錄、路徑與插件狀態' {
            Add-TestPlugin 'A' @{ 'FirstLogon.ps1' = @'
param($Context)
Write-WinBuildLog -Message '插件記錄' -Source $Context.Plugin
Save-WinBuildPluginState -Name $Context.Plugin -State @{ Done = 1 }
Set-Content -LiteralPath (Join-Path (Get-WinBuildRuntimePath -Name State) 'probe.txt') -Value (Get-WinBuildPluginState -Name $Context.Plugin).Done
'@
            }
            Write-TestPipeline "@{ FirstLogon = @('A') }"

            Invoke-WinBuildFirstLogonRunner | Should-Be 'Completed'

            Get-Content -LiteralPath (Join-Path $root 'Logs\winbuild.log') -Raw | Should-BeLikeString '*`[A`] 插件記錄*'
            Get-Content -LiteralPath (Join-Path $root 'State\probe.txt') | Should-Be '1'
        }

        It 'reboot：保存進度後重新開機，重新開機後從下一步繼續' {
            Add-TestPlugin 'A' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'A') }
            Add-TestPlugin 'B' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'B') }
            Write-TestPipeline "@{ FirstLogon = @('A', 'reboot', 'B') }"

            Invoke-WinBuildFirstLogonRunner | Should-Be 'Rebooting'
            Get-RunLog | Should-BeCollection @('A')
            Should-Invoke -ModuleName WinBuild.Runtime Invoke-WinBuildReboot -Times 1 -Exactly
            $rebootAt = (Get-FirstLogonState).RebootAt
            $rebootAt | Should-NotBeNull

            $script:bootTime = [long]$rebootAt + 30
            Mock -ModuleName WinBuild.Runtime Get-WinBuildLastBootTime { $script:bootTime }
            Invoke-WinBuildFirstLogonRunner | Should-Be 'Completed'
            Get-RunLog | Should-BeCollection @('A', 'B')
        }

        It '排定的重新開機沒有發生時再次重新開機，不往下執行' {
            Add-TestPlugin 'B' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'B') }
            Write-TestPipeline "@{ FirstLogon = @('reboot', 'B') }"
            Invoke-WinBuildFirstLogonRunner | Should-Be 'Rebooting'

            Invoke-WinBuildFirstLogonRunner | Should-Be 'Rebooting'

            Get-RunLog | Should-BeCollection @()
            Should-Invoke -ModuleName WinBuild.Runtime Invoke-WinBuildReboot -Times 2 -Exactly
        }

        It '步驟失敗：暫停、建立繼續捷徑並通知；繼續後從失敗的步驟重跑' {
            Add-TestPlugin 'A' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'A') }
            $flag = Join-Path $root 'fixed.txt'
            Add-TestPlugin 'B' @{ 'FirstLogon.ps1' = "param(`$Context) if (-not (Test-Path -LiteralPath '$flag')) { throw 'B 壞掉' }; Add-Content -LiteralPath (Join-Path `$Context.RuntimeRoot 'run.log') -Value 'B'" }
            Add-TestPlugin 'C' @{ 'FirstLogon.ps1' = (Get-LoggingScript 'C') }
            Write-TestPipeline "@{ FirstLogon = @('A', 'B', 'C') }"

            Invoke-WinBuildFirstLogonRunner | Should-Be 'Failed'
            $state = Get-FirstLogonState
            $state.Status | Should-Be 'Failed'
            $state.LastError | Should-BeLikeString "*'B'*B 壞掉*"
            Should-Invoke -ModuleName WinBuild.Runtime Add-WinBuildResumeShortcut -Times 1 -Exactly
            Should-Invoke -ModuleName WinBuild.Runtime Show-WinBuildNotice -ParameterFilter { $Text -like '*B 壞掉*' }

            Invoke-WinBuildFirstLogonRunner | Should-Be 'Failed'
            Get-RunLog | Should-BeCollection @('A')

            Set-Content -LiteralPath $flag -Value 'ok'
            Resume-WinBuildFirstLogon
            Invoke-WinBuildFirstLogonRunner | Should-Be 'Completed'
            Get-RunLog | Should-BeCollection @('A', 'B', 'C')
        }
    }

    Context 'PerUser 執行器' {
        It '執行 PerUser 插件' {
            Add-TestPlugin 'A' @{ 'PerUser.ps1' = (Get-LoggingScript 'A') }
            Write-TestPipeline "@{ PerUser = @('A') }"

            Invoke-WinBuildPerUserRunner -UserName 'Alice'

            Get-RunLog | Should-BeCollection @('A')
        }

        It 'OOBE 暫時帳戶不執行' {
            Add-TestPlugin 'A' @{ 'PerUser.ps1' = (Get-LoggingScript 'A') }
            Write-TestPipeline "@{ PerUser = @('A') }"

            Invoke-WinBuildPerUserRunner -UserName 'defaultuser0'

            Get-RunLog | Should-BeCollection @()
        }

        It '插件失敗時記錄並通知、其餘插件照常執行，並清除 Active Setup 標記讓下次登入重試' {
            Add-TestPlugin 'A' @{ 'PerUser.ps1' = 'param($Context) throw "使用者設定壞掉"' }
            Add-TestPlugin 'B' @{ 'PerUser.ps1' = (Get-LoggingScript 'B') }
            Write-TestPipeline "@{ PerUser = @('A', 'B') }"

            Invoke-WinBuildPerUserRunner -UserName 'Alice'

            Get-RunLog | Should-BeCollection @('B')
            Get-Content -LiteralPath (Join-Path $root 'Logs\winbuild.log') -Raw | Should-BeLikeString '*ERROR*使用者設定壞掉*'
            Should-Invoke -ModuleName WinBuild.Runtime Show-WinBuildNotice -ParameterFilter { $Text -like '*使用者設定壞掉*' -and $Detached }
            Should-Invoke -ModuleName WinBuild.Runtime Clear-WinBuildPerUserMark -Times 1 -Exactly
        }

        It '全部成功時保留 Active Setup 標記' {
            Add-TestPlugin 'A' @{ 'PerUser.ps1' = (Get-LoggingScript 'A') }
            Write-TestPipeline "@{ PerUser = @('A') }"

            Invoke-WinBuildPerUserRunner -UserName 'Alice'

            Should-NotInvoke -ModuleName WinBuild.Runtime Clear-WinBuildPerUserMark
        }

        It '插件可呼叫執行期記錄' {
            Add-TestPlugin 'A' @{ 'PerUser.ps1' = 'param($Context) Write-WinBuildLog -Message "使用者插件記錄" -Source $Context.Plugin' }
            Write-TestPipeline "@{ PerUser = @('A') }"

            Invoke-WinBuildPerUserRunner -UserName 'Alice'

            Get-Content -LiteralPath (Join-Path $root 'Logs\winbuild.log') -Raw | Should-BeLikeString '*`[A`] 使用者插件記錄*'
            Should-NotInvoke -ModuleName WinBuild.Runtime Clear-WinBuildPerUserMark
        }
    }
}

Describe '通知等桌面出現後才顯示' -Tag Target {
    BeforeEach {
        Get-ChildItem -LiteralPath $root -Exclude 'Runtime', 'Core' | Remove-Item -Recurse -Force
        Mock -ModuleName WinBuild.Runtime Send-WinBuildMessage {}
        Mock -ModuleName WinBuild.Runtime Start-Sleep {}
        Mock -ModuleName WinBuild.Runtime Start-Process {}
    }

    It '桌面已出現時立即顯示' {
        Mock -ModuleName WinBuild.Runtime Get-Process { [PSCustomObject]@{ Name = 'explorer'; SessionId = 1 } }

        Show-WinBuildNotice -Text '測試通知'

        Should-Invoke -ModuleName WinBuild.Runtime Send-WinBuildMessage -Times 1 -Exactly -ParameterFilter { $Text -eq '測試通知' }
        Should-NotInvoke -ModuleName WinBuild.Runtime Start-Sleep
    }

    It '首次登入動畫或 userinit 還在時，等它們結束才顯示' {
        $script:Polls = 0
        Mock -ModuleName WinBuild.Runtime Get-Process {
            $script:Polls++
            [PSCustomObject]@{ Name = 'explorer'; SessionId = 2 }
            if ($script:Polls -le 2) { [PSCustomObject]@{ Name = 'FirstLogonAnim'; SessionId = 2 } }
            if ($script:Polls -le 3) { [PSCustomObject]@{ Name = 'userinit'; SessionId = 2 } }
        }
        Mock -ModuleName WinBuild.Runtime Send-WinBuildMessage { $script:SentAtPoll = $script:Polls }

        Show-WinBuildNotice -Text '測試通知'

        $script:SentAtPoll | Should-Be 4
    }

    It '新帳戶的隱私設定頁 (WWAHost) 還開著時繼續等待' {
        $script:Polls = 0
        Mock -ModuleName WinBuild.Runtime Get-Process {
            $script:Polls++
            $all = @([PSCustomObject]@{ Name = 'explorer'; SessionId = 3 })
            if ($script:Polls -le 2) { $all += [PSCustomObject]@{ Name = 'WWAHost'; SessionId = 3 } }
            $all | Where-Object { $Name -contains $_.Name }
        }

        Wait-WinBuildDesktop | Should-BeTrue

        $script:Polls | Should-Be 3
    }

    It '還沒有 explorer 時繼續等待；工作階段 0 的程序不算' {
        $script:Polls = 0
        Mock -ModuleName WinBuild.Runtime Get-Process {
            $script:Polls++
            [PSCustomObject]@{ Name = 'userinit'; SessionId = 0 }
            if ($script:Polls -ge 2) { [PSCustomObject]@{ Name = 'explorer'; SessionId = 1 } }
        }

        Wait-WinBuildDesktop | Should-BeTrue

        $script:Polls | Should-Be 2
    }

    It '等待逾時時記錄警告並回傳 $false' {
        Mock -ModuleName WinBuild.Runtime Get-Process { [PSCustomObject]@{ Name = 'FirstLogonAnim'; SessionId = 1 } }

        Wait-WinBuildDesktop -TimeoutSeconds 0 | Should-BeFalse

        Get-Content -LiteralPath (Join-Path $root 'Logs\winbuild.log') -Raw | Should-BeLikeString '*WARN*等待桌面出現逾時*'
    }

    It '-Detached 改由背景程序等待並顯示，不阻擋呼叫端' {
        Mock -ModuleName WinBuild.Runtime Get-Process { [PSCustomObject]@{ Name = 'FirstLogonAnim'; SessionId = 1 } }

        Show-WinBuildNotice -Text "設定'壞掉" -Session 'Alice' -Detached

        Should-NotInvoke -ModuleName WinBuild.Runtime Send-WinBuildMessage
        Should-NotInvoke -ModuleName WinBuild.Runtime Get-Process
        Should-Invoke -ModuleName WinBuild.Runtime Start-Process -Times 1 -Exactly -ParameterFilter {
            $encoded = [regex]::Match("$ArgumentList", '-EncodedCommand (\S+)').Groups[1].Value
            $command = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($encoded))
            $command -like "*Import-Module '$root\Runtime\WinBuild.Runtime.psm1'*" -and
            $command -like "*Show-WinBuildNotice -Text '設定''壞掉' -Seconds 60 -Session 'Alice'" -and
            $command -notlike '*-Detached*'
        }
    }
}
