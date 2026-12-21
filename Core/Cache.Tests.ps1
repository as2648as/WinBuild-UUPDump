BeforeAll {
    foreach ($file in 'Plugin', 'Pipeline', 'Runner', 'Registry', 'Deploy', 'Image', 'Iso', 'Settings', 'Uup') {
        . (Join-Path $PSScriptRoot "$file.ps1")
    }
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')
    . (Join-Path $PSScriptRoot '..\Dev\TestMedia.ps1')

    function Get-TestSetting([hashtable]$Convert = @{}, [string]$VirtualEdition = 'Enterprise', [string[]]$Apps = @('Microsoft.WindowsStore_8wekyb3d8bbwe', 'Microsoft.Paint_8wekyb3d8bbwe')) {
        $values = [ordered]@{ AddUpdates = 1; Cleanup = 1; ResetBase = 0; NetFx3 = 0; SkipEdge = 1; UpdtBootFiles = 1; ForceDism = 1; SkipWinRE = 0 }
        foreach ($key in $Convert.Keys) { $values[$key] = $Convert[$key] }
        @{ Arch = 'amd64'; Language = 'zh-tw'; Edition = 'Professional'; VirtualEdition = $VirtualEdition; Convert = [hashtable]$values; Apps = $Apps }
    }

    function Read-TestIni([string]$Path) {
        $values = @{}
        foreach ($line in Get-Content -LiteralPath $Path) {
            if ($line -match '^\s*([^=\[]+?)\s*=(.*)$') { $values[$Matches[1]] = $Matches[2] }
        }
        $values
    }

    function Invoke-TestCleanIso([hashtable]$Settings = (Get-TestSetting)) {
        Get-WinBuildCleanIso -Selection $selection -Settings $Settings -CacheRoot $cacheRoot
    }
}

Describe '轉換設定指紋' {
    It '相同設定得到相同指紋；App 只換順序時不變' {
        $a = Get-WinBuildConvertFingerprint -Settings (Get-TestSetting)
        $b = Get-WinBuildConvertFingerprint -Settings (Get-TestSetting -Apps @('Microsoft.Paint_8wekyb3d8bbwe', 'Microsoft.WindowsStore_8wekyb3d8bbwe'))

        $b | Should-Be $a
    }

    It '任一轉換設定改變時指紋不同：<Name>' -ForEach @(
        @{ Name = 'ResetBase'; Changed = { Get-TestSetting -Convert @{ ResetBase = 1 } } }
        @{ Name = 'VirtualEdition'; Changed = { Get-TestSetting -VirtualEdition '' } }
        @{ Name = 'Apps'; Changed = { Get-TestSetting -Apps @('Microsoft.Paint_8wekyb3d8bbwe') } }
    ) {
        Get-WinBuildConvertFingerprint -Settings (& $Changed) | Should-NotBe (Get-WinBuildConvertFingerprint -Settings (Get-TestSetting))
    }
}

