BeforeAll {
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')

    # 依實測的 UUP dump API 回應格式產生模擬資料。
    function Get-TestBuildList {
        [PSCustomObject]@{
            '11' = [PSCustomObject]@{ title = 'Windows 11, version 26H1 (28000.3086)'; build = '28000.3086'; arch = 'arm64'; created = 1790971972; uuid = 'ac5a87fc-d3e3-4314-afa3-18311cb85672' }
            '12' = [PSCustomObject]@{ title = 'Windows 11, version 26H1 (28000.3086)'; build = '28000.3086'; arch = 'amd64'; created = 1790971938; uuid = '85607ef9-78bd-4a56-9d3e-ae965b063469' }
            '62' = [PSCustomObject]@{ title = 'Preview Update for Windows 11 (28000.3086)'; build = '28000.3086'; arch = 'amd64'; created = 1790097469; uuid = '5dfdb50d-719e-4f51-8eb4-1359664188d7' }
            '70' = [PSCustomObject]@{ title = 'Windows 11 Insider Preview (28120.3181)'; build = '28120.3181'; arch = 'amd64'; created = 1791396918; uuid = 'cb37f441-7218-4f4b-966d-885cd3b44c9b' }
        }
    }

    function Get-TestLanguageResponse([string]$Title = 'Windows 11, version 26H1 (28000.3086)') {
        [PSCustomObject]@{
            langList       = @('en-us', 'zh-tw', 'ja-jp')
            langFancyNames = [PSCustomObject]@{ 'en-us' = 'English (United States)'; 'zh-tw' = 'Chinese (Traditional)'; 'ja-jp' = 'Japanese' }
            updateInfo     = [PSCustomObject]@{ title = $Title; build = '28000.3086'; arch = 'amd64'; ring = 'RETAIL'; created = 1790971938 }
        }
    }

    function Get-TestEditionResponse {
        [PSCustomObject]@{
            editionList       = @('CORE', 'PROFESSIONAL')
            editionFancyNames = [PSCustomObject]@{ CORE = 'Windows Home'; PROFESSIONAL = 'Windows Pro' }
        }
    }

    function Use-TestUupApi([hashtable]$Responses) {
        $script:apiResponses = $Responses
        Mock Invoke-WinBuildUupApi { $script:apiResponses[$Name] }
    }
}

Describe 'Get-WinBuildUupId' {
    It '從輸入擷取組建 ID：<_>' -ForEach @(
        'https://uupdump.net/selectlang.php?id=85607ef9-78bd-4a56-9d3e-ae965b063469'
        'https://uupdump.net/download.php?id=85607ef9-78bd-4a56-9d3e-ae965b063469&pack=zh-tw&edition=professional'
        '85607ef9-78bd-4a56-9d3e-ae965b063469'
        '85607EF9-78BD-4A56-9D3E-AE965B063469'
    ) {
        Get-WinBuildUupId -Text $_ | Should-Be '85607ef9-78bd-4a56-9d3e-ae965b063469'
    }

    It '輸入中沒有組建 ID' {
        { Get-WinBuildUupId -Text 'windows 11 26h1' } | Should-Throw -ExceptionMessage "*無法辨識組建 ID*windows 11 26h1*"
    }
}

Describe 'Find-WinBuildUupBuild' {
    It '依架構過濾，新的組建在前' {
        Use-TestUupApi @{ listid = [PSCustomObject]@{ builds = Get-TestBuildList } }

        $builds = @(Find-WinBuildUupBuild -Search '28000' -Arch 'amd64')

        $builds.Id | Should-BeCollection @('cb37f441-7218-4f4b-966d-885cd3b44c9b', '85607ef9-78bd-4a56-9d3e-ae965b063469', '5dfdb50d-719e-4f51-8eb4-1359664188d7')
        $builds[1].Title | Should-Be 'Windows 11, version 26H1 (28000.3086)'
        $builds[1].Build | Should-Be '28000.3086'
        $builds[1].Created | Should-Be ([DateTimeOffset]::FromUnixTimeSeconds(1790971938).LocalDateTime)
        Should-Invoke Invoke-WinBuildUupApi -ParameterFilter { $Name -eq 'listid' -and $Query.search -eq '28000' -and $Query.sortByDate -eq 1 }
    }

    It 'API 回報沒有結果' {
        Use-TestUupApi @{ listid = [PSCustomObject]@{ error = 'SEARCH_NO_RESULTS' } }

        { Find-WinBuildUupBuild -Search 'zzz' -Arch 'amd64' } | Should-Throw -ExceptionMessage '*找不到*zzz*amd64*'
    }

    It '有結果但沒有符合的架構' {
        Use-TestUupApi @{ listid = [PSCustomObject]@{ builds = Get-TestBuildList } }

        { Find-WinBuildUupBuild -Search '28000' -Arch 'x86' } | Should-Throw -ExceptionMessage '*找不到*28000*x86*'
    }
}

