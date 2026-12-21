BeforeAll {
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')

    function Read-TestSettingFile([string]$Content) {
        $path = Join-Path $TestDrive 'settings.psd1'
        Set-Content -LiteralPath $path -Value $Content -Encoding UTF8
        Read-WinBuildSettingFile -Path $path
    }

    # 有效設定；$Override 以「欄位 = psd1 片段」取代或移除 ($null) 欄位。
    function Get-TestSettingText([hashtable]$Override = @{}) {
        $fields = [ordered]@{
            Arch           = "'amd64'"
            Language       = "'zh-tw'"
            Edition        = "'Professional'"
            VirtualEdition = "'Enterprise'"
            Convert        = '@{ AddUpdates = 1; Cleanup = 1; ResetBase = 0; NetFx3 = 0; SkipEdge = 1; UpdtBootFiles = 1; ForceDism = 1; SkipWinRE = 0 }'
            Apps           = "@('Microsoft.WindowsStore_8wekyb3d8bbwe', 'Microsoft.Paint_8wekyb3d8bbwe')"
        }
        foreach ($key in $Override.Keys) { $fields[$key] = $Override[$key] }
        $lines = foreach ($key in $fields.Keys) { if ($null -ne $fields[$key]) { "    $key = $($fields[$key])" } }
        "@{`n$($lines -join "`n")`n}"
    }
}

Describe 'Read-WinBuildSettingFile' {
    It '讀入全部欄位' {
        $settings = Read-TestSettingFile (Get-TestSettingText)

        $settings.Arch | Should-Be 'amd64'
        $settings.Language | Should-Be 'zh-tw'
        $settings.Edition | Should-Be 'Professional'
        $settings.VirtualEdition | Should-Be 'Enterprise'
        $settings.Convert.ResetBase | Should-Be 0
        $settings.Apps | Should-BeCollection @('Microsoft.WindowsStore_8wekyb3d8bbwe', 'Microsoft.Paint_8wekyb3d8bbwe')
    }

    It '不產生虛擬版本、沒有 App、只寫一個 App 字串都可接受' {
        (Read-TestSettingFile (Get-TestSettingText @{ VirtualEdition = "''"; Apps = '@()' })).Apps.Count | Should-Be 0
        $single = Read-TestSettingFile (Get-TestSettingText @{ Apps = "'Microsoft.Paint_8wekyb3d8bbwe'" })
        Should-HaveType -Actual $single.Apps -Expected ([string[]])
    }

    It '一次列出所有問題：缺少欄位、架構不支援、未知欄位' {
        { Read-TestSettingFile (Get-TestSettingText @{ Arch = "'mips'"; Language = $null; Edition = "''"; Lang = "'zh-tw'" }) } |
            Should-Throw -ExceptionMessage "*4 個問題*Arch*mips*amd64*Language*Edition*未知的欄位 'Lang'*"
    }

    It '轉換設定、App 清單與虛擬版本的問題一起列出' {
        $text = Get-TestSettingText @{
            VirtualEdition = $null
            Convert        = '@{ AddUpdates = 2; Cleanup = 1; ResetBase = 0; NetFx3 = 0; SkipEdge = 1; UpdtBootFiles = 1; ForceDism = 1; Typo = 1 }'
            Apps           = "@('Microsoft.Paint_8wekyb3d8bbwe', 3)"
        }

        { Read-TestSettingFile $text } |
            Should-Throw -ExceptionMessage "*5 個問題*VirtualEdition*Convert.AddUpdates 必須是 0 或 1*Convert 缺少 SkipWinRE*Convert 未知的欄位 'Typo'*Apps*字串*"
    }

    It '找不到設定檔' {
        { Read-WinBuildSettingFile -Path (Join-Path $TestDrive 'missing.psd1') } | Should-Throw -ExceptionMessage '*找不到設定檔*missing.psd1*'
    }

    It '設定檔格式錯誤' {
        $ErrorActionPreference = 'Continue'
        { Read-TestSettingFile '@{ Arch = ' 2>$null } | Should-Throw -ExceptionMessage '*settings.psd1*無法讀取*' -AllowNonTerminatingError
    }

    It '專案根目錄的 settings.psd1 本身有效' {
        $settings = Read-WinBuildSettingFile -Path (Join-Path $PSScriptRoot '..\settings.psd1')

        $settings.VirtualEdition | Should-Be 'Enterprise'
    }
}