Describe 'Write-WinBuildConvertConfig' {
    BeforeEach {
        $packageDir = Join-Path $TestDrive "package-$([guid]::NewGuid().ToString('N'))"
        Expand-Archive -LiteralPath (Build-TestUupPackage -Path "$packageDir.zip") -DestinationPath $packageDir
    }

    It '寫入固定值與設定值，其他行不變，App 清單與設定一致' {
        Write-WinBuildConvertConfig -PackageDir $packageDir -Settings (Get-TestSetting)

        $ini = Read-TestIni (Join-Path $packageDir 'ConvertConfig.ini')
        $expected = @{
            AutoStart = '1'; AutoExit = '1'; SkipISO = '0'; wim2esd = '0'; wim2swm = '0'; CustomList = '1'
            AddUpdates = '1'; Cleanup = '1'; ResetBase = '0'; NetFx3 = '0'; SkipEdge = '1'; UpdtBootFiles = '1'; ForceDism = '1'; SkipWinRE = '0'
            StartVirtual = '1'; vAutoStart = '1'; vAutoEditions = 'Enterprise'; vDeleteSource = '1'; vSkipISO = '0'
            LCUwinre = '1'; Drv_Source = '\Drivers'; vSortEditions = ''
        }
        foreach ($key in $expected.Keys) { $ini[$key] | Should-Be $expected[$key] -Because $key }
        Get-Content -LiteralPath (Join-Path $packageDir 'ConvertConfig.ini') | Should-ContainCollection '[Store_Apps]'
        @(Get-Content -LiteralPath (Join-Path $packageDir 'CustomAppsList.txt') | Where-Object { $_ -and -not $_.StartsWith('#') }) |
            Should-BeCollection @('Microsoft.WindowsStore_8wekyb3d8bbwe', 'Microsoft.Paint_8wekyb3d8bbwe')
    }

    It '不產生虛擬版本時關閉 StartVirtual' {
        Write-WinBuildConvertConfig -PackageDir $packageDir -Settings (Get-TestSetting -VirtualEdition '')

        (Read-TestIni (Join-Path $packageDir 'ConvertConfig.ini')).StartVirtual | Should-Be '0'
    }

    It 'ConvertConfig.ini 少了預期的設定項時指出是哪一項' {
        $broken = ($TestConvertConfig -split "`r?`n" | Where-Object { $_ -notmatch '^SkipISO' }) -join "`r`n"
        $dir = Join-Path $TestDrive 'broken'
        Expand-Archive -LiteralPath (Build-TestUupPackage -Path "$dir.zip" -ConvertConfig $broken) -DestinationPath $dir

        { Write-WinBuildConvertConfig -PackageDir $dir -Settings (Get-TestSetting) } | Should-Throw -ExceptionMessage '*ConvertConfig.ini*SkipISO*'
    }
}