Describe 'Get-WinBuildUupBuild' {
    It '語言與版本都存在時回傳組建選擇結果，版本名稱不分大小寫' {
        Use-TestUupApi @{ listlangs = Get-TestLanguageResponse; listeditions = Get-TestEditionResponse }

        $selection = Get-WinBuildUupBuild -Id '85607ef9-78bd-4a56-9d3e-ae965b063469' -Language 'ZH-TW' -Edition 'Professional'

        $selection.Id | Should-Be '85607ef9-78bd-4a56-9d3e-ae965b063469'
        $selection.Title | Should-Be 'Windows 11, version 26H1 (28000.3086)'
        $selection.Build | Should-Be '28000.3086'
        $selection.Arch | Should-Be 'amd64'
        $selection.Language | Should-Be 'zh-tw'
        $selection.LanguageName | Should-Be 'Chinese (Traditional)'
        $selection.Edition | Should-Be 'PROFESSIONAL'
        $selection.EditionName | Should-Be 'Windows Pro'
        Should-Invoke Invoke-WinBuildUupApi -ParameterFilter { $Name -eq 'listeditions' -and $Query.lang -eq 'zh-tw' }
    }

    It '組建 ID 不存在' {
        Use-TestUupApi @{ listlangs = [PSCustomObject]@{ langList = @(); langFancyNames = @(); updateInfo = $false } }

        { Get-WinBuildUupBuild -Id '00000000-0000-0000-0000-000000000000' -Language 'zh-tw' -Edition 'Professional' } |
            Should-Throw -ExceptionMessage '*查無組建*00000000-0000-0000-0000-000000000000*'
    }

    It '組建沒有設定的語言時列出可用語言' {
        Use-TestUupApi @{ listlangs = Get-TestLanguageResponse }

        { Get-WinBuildUupBuild -Id '85607ef9-78bd-4a56-9d3e-ae965b063469' -Language 'fr-fr' -Edition 'Professional' } |
            Should-Throw -ExceptionMessage "*沒有語言 'fr-fr'*en-us*zh-tw*ja-jp*"
    }

    It '組建沒有設定的版本時列出可用版本' {
        Use-TestUupApi @{ listlangs = Get-TestLanguageResponse; listeditions = Get-TestEditionResponse }

        { Get-WinBuildUupBuild -Id '85607ef9-78bd-4a56-9d3e-ae965b063469' -Language 'zh-tw' -Edition 'Education' } |
            Should-Throw -ExceptionMessage "*沒有版本 'Education'*CORE (Windows Home)*PROFESSIONAL (Windows Pro)*"
    }
}

Describe 'Invoke-WinBuildUupApi' {
    It '無法連線時說明 API 名稱與原因' {
        Mock Invoke-RestMethod { throw [System.Net.Http.HttpRequestException]::new('No such host is known.') }

        { Invoke-WinBuildUupApi -Name 'listid' -Query @{ search = 'x' } } |
            Should-Throw -ExceptionMessage '*無法連線 UUP dump API (listid)*No such host is known.*'
    }
}

Describe 'Select-WinBuildUupBuild' {
    BeforeEach {
        Use-TestUupApi @{ listid = [PSCustomObject]@{ builds = Get-TestBuildList }; listlangs = Get-TestLanguageResponse; listeditions = Get-TestEditionResponse }
        Mock Write-Host {}
        $settings = @{ Arch = 'amd64'; Language = 'zh-tw'; Edition = 'Professional' }
    }

    It '提示含範例；搜尋後輸入編號選擇' {
        $script:answers = [System.Collections.Generic.Queue[string]]::new([string[]]@('28000', '2'))
        Mock Read-Host { $script:answers.Dequeue() }

        $selection = Select-WinBuildUupBuild -Settings $settings

        $selection.Id | Should-Be '85607ef9-78bd-4a56-9d3e-ae965b063469'
        $selection.Edition | Should-Be 'PROFESSIONAL'
        Should-Invoke Read-Host -ParameterFilter { $Prompt -like '*例如*windows 11*uupdump.net*' }
    }

    It '貼上網址時不搜尋，直接查詢該組建' {
        Mock Read-Host { 'https://uupdump.net/selectlang.php?id=85607ef9-78bd-4a56-9d3e-ae965b063469' }

        $selection = Select-WinBuildUupBuild -Settings $settings

        $selection.Id | Should-Be '85607ef9-78bd-4a56-9d3e-ae965b063469'
        Should-NotInvoke Invoke-WinBuildUupApi -ParameterFilter { $Name -eq 'listid' }
    }

    It '無效的編號重新詢問' {
        $script:answers = [System.Collections.Generic.Queue[string]]::new([string[]]@('28000', '9', 'abc', '1'))
        Mock Read-Host { $script:answers.Dequeue() }

        $selection = Select-WinBuildUupBuild -Settings $settings

        $selection.Id | Should-Be 'cb37f441-7218-4f4b-966d-885cd3b44c9b'
        Should-Invoke Read-Host -Times 4 -Exactly
    }

    It '輸入 0 取消' {
        $script:answers = [System.Collections.Generic.Queue[string]]::new([string[]]@('28000', '0'))
        Mock Read-Host { $script:answers.Dequeue() }

        Select-WinBuildUupBuild -Settings $settings | Should-BeNull
        Should-NotInvoke Invoke-WinBuildUupApi -ParameterFilter { $Name -eq 'listlangs' }
    }

    It '最多顯示 15 筆，並提示未顯示的筆數' {
        $many = [ordered]@{}
        for ($i = 0; $i -lt 20; $i++) {
            $many["$i"] = [PSCustomObject]@{ title = "Build $i"; build = "1.$i"; arch = 'amd64'; created = 1790000000 + $i; uuid = [guid]::NewGuid().ToString() }
        }
        Use-TestUupApi @{ listid = [PSCustomObject]@{ builds = [PSCustomObject]$many }; listlangs = Get-TestLanguageResponse; listeditions = Get-TestEditionResponse }
        $script:answers = [System.Collections.Generic.Queue[string]]::new([string[]]@('build', '0'))
        Mock Read-Host { $script:answers.Dequeue() }

        Select-WinBuildUupBuild -Settings $settings

        Should-Invoke Write-Host -Times 15 -Exactly -ParameterFilter { "$Object" -like '  `[*`] Build *' }
        Should-Invoke Write-Host -ParameterFilter { "$Object" -like '*還有 5 筆*' }
    }
}
