BeforeAll {
    . (Join-Path $PSScriptRoot 'Plugin.ps1')
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')

    # 在 TestDrive 建立插件資料夾；$Files 為「檔名 = 內容」。
    function Add-TestPlugin([string]$Name, [hashtable]$Files) {
        $dir = Join-Path $TestDrive "Plugins\$Name"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        foreach ($file in $Files.Keys) {
            Set-Content -LiteralPath (Join-Path $dir $file) -Value $Files[$file] -Encoding UTF8
        }
    }

    # 寫入流程檔並讀取。宣告 CmdletBinding，呼叫端才能用 -WarningVariable 取得警告；
    # 警告不顯示在測試輸出 (多數案例的警告只是附帶結果)。
    function Read-TestPipeline {
        [CmdletBinding()]
        param([string]$Content)

        $WarningPreference = 'SilentlyContinue'
        Set-Content -LiteralPath $pipelinePath -Value $Content -Encoding UTF8
        Get-WinBuildPipeline -Path $pipelinePath -Plugin @(Find-WinBuildPlugin -Path $pluginsDir)
    }
}

Describe 'Get-WinBuildPipeline' -Tag Target {
    BeforeEach {
        $pluginsDir = Join-Path $TestDrive 'Plugins'
        $pipelinePath = Join-Path $TestDrive 'pipeline.psd1'
        Remove-Item -LiteralPath $pluginsDir, $pipelinePath -Recurse -Force -ErrorAction SilentlyContinue

        Add-TestPlugin 'Tweaks' @{ 'Offline.psd1' = '@{}' }
        Add-TestPlugin 'DriveLetters' @{ 'FirstLogon.ps1' = '' }
        Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = '' }
        Add-TestPlugin 'Winget' @{ 'FirstLogon.ps1' = '' }
    }

    Context '正常流程' {
        It '依時機整理步驟，順序與流程檔相同' {
            $pipeline = Read-TestPipeline "@{
                Offline    = @('Tweaks')
                FirstLogon = @('Kms', 'DriveLetters', 'reboot', 'Winget')
            }"

            @($pipeline['FirstLogon'].Name) | Should-BeCollection @('Kms', 'DriveLetters', 'reboot', 'Winget')
            @($pipeline['FirstLogon'].Kind) | Should-BeCollection @('Plugin', 'Plugin', 'Reboot', 'Plugin')
            @($pipeline['Offline'].Name) | Should-BeCollection @('Tweaks')
        }

        It '插件步驟帶有該時機的入口檔' {
            $pipeline = Read-TestPipeline "@{ Offline = @('Tweaks') }"

            $pipeline['Offline'][0].Entry.Kind | Should-Be 'Data'
            $pipeline['Offline'][0].Entry.Path | Should-Be (Join-Path $pluginsDir 'Tweaks\Offline.psd1')
        }

        It '只寫一個字串也視為一個步驟' {
            $pipeline = Read-TestPipeline "@{ Offline = 'Tweaks'; FirstLogon = @('Kms', 'DriveLetters', 'Winget') }"

            @($pipeline['Offline'].Name) | Should-BeCollection @('Tweaks')
        }

        It '流程檔沒寫的時機為空' {
            $pipeline = Read-TestPipeline "@{ Offline = 'Tweaks'; FirstLogon = @('Kms', 'DriveLetters', 'Winget') }"

            @($pipeline['Iso']).Count | Should-Be 0
            @($pipeline['PerUser']).Count | Should-Be 0
        }

        It '同一插件重複列出時照列執行' {
            $pipeline = Read-TestPipeline "@{ Offline = 'Tweaks'; FirstLogon = @('Kms', 'reboot', 'Kms', 'DriveLetters', 'Winget') }"

            @($pipeline['FirstLogon'].Name) | Should-BeCollection @('Kms', 'reboot', 'Kms', 'DriveLetters', 'Winget')
        }

        It '插件名稱與時機名稱不分大小寫，並換成標準名稱' {
            $pipeline = Read-TestPipeline "@{ offline = 'tweaks'; FirstLogon = @('KMS', 'DriveLetters', 'Winget', 'Reboot') }"

            @($pipeline['Offline'].Name) | Should-BeCollection @('Tweaks')
            @($pipeline['FirstLogon'].Name) | Should-BeCollection @('Kms', 'DriveLetters', 'Winget', 'reboot')
        }
    }

    Context '警告' {
        It '插件完全沒列在流程檔時警告' {
            Read-TestPipeline "@{ Offline = 'Tweaks'; FirstLogon = @('Kms', 'DriveLetters') }" -WarningVariable warnings -WarningAction SilentlyContinue | Out-Null

            @($warnings).Count | Should-Be 1
            "$warnings" | Should-BeLikeString '*Winget*'
        }

        It '插件部分時機沒列在流程檔時警告該時機' {
            Add-TestPlugin 'EnglishKeyboard' @{ 'Offline.ps1' = ''; 'PerUser.ps1' = '' }

            Read-TestPipeline "@{ Offline = @('Tweaks', 'EnglishKeyboard'); FirstLogon = @('Kms', 'DriveLetters', 'Winget') }" -WarningVariable warnings -WarningAction SilentlyContinue | Out-Null

            @($warnings).Count | Should-Be 1
            "$warnings" | Should-BeLikeString '*EnglishKeyboard*PerUser*'
        }
    }

    Context '錯誤' {
        It '流程檔不存在' {
            { Get-WinBuildPipeline -Path $pipelinePath -Plugin @() } | Should-Throw -ExceptionMessage '*pipeline.psd1*'
        }

        It '流程檔格式錯誤：<_>' -ForEach @('@{ Offline = ', '@{ Offline = Tweaks }', '@{ Offline = (Get-Date) }') {
            # 呼叫端預設為 Continue；非終止錯誤會讓程式帶著 $null 繼續執行，必須真正擲出例外。
            $ErrorActionPreference = 'Continue'
            { Read-TestPipeline $_ 2>$null } | Should-Throw -ExceptionMessage '*pipeline.psd1*' -AllowNonTerminatingError
        }

        It '列了不存在的插件' {
            { Read-TestPipeline "@{ FirstLogon = @('Kmss') }" } | Should-Throw -ExceptionMessage "*FirstLogon*Kmss*"
        }

        It '插件沒有該時機的入口檔' {
            { Read-TestPipeline "@{ Offline = @('Kms') }" } | Should-Throw -ExceptionMessage '*Kms*Offline*'
        }

        It 'reboot 不在 FirstLogon' -ForEach @('Offline', 'Iso', 'Setup', 'PerUser') {
            { Read-TestPipeline "@{ $_ = @('reboot') }" } | Should-Throw -ExceptionMessage "*$_*reboot*"
        }

        It '未知的時機名稱，並列出可用時機' {
            { Read-TestPipeline "@{ FirstLogin = @('Kms') }" } | Should-Throw -ExceptionMessage "*FirstLogin*FirstLogon*"
        }

        It '步驟不是字串' {
            { Read-TestPipeline "@{ FirstLogon = @(@{ name = 'Kms' }) }" } | Should-Throw -ExceptionMessage '*FirstLogon*'
        }

        It '多個問題一次全部列出' {
            { Read-TestPipeline "@{ FirstLogin = @('Kms'); FirstLogon = @('Kmss'); Offline = @('reboot') }" } |
                Should-Throw -ExceptionMessage '*3*FirstLogin*Offline*reboot*FirstLogon*Kmss*'
        }
    }
}

Describe 'Format-WinBuildPipeline' -Tag Target {
    It '每個有步驟的時機一行，標示執行位置與重新開機點' {
        $pipeline = [ordered]@{
            Iso        = @()
            Offline    = @([PSCustomObject]@{ Kind = 'Plugin'; Name = 'Tweaks' })
            FirstLogon = @(
                [PSCustomObject]@{ Kind = 'Plugin'; Name = 'DriveLetters' }
                [PSCustomObject]@{ Kind = 'Plugin'; Name = 'Kms' }
                [PSCustomObject]@{ Kind = 'Reboot'; Name = 'reboot' }
                [PSCustomObject]@{ Kind = 'Plugin'; Name = 'Winget' }
            )
        }

        $lines = @(Format-WinBuildPipeline -Pipeline $pipeline)

        $lines.Count | Should-Be 2
        $lines[0] | Should-BeLikeString '*建置主機*Offline*Tweaks'
        $lines[1] | Should-BeLikeString '*目標機*FirstLogon*DriveLetters → Kms → ⟳ 重新開機 → Winget'
    }
}
