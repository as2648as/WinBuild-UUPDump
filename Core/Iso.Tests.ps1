BeforeAll {
    . (Join-Path $PSScriptRoot 'Plugin.ps1')
    . (Join-Path $PSScriptRoot 'Pipeline.ps1')
    . (Join-Path $PSScriptRoot 'Runner.ps1')
    . (Join-Path $PSScriptRoot 'Registry.ps1')
    . (Join-Path $PSScriptRoot 'Deploy.ps1')
    . (Join-Path $PSScriptRoot 'Image.ps1')
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')
    . (Join-Path $PSScriptRoot '..\Dev\TestMedia.ps1')

    function Add-TestPlugin([string]$Name, [hashtable]$Files) {
        $dir = Join-Path $workRoot "Plugins\$Name"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        foreach ($file in $Files.Keys) {
            Set-Content -LiteralPath (Join-Path $dir $file) -Value $Files[$file] -Encoding UTF8
        }
    }

    function Invoke-TestBuild([string]$Iso = $isoPath, [string]$Pipeline) {
        $path = Join-Path $workRoot 'pipeline.psd1'
        Set-Content -LiteralPath $path -Value $Pipeline -Encoding UTF8
        $parsed = Get-WinBuildPipeline -Path $path -Plugin @(Find-WinBuildPlugin -Path (Join-Path $workRoot 'Plugins')) -WarningAction SilentlyContinue
        Invoke-WinBuild -IsoPath $Iso -Pipeline $parsed -Context @{} -WorkPath (Join-Path $workRoot 'Work') -OutputPath $outputDir
    }

    function Get-OutputIso {
        @(Get-ChildItem -LiteralPath $outputDir -Filter *.iso -File -ErrorAction SilentlyContinue)
    }
}

Describe 'Invoke-WinBuild' {
    BeforeAll {
        $script:isoPath = Build-TestMediaIso -WorkDir (Join-Path $TestDrive 'fixture') -EditionCount 1
        $script:isoHash = (Get-FileHash -LiteralPath $isoPath).Hash
    }

    BeforeEach {
        $workRoot = Join-Path $TestDrive "run-$([guid]::NewGuid().ToString('N'))"
        $outputDir = Join-Path $workRoot 'Output'
        # 工作資料夾以 ISO 檔名命名 (test.iso → test)。
        $buildDir = Join-Path $workRoot 'Work\Build\test'
        Add-TestPlugin 'Tweaks' @{ 'Offline.psd1' = "@{ registry = @(@{ hive = 'Software'; path = 'WinBuildTest'; values = @{ Applied = 1 } }) }" }
        Add-TestPlugin 'AddFile' @{ 'Iso.ps1' = 'param($Context) Set-Content -LiteralPath (Join-Path $Context.MediaDir "autounattend.xml") -Value "<unattend/>"' }
        Add-TestPlugin 'BrokenIso' @{ 'Iso.ps1' = 'param($Context) throw "封裝前壞掉"' }
        Add-TestPlugin 'DataIso' @{ 'Iso.psd1' = '@{}' }
    }

    AfterEach {
        Clear-TestMount $TestDrive
    }

    Context '成功' {
        It '產出可同時以 BIOS 與 UEFI 開機的 ISO，含 Iso 插件加入的檔案，並刪除工作資料夾' {
            $result = Invoke-TestBuild -Pipeline "@{ Offline = @('Tweaks'); Iso = @('AddFile') }"

            $result | Should-Be (Get-OutputIso)[0].FullName
            Split-Path $result -Leaf | Should-BeLikeString 'Win_*_*_*_*_??????????????.iso'
            Get-TestIsoBootPlatform $result | Should-BeCollection @(0, 0xEF)

            $volume = Mount-DiskImage -ImagePath $result -PassThru | Get-Volume
            $volume.FileSystemLabel | Should-Be 'WINBUILD_TEST'
            foreach ($file in 'setup.txt', 'autounattend.xml', 'sources\install.wim', 'efi\microsoft\boot\efisys.bin') {
                Test-Path -LiteralPath "$($volume.DriveLetter):\$file" | Should-BeTrue
            }

            Test-Path -LiteralPath $buildDir | Should-BeFalse -Because '建置成功後刪除工作資料夾'
            (Get-FileHash -LiteralPath $isoPath).Hash | Should-Be $isoHash
        }
    }

    Context '失敗' {
        It 'Iso 插件失敗：不產生 ISO，刪除工作資料夾，錯誤指出插件' {
            { Invoke-TestBuild -Pipeline "@{ Iso = @('BrokenIso') }" } | Should-Throw -ExceptionMessage "*'BrokenIso'*封裝前壞掉*"

            (Get-OutputIso).Count | Should-Be 0
            Test-Path -LiteralPath $buildDir | Should-BeFalse
        }

        It '工作資料夾缺少開機檔時指出缺哪個檔案' {
            $iso = Build-TestMediaIso -WorkDir (Join-Path $workRoot 'noboot') -EditionCount 1 -WithoutBootFiles

            { Invoke-TestBuild -Iso $iso -Pipeline '@{}' } | Should-Throw -ExceptionMessage '*開機檔*etfsboot.com*efisys.bin*'
            (Get-OutputIso).Count | Should-Be 0
            Test-Path -LiteralPath $buildDir | Should-BeFalse
        }

        It '找不到 oscdimg 時說明安裝方式，且不開始建置' {
            Mock Get-WinBuildKitsRoot { Join-Path $TestDrive 'no-kits' }

            { Invoke-TestBuild -Pipeline '@{}' } | Should-Throw -ExceptionMessage '*oscdimg*winget install --id Microsoft.WindowsADK*'
            Test-Path -LiteralPath $buildDir | Should-BeFalse
        }

        It 'Iso 時機不接受宣告式入口' {
            { Invoke-TestBuild -Pipeline "@{ Iso = @('DataIso') }" } | Should-Throw -ExceptionMessage "*'DataIso'*Iso.psd1*不接受資料入口*"
            (Get-OutputIso).Count | Should-Be 0
        }
    }
}
