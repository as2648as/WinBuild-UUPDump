BeforeAll {
    . (Join-Path $PSScriptRoot 'Plugin.ps1')
    . (Join-Path $PSScriptRoot 'Pipeline.ps1')
    . (Join-Path $PSScriptRoot 'Runner.ps1')
    . (Join-Path $PSScriptRoot 'Registry.ps1')
    . (Join-Path $PSScriptRoot 'Deploy.ps1')
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')
    . (Join-Path $PSScriptRoot '..\Dev\TestMedia.ps1')

    function Add-TestPlugin([string]$Name, [hashtable]$Files) {
        $dir = Join-Path $workRoot "Plugins\$Name"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        foreach ($file in $Files.Keys) {
            Set-Content -LiteralPath (Join-Path $dir $file) -Value $Files[$file] -Encoding UTF8
        }
    }

    function Get-TestPipeline([string]$Content) {
        $path = Join-Path $workRoot 'pipeline.psd1'
        Set-Content -LiteralPath $path -Value $Content -Encoding UTF8
        Get-WinBuildPipeline -Path $path -Plugin @(Find-WinBuildPlugin -Path (Join-Path $workRoot 'Plugins')) -WarningAction SilentlyContinue
    }

    function Invoke-TestOffline([string]$Iso = $isoPath, [string]$Pipeline = "@{ Offline = @('Tweaks', 'Marker') }") {
        Invoke-WinBuildOffline -IsoPath $Iso -Pipeline (Get-TestPipeline $Pipeline) -Context @{} -WorkPath (Join-Path $workRoot 'Work')
    }

    function Get-MountedUnder([string]$Root) {
        @(Get-WindowsImage -Mounted | Where-Object { $_.Path -like "$Root*" })
    }
}