Describe 'Get-WinBuildCleanIso' {
    BeforeAll {
        $script:sourceIso = Build-TestMediaIso -WorkDir (Join-Path $TestDrive 'fixture') -EditionCount 1
        $script:packageZip = Build-TestUupPackage -Path (Join-Path $TestDrive 'package.zip')
        $script:selection = [PSCustomObject]@{
            Id = '85607ef9-78bd-4a56-9d3e-ae965b063469'; Title = 'Windows 11, version 26H1 (28000.3086)'; Build = '28000.3086'; Arch = 'amd64'
            Language = 'zh-tw'; LanguageName = 'Chinese (Traditional)'; Edition = 'PROFESSIONAL'; EditionName = 'Windows Pro'
        }
    }

    BeforeEach {
        $cacheRoot = Join-Path $TestDrive "cache-$([guid]::NewGuid().ToString('N'))"
        $slot = Join-Path $cacheRoot '28000.3086_zh-tw_PROFESSIONAL_amd64'
        $cleanIso = Join-Path $slot 'clean.iso'
        $env:WINBUILD_FAKE_SOURCE = $sourceIso
        $env:WINBUILD_FAKE_EXIT = $null
        $env:WINBUILD_FAKE_COPIES = $null
        Mock Invoke-WebRequest { Copy-Item -LiteralPath $packageZip -Destination $OutFile }
        $script:hostLines = [System.Collections.Generic.List[string]]::new()
        Mock Write-Host { $script:hostLines.Add("$Object") }
    }

    AfterEach {
        $env:WINBUILD_FAKE_SOURCE = $null
        $env:WINBUILD_FAKE_EXIT = $null
        $env:WINBUILD_FAKE_COPIES = $null
    }

    It '沒有快取：下載轉換後留下 clean.iso 與 cache.json，刪除下載包' {
        $result = Invoke-TestCleanIso

        $result | Should-Be $cleanIso
        (Get-FileHash -LiteralPath $cleanIso).Hash | Should-Be (Get-FileHash -LiteralPath $sourceIso).Hash
        $record = Get-Content -LiteralPath (Join-Path $slot 'cache.json') -Raw | ConvertFrom-Json
        $record.Id | Should-Be $selection.Id
        $record.Fingerprint | Should-Be (Get-WinBuildConvertFingerprint -Settings (Get-TestSetting))
        $record.Sha256 | Should-Be (Get-FileHash -LiteralPath $cleanIso).Hash
        Test-Path -LiteralPath (Join-Path $slot 'package') | Should-BeFalse
    }

    It '送給 get.php 的參數：<Name>' -ForEach @(
        @{ Name = '有虛擬版本'; VirtualEdition = 'Enterprise'; Autodl = 3 }
        @{ Name = '沒有虛擬版本'; VirtualEdition = ''; Autodl = 2 }
    ) {
        Invoke-TestCleanIso -Settings (Get-TestSetting -VirtualEdition $VirtualEdition) | Out-Null

        Should-Invoke Invoke-WebRequest -Times 1 -Exactly -ParameterFilter {
            $Method -eq 'Post' -and
            $Uri -eq 'https://uupdump.net/get.php?id=85607ef9-78bd-4a56-9d3e-ae965b063469&pack=zh-tw&edition=professional' -and
            $Body.autodl -eq $Autodl -and $Body.updates -eq 1 -and $Body.cleanup -eq 1 -and
            $(if ($VirtualEdition) { $Body['virtualEditions[]'] -eq $VirtualEdition } else { -not $Body.ContainsKey('virtualEditions[]') })
        }
    }

    It '快取可用時不下載也不轉換' {
        Invoke-TestCleanIso | Out-Null
        $written = (Get-Item -LiteralPath $cleanIso).LastWriteTimeUtc

        Invoke-TestCleanIso | Should-Be $cleanIso

        Should-Invoke Invoke-WebRequest -Times 1 -Exactly
        (Get-Item -LiteralPath $cleanIso).LastWriteTimeUtc | Should-Be $written
    }

    It '轉換設定變更時說明差異並重新下載轉換' {
        Invoke-TestCleanIso | Out-Null

        Invoke-TestCleanIso -Settings (Get-TestSetting -Convert @{ ResetBase = 1 } -Apps @('Microsoft.Paint_8wekyb3d8bbwe', 'Microsoft.WindowsTerminal_8wekyb3d8bbwe')) | Out-Null

        Should-Invoke Invoke-WebRequest -Times 2 -Exactly
        $message = $hostLines -join "`n"
        $message | Should-BeLikeString '*ResetBase*0*1*'
        $message | Should-BeLikeString '*Microsoft.WindowsTerminal_8wekyb3d8bbwe*'
        $message | Should-BeLikeString '*Microsoft.WindowsStore_8wekyb3d8bbwe*'
    }

    It 'clean.iso 損毀時說明原因並重新下載轉換' {
        Invoke-TestCleanIso | Out-Null
        [System.IO.File]::AppendAllText($cleanIso, 'corrupt')

        Invoke-TestCleanIso | Out-Null

        Should-Invoke Invoke-WebRequest -Times 2 -Exactly
        ($hostLines -join "`n") | Should-BeLikeString '*SHA256*'
        (Get-FileHash -LiteralPath $cleanIso).Hash | Should-Be (Get-FileHash -LiteralPath $sourceIso).Hash
    }

    It '轉換失敗：保留下載包，舊的 clean.iso 不受影響' {
        Invoke-TestCleanIso | Out-Null
        $oldHash = (Get-FileHash -LiteralPath $cleanIso).Hash
        $env:WINBUILD_FAKE_EXIT = '1'

        { Invoke-TestCleanIso -Settings (Get-TestSetting -Convert @{ ResetBase = 1 }) } | Should-Throw -ExceptionMessage '*結束碼 1*package*續傳*'

        Test-Path -LiteralPath (Join-Path $slot 'package\uup_download_windows.cmd') | Should-BeTrue
        (Get-FileHash -LiteralPath $cleanIso).Hash | Should-Be $oldHash
        (Get-Content -LiteralPath (Join-Path $slot 'cache.json') -Raw | ConvertFrom-Json).Fingerprint |
            Should-Be (Get-WinBuildConvertFingerprint -Settings (Get-TestSetting))
    }

    It '沿用上次留下的下載包續傳，不重新取得' {
        $env:WINBUILD_FAKE_EXIT = '1'
        { Invoke-TestCleanIso } | Should-Throw
        $env:WINBUILD_FAKE_EXIT = $null

        Invoke-TestCleanIso | Should-Be $cleanIso

        Should-Invoke Invoke-WebRequest -Times 1 -Exactly
    }

    It '結束碼為 0 但沒有產出 ISO' {
        $env:WINBUILD_FAKE_SOURCE = $null

        { Invoke-TestCleanIso } | Should-Throw -ExceptionMessage '*沒有產出 ISO*'
        Test-Path -LiteralPath (Join-Path $slot 'package') | Should-BeTrue
    }

    It '下載腳本以 Windows PowerShell 的模組路徑執行 (它會呼叫 powershell.exe)' {
        $env:WINBUILD_FAKE_EXIT = '1'

        { Invoke-TestCleanIso } | Should-Throw

        $modulePath = Get-Content -LiteralPath (Join-Path $slot 'package\psmodulepath.txt') -Raw
        $modulePath | Should-BeLikeString '*WindowsPowerShell*'
        $modulePath | Should-NotBeLikeString "*$PSHOME*"
    }

    It '產出不只一個 ISO' {
        $env:WINBUILD_FAKE_COPIES = '2'

        { Invoke-TestCleanIso } | Should-Throw -ExceptionMessage '*2 個 ISO*'
    }

    It '沒有系統管理員權限時阻擋' {
        Mock Test-WinBuildAdministrator { $false }

        { Invoke-TestCleanIso } | Should-Throw -ExceptionMessage '*系統管理員*'
        Should-NotInvoke Invoke-WebRequest
    }

    Context 'Resolve-WinBuildCleanIso' {
        It '以網址指定組建，取得乾淨 ISO 後可接續建置' {
            Mock Get-WinBuildUupBuild { $selection }
            Mock Select-WinBuildUupBuild {}

            $clean = Resolve-WinBuildCleanIso -Settings (Get-TestSetting) -UupId 'https://uupdump.net/selectlang.php?id=85607ef9-78bd-4a56-9d3e-ae965b063469' -CacheRoot $cacheRoot

            $clean | Should-Be $cleanIso
            Should-Invoke Get-WinBuildUupBuild -ParameterFilter { $Id -eq '85607ef9-78bd-4a56-9d3e-ae965b063469' -and $Language -eq 'zh-tw' -and $Edition -eq 'Professional' }
            Should-NotInvoke Select-WinBuildUupBuild

            $pipelinePath = Join-Path $TestDrive 'empty-pipeline.psd1'
            Set-Content -LiteralPath $pipelinePath -Value '@{}'
            $pipeline = Get-WinBuildPipeline -Path $pipelinePath -Plugin @()
            $output = Join-Path $cacheRoot 'Output'
            $iso = Invoke-WinBuild -IsoPath $clean -Pipeline $pipeline -Context @{} -WorkPath (Join-Path $cacheRoot 'Work') -OutputPath $output
            Test-Path -LiteralPath $iso | Should-BeTrue
            Clear-TestMount $TestDrive
        }

        It '互動選擇時取消：不下載' {
            Mock Select-WinBuildUupBuild { $null }

            Resolve-WinBuildCleanIso -Settings (Get-TestSetting) -CacheRoot $cacheRoot | Should-BeNull
            Should-NotInvoke Invoke-WebRequest
        }
    }
}
