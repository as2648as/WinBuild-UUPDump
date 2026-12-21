BeforeAll {
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')

    # 在 TestDrive 建立插件資料夾；$Files 為「檔名 = 內容」。
    function Add-TestPlugin([string]$Name, [hashtable]$Files) {
        $dir = Join-Path $TestDrive "Plugins\$Name"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        foreach ($file in $Files.Keys) {
            Set-Content -LiteralPath (Join-Path $dir $file) -Value $Files[$file] -Encoding UTF8
        }
    }
}

Describe 'Find-WinBuildPlugin' -Tag Target {
    BeforeEach {
        $pluginsDir = Join-Path $TestDrive 'Plugins'
        Remove-Item -LiteralPath $pluginsDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    Context '沒有插件' {
        It 'Plugins 資料夾不存在時回傳空清單' {
            @(Find-WinBuildPlugin -Path $pluginsDir).Count | Should-Be 0
        }

        It 'Plugins 資料夾是空的時回傳空清單' {
            New-Item -ItemType Directory -Path $pluginsDir | Out-Null
            @(Find-WinBuildPlugin -Path $pluginsDir).Count | Should-Be 0
        }
    }

    Context '檔名即時機' {
        It '時機腳本 FirstLogon.ps1 對應 FirstLogon 時機' {
            Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = '' }

            $plugin = Find-WinBuildPlugin -Path $pluginsDir

            $plugin.Name | Should-Be 'Kms'
            $plugin.Hooks['FirstLogon'].Kind | Should-Be 'Script'
            $plugin.Hooks['FirstLogon'].Path | Should-Be (Join-Path $pluginsDir 'Kms\FirstLogon.ps1')
        }

        It '時機資料檔 Offline.psd1 視為宣告式' {
            Add-TestPlugin 'Tweaks' @{ 'Offline.psd1' = '@{}' }

            (Find-WinBuildPlugin -Path $pluginsDir).Hooks['Offline'].Kind | Should-Be 'Data'
        }

        It '同一插件可支援多個時機' {
            Add-TestPlugin 'EnglishKeyboard' @{ 'Offline.ps1' = ''; 'PerUser.ps1' = '' }

            $hooks = (Find-WinBuildPlugin -Path $pluginsDir).Hooks
            @($hooks.Keys | Sort-Object) | Should-BeCollection @('Offline', 'PerUser')
        }

        It '檔名大小寫不同仍對應到標準時機名稱' {
            Add-TestPlugin 'Kms' @{ 'firstlogon.ps1' = '' }

            @((Find-WinBuildPlugin -Path $pluginsDir).Hooks.Keys) | Should-BeCollection @('FirstLogon')
        }

        It '測試檔、輔助腳本與其他副檔名不算入口' {
            Add-TestPlugin 'Kms' @{
                'FirstLogon.ps1'       = ''
                'FirstLogon.Tests.ps1' = ''
                'Helper.ps1'           = ''
                'Offline.txt'          = ''
            }

            @((Find-WinBuildPlugin -Path $pluginsDir).Hooks.Keys) | Should-BeCollection @('FirstLogon')
        }

        It '同一時機同時有腳本與資料檔時報錯並指出插件與時機' {
            Add-TestPlugin 'Tweaks' @{ 'Offline.ps1' = ''; 'Offline.psd1' = '@{}' }

            { Find-WinBuildPlugin -Path $pluginsDir } | Should-Throw -ExceptionMessage '*Tweaks*Offline*'
        }
    }

    Context '插件設定 config.psd1' {
        It '讀入 config.psd1' {
            Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = ''; 'config.psd1' = "@{ server = 'kms.example.invalid'; port = 1688 }" }

            $config = (Find-WinBuildPlugin -Path $pluginsDir).Config
            $config.server | Should-Be 'kms.example.invalid'
            $config.port | Should-Be 1688
        }

        It '沒有 config.psd1 時 Config 為 $null' {
            Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = '' }

            (Find-WinBuildPlugin -Path $pluginsDir).Config | Should-BeNull
        }

        It '有 config.sample.psd1 但沒有 config.psd1_報錯提示複製範本' {
            Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = ''; 'config.sample.psd1' = "@{ Server = '' }" }

            { Find-WinBuildPlugin -Path $pluginsDir } | Should-Throw -ExceptionMessage "*Kms*config.sample.psd1*config.psd1*"
        }

        It 'config.psd1 格式錯誤時報錯並指出插件：<_>' -ForEach @('@{ server = ', '@{ server = kms }', '@{ server = (Get-Date) }') {
            # 呼叫端預設為 Continue；非終止錯誤會讓程式帶著 $null 繼續執行，必須真正擲出例外。
            $ErrorActionPreference = 'Continue'
            Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = ''; 'config.psd1' = $_ }

            { Find-WinBuildPlugin -Path $pluginsDir 2>$null } | Should-Throw -ExceptionMessage '*Kms*config.psd1*' -AllowNonTerminatingError
        }
    }

    Context '多個插件' {
        It '沒有任何入口檔的資料夾發出警告並略過' {
            Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = '' }
            Add-TestPlugin 'Draft' @{ 'Helper.ps1' = '' }

            $plugins = @(Find-WinBuildPlugin -Path $pluginsDir -WarningVariable warnings -WarningAction SilentlyContinue)

            @($plugins.Name) | Should-BeCollection @('Kms')
            "$warnings" | Should-BeLikeString '*Draft*'
        }

        It '依插件名稱排序' {
            Add-TestPlugin 'Winget' @{ 'FirstLogon.ps1' = '' }
            Add-TestPlugin 'DriveLetters' @{ 'FirstLogon.ps1' = '' }
            Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = '' }

            @((Find-WinBuildPlugin -Path $pluginsDir).Name) | Should-BeCollection @('DriveLetters', 'Kms', 'Winget')
        }
    }
}
