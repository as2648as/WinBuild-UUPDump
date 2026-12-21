BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\..\Runtime\WinBuild.Runtime.psm1') -Force
    $global:EnglishKeyboardEntry = Join-Path $PSScriptRoot 'PerUser.ps1'

    # 模擬 Get-WinUserLanguageList 傳回的語言項目。
    function Get-TestLanguage([string]$Tag, [string[]]$Tips) {
        $list = [System.Collections.Generic.List[string]]::new()
        foreach ($tip in $Tips) { $list.Add($tip) }
        [PSCustomObject]@{ LanguageTag = $Tag; InputMethodTips = $list }
    }
}

Describe 'EnglishKeyboard PerUser 插件' -Tag Target {
    BeforeEach {
        $global:EnglishKeyboardSaved = $null
        Mock New-WinUserLanguageList { , [System.Collections.Generic.List[object]]@(Get-TestLanguage 'en-US' @('0409:00000409')) }
        Mock Set-WinUserLanguageList { $global:EnglishKeyboardSaved = $LanguageList } -RemoveParameterType LanguageList
        Mock Write-WinBuildLog {}
    }

    It '沒有 en-US 時加在語言清單最後，附美式鍵盤' {
        Mock Get-WinUserLanguageList { , [System.Collections.Generic.List[object]]@(Get-TestLanguage 'zh-Hant-TW' @('0404:{B115690A-EA02-48D5-A231-E3578D2FDF80}{B2F9C502-1742-11D4-9790-0080C882687E}')) }

        & $global:EnglishKeyboardEntry -Context @{ Plugin = 'EnglishKeyboard' }

        @($global:EnglishKeyboardSaved | ForEach-Object { $_.LanguageTag }) | Should-BeCollection @('zh-Hant-TW', 'en-US')
        @($global:EnglishKeyboardSaved[1].InputMethodTips) | Should-BeCollection @('0409:00000409')
    }

    It 'en-US 已在清單但沒有輸入法時補上美式鍵盤' {
        Mock Get-WinUserLanguageList { , [System.Collections.Generic.List[object]]@((Get-TestLanguage 'zh-Hant-TW' @('0404:x')), (Get-TestLanguage 'en-US' @())) }

        & $global:EnglishKeyboardEntry -Context @{ Plugin = 'EnglishKeyboard' }

        @($global:EnglishKeyboardSaved | ForEach-Object { $_.LanguageTag }) | Should-BeCollection @('zh-Hant-TW', 'en-US')
        @($global:EnglishKeyboardSaved[1].InputMethodTips) | Should-BeCollection @('0409:00000409')
    }

    It '已有 en-US 美式鍵盤時不變更' {
        Mock Get-WinUserLanguageList { , [System.Collections.Generic.List[object]]@((Get-TestLanguage 'zh-Hant-TW' @('0404:x')), (Get-TestLanguage 'en-US' @('0409:00000409'))) }

        & $global:EnglishKeyboardEntry -Context @{ Plugin = 'EnglishKeyboard' }

        Should-NotInvoke Set-WinUserLanguageList
    }
}