Describe 'Invoke-WinBuildOffline' {
    BeforeAll {
        $fixtureDir = Join-Path $TestDrive 'fixture'
        $script:isoPath = Build-TestMediaIso -WorkDir $fixtureDir
        $script:isoHash = (Get-FileHash -LiteralPath $isoPath).Hash
    }

    BeforeEach {
        $workRoot = Join-Path $TestDrive "run-$([guid]::NewGuid().ToString('N'))"
        $mediaDir = Join-Path $workRoot 'Work\Build\test'
        Add-TestPlugin 'Tweaks' @{ 'Offline.psd1' = "@{ registry = @(@{ hive = 'Software'; path = 'WinBuildTest'; values = @{ Applied = 1 } }) }" }
        Add-TestPlugin 'Marker' @{ 'Offline.ps1' = 'param($Context) Set-Content -LiteralPath (Join-Path $Context.MountDir "plugin.txt") -Value "$($Context.Image.Index)|$($Context.Image.Name)|$(Test-Path (Join-Path $Context.MediaDir "setup.txt"))"' }
        Add-TestPlugin 'Broken' @{ 'Offline.ps1' = 'param($Context) throw "插件壞掉"' }
        Add-TestPlugin 'BrokenSecond' @{ 'Offline.ps1' = 'param($Context) if ($Context.Image.Index -eq 2) { throw "第二版壞掉" }' }
    }

    AfterEach {
        Clear-TestMount $TestDrive
    }

    Context '成功' {
        It '每個版本都執行插件並提交，乾淨 ISO 不變' {
            $result = Invoke-TestOffline

            $result.MediaDir | Should-Be $mediaDir
            $result.Label | Should-Be 'WINBUILD_TEST'
            Test-Path -LiteralPath (Join-Path $mediaDir 'setup.txt') | Should-BeTrue
            $wim = Join-Path $mediaDir 'sources\install.wim'
            foreach ($index in 1, 2) {
                $applied = Join-Path $workRoot "applied$index"
                Expand-TestImage -WimPath $wim -Index $index -Destination $applied
                Get-TestImageValue $applied Software 'WinBuildTest' 'Applied' | Should-Be 1
                $name = "Edition $([char](64 + $index))"
                (Get-Content -LiteralPath (Join-Path $applied 'plugin.txt')) | Should-Be "$index|$name|True"
            }
            (Get-FileHash -LiteralPath $isoPath).Hash | Should-Be $isoHash
            (Get-DiskImage -ImagePath $isoPath).Attached | Should-BeFalse
            (Get-MountedUnder $workRoot).Count | Should-Be 0
        }

        It 'Offline 插件修改映像後提交_install.wim 仍保有 Edition、版本與語言' {
            $result = Invoke-TestOffline

            $info = Get-WindowsImage -ImagePath (Join-Path $result.MediaDir 'sources\install.wim') -Index 1
            $info.EditionId | Should-Be 'Enterprise'
            "$($info.Version)" | Should-Be '10.0.26300.10253'
            (@($info.Languages) -join ',') | Should-Be 'zh-TW'
        }

        It 'Offline 流程是空的：仍複製出工作資料夾，但不掛載 WIM' {
            Mock Mount-WinBuildImage {}

            Invoke-TestOffline -Pipeline '@{}'

            Test-Path -LiteralPath (Join-Path $mediaDir 'sources\install.wim') | Should-BeTrue
            Should-NotInvoke Mount-WinBuildImage
        }

        It '覆蓋上次留下的工作資料夾' {
            New-Item -ItemType Directory -Force -Path $mediaDir | Out-Null
            Set-Content -LiteralPath (Join-Path $mediaDir 'leftover.txt') -Value 'old'

            Invoke-TestOffline

            Test-Path -LiteralPath (Join-Path $mediaDir 'leftover.txt') | Should-BeFalse
        }

        It '只有目標機步驟時仍掛載映像並部署執行期' {
            Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = 'param($Context)' }

            Invoke-TestOffline -Pipeline "@{ FirstLogon = @('Kms') }"

            $applied = Join-Path $workRoot 'applied'
            Expand-TestImage -WimPath (Join-Path $mediaDir 'sources\install.wim') -Index 2 -Destination $applied
            Test-Path -LiteralPath (Join-Path $applied 'ProgramData\WinBuild\Plugins\Kms\FirstLogon.ps1') | Should-BeTrue
            Test-Path -LiteralPath (Join-Path $applied 'Windows\Setup\Scripts\SetupComplete.cmd') | Should-BeTrue
        }

        It '開始前捨棄上次殘留的 WIM 掛載點' {
            $staleWim = Join-Path $workRoot 'stale.wim'
            Copy-Item -LiteralPath (Join-Path $fixtureDir 'media\sources\install.wim') -Destination $staleWim
            $staleMount = Join-Path $workRoot 'Work\Mount\stale'
            New-Item -ItemType Directory -Force -Path $staleMount | Out-Null
            Mount-WindowsImage -ImagePath $staleWim -Index 1 -Path $staleMount | Out-Null

            Invoke-TestOffline

            (Get-MountedUnder $workRoot).Count | Should-Be 0
            Test-Path -LiteralPath $staleMount | Should-BeFalse
        }
    }

    Context '失敗' {
        It '插件失敗：刪除工作資料夾、不留掛載，錯誤指出版本與插件' {
            { Invoke-TestOffline -Pipeline "@{ Offline = @('Tweaks', 'Broken') }" } |
                Should-Throw -ExceptionMessage "*第 1 個版本 (Edition A)*'Broken'*插件壞掉*"

            Test-Path -LiteralPath $mediaDir | Should-BeFalse
            (Get-MountedUnder $workRoot).Count | Should-Be 0
            (Get-DiskImage -ImagePath $isoPath).Attached | Should-BeFalse
        }

        It '第 1 個版本成功、第 2 個失敗：不留下半成品' {
            { Invoke-TestOffline -Pipeline "@{ Offline = @('Tweaks', 'BrokenSecond') }" } |
                Should-Throw -ExceptionMessage '*第 2 個版本 (Edition B)*第二版壞掉*'

            Test-Path -LiteralPath $mediaDir | Should-BeFalse
            (Get-MountedUnder $workRoot).Count | Should-Be 0
            (Get-FileHash -LiteralPath $isoPath).Hash | Should-Be $isoHash
        }

        It 'ISO 不存在' {
            { Invoke-TestOffline -Iso (Join-Path $workRoot 'missing.iso') } |
                Should-Throw -ExceptionMessage '*找不到 ISO*missing.iso*'
        }

        It '檔案不是 ISO' {
            $fake = Join-Path $workRoot 'fake.iso'
            Set-Content -LiteralPath $fake -Value 'not an iso'

            { Invoke-TestOffline -Iso $fake } | Should-Throw -ExceptionMessage '*無法掛載 ISO*fake.iso*'
            Test-Path -LiteralPath (Join-Path $workRoot 'Work\Build\fake') | Should-BeFalse
        }

        It 'ISO 裡沒有 sources\install.wim' {
            $iso = Build-TestMediaIso -WorkDir (Join-Path $workRoot 'nowim') -WithoutInstallWim

            { Invoke-TestOffline -Iso $iso } | Should-Throw -ExceptionMessage '*sources\install.wim*'
            (Get-DiskImage -ImagePath $iso).Attached | Should-BeFalse
            Test-Path -LiteralPath $mediaDir | Should-BeFalse
        }

        It '沒有系統管理員權限時阻擋' {
            Mock Test-WinBuildAdministrator { $false }

            { Invoke-TestOffline } | Should-Throw -ExceptionMessage '*系統管理員*'
            Test-Path -LiteralPath $mediaDir | Should-BeFalse
        }
    }
}
