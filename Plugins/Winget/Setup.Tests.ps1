# 驗證 Setup 時機在公用桌面放置可編輯的安裝清單與以系統管理員執行的捷徑。
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\..\Runtime\WinBuild.Runtime.psm1') -Force
    . (Join-Path $PSScriptRoot 'Winget.Helpers.ps1')
    $setupPath = Join-Path $PSScriptRoot 'Setup.ps1'

    function Test-ShortcutRunAsAdmin([string]$Path) {
        # .lnk 標頭 LinkFlags (位移 0x14) 的 RunAsUser 位元 0x2000。
        $bytes = [IO.File]::ReadAllBytes($Path)
        ([BitConverter]::ToUInt32($bytes, 0x14) -band 0x2000) -ne 0
    }
}

Describe 'Winget Setup 時機' -Tag Target {
    BeforeEach {
        $desktop = Join-Path $TestDrive "Desktop-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $desktop | Out-Null
        $listPath = Join-Path $desktop '安裝軟體清單.ps1'
        $shortcutPath = Join-Path $desktop '安裝軟體.lnk'
        $context = @{ PluginDir = $PSScriptRoot; Config = @{ Packages = @('Microsoft.PowerShell'); DesktopPackages = @('Git.Git', 'Microsoft.VisualStudioCode') } }
        Mock Get-WingetDesktopPath { $desktop }
        Mock Write-WinBuildLog {}
    }

    It '放置含預設套件的清單腳本，以及以系統管理員執行清單的捷徑' {
        & $setupPath -Context $context

        $text = Get-Content -LiteralPath $listPath -Raw -Encoding UTF8
        $text | Should-BeLikeString "*'Git.Git'*'Microsoft.VisualStudioCode'*"
        $text | Should-BeLikeString "*$(Join-Path $PSScriptRoot 'Install-DesktopPackage.ps1')*"
        [IO.File]::ReadAllBytes($listPath)[0..2] | Should-BeCollection @([byte]0xEF, [byte]0xBB, [byte]0xBF)

        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcutPath)
        $shortcut.TargetPath | Should-BeLikeString '*\WindowsPowerShell\v1.0\powershell.exe'
        $shortcut.Arguments | Should-BeLikeString "*-ExecutionPolicy Bypass -File `"$listPath`""
        Test-ShortcutRunAsAdmin $shortcutPath | Should-BeTrue
    }

    It '設定安裝根目錄與遊戲清單_清單腳本預設帶入這些值' {
        $context.Config.AppRoot = 'X:\Apps'
        $context.Config.GameRoot = 'X:\Games'
        $context.Config.Games = @('Valve.Steam')

        & $setupPath -Context $context

        Get-Content -LiteralPath $listPath -Raw -Encoding UTF8 |
            Should-BeLikeString "*`$AppRoot = 'X:\Apps'*`$GameRoot = 'X:\Games'*`$Games = @(*'Valve.Steam'*)*"
    }

    It '設定資料夾名稱_清單腳本預設帶入這些名稱' {
        $context.Config.FolderNames = @{ 'Git.Git' = 'Git' }

        & $setupPath -Context $context

        Get-Content -LiteralPath $listPath -Raw -Encoding UTF8 | Should-BeLikeString "*'Git.Git' = 'Git'*"
    }

    It '清單腳本已存在時保留使用者的修改' {
        Set-Content -LiteralPath $listPath -Value '# 使用者自訂' -Encoding UTF8

        & $setupPath -Context $context

        Get-Content -LiteralPath $listPath -Raw -Encoding UTF8 | Should-BeLikeString '*使用者自訂*'
        Test-Path -LiteralPath $shortcutPath | Should-BeTrue
    }

    It '沒有設定桌面套件時不放置任何檔案' {
        $context.Config.DesktopPackages = @()

        & $setupPath -Context $context

        @(Get-ChildItem -LiteralPath $desktop).Count | Should-Be 0
    }
}
