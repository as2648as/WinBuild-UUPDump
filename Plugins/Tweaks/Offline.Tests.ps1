BeforeAll {
    $repo = Join-Path $PSScriptRoot '..\..'
    . (Join-Path $repo 'Core\Registry.ps1')
    . (Join-Path $repo 'Dev\TestMedia.ps1')

    # 從映像掛載資料夾讀取登錄值；機碼或值不存在回傳 $null。
    function Get-MountedValue([string]$Hive, [string]$KeyPath, [string]$ValueName) {
        Use-WinBuildRegistryHive -MountDir $mountDir -Hive $Hive -ScriptBlock {
            param($Root)
            (Get-ItemProperty -LiteralPath "$($Root[$Hive])\$KeyPath" -Name $ValueName -ErrorAction SilentlyContinue).$ValueName
        }
    }
}

Describe 'Tweaks 插件' {
    BeforeAll {
        $mountDir = Join-Path $TestDrive 'mount'
        $seed = Join-Path $TestDrive 'seed.hiv'
        Save-TestHive $seed
        foreach ($relative in $TestHiveFiles.Values) {
            $target = Join-Path $mountDir $relative
            New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
            Copy-Item -LiteralPath $seed -Destination $target
        }
        Use-WinBuildRegistryHive -MountDir $mountDir -Hive Software -ScriptBlock {
            param($Root)
            New-Item -Path "$($Root.Software)\Classes\AllFilesystemObjects\shellex\ContextMenuHandlers\SendTo" -Force | Out-Null
        }

        $data = Import-PowerShellDataFile -LiteralPath (Join-Path $PSScriptRoot 'Offline.psd1') -ErrorAction Stop
        Invoke-WinBuildRegistryData -MountDir $mountDir -Data $data
    }

    It '寫入三種登錄檔：<Hive> <KeyPath>' -ForEach @(
        @{ Hive = 'Software'; KeyPath = 'Policies\Microsoft\Windows\WindowsUpdate\AU'; ValueName = 'NoAutoUpdate'; Expected = 1 }
        @{ Hive = 'Software'; KeyPath = 'Classes\ms-gamebar'; ValueName = '(default)'; Expected = 'URL:ms-gamebar' }
        @{ Hive = 'System'; KeyPath = 'ControlSet001\Control\GraphicsDrivers'; ValueName = 'HwSchMode'; Expected = 2 }
        @{ Hive = 'DefaultUser'; KeyPath = 'System\GameConfigStore'; ValueName = 'GameDVR_Enabled'; Expected = 0 }
        @{ Hive = 'Software'; KeyPath = 'Policies\Microsoft\Dsh'; ValueName = 'AllowNewsAndInterests'; Expected = 0 }
    ) {
        Get-MountedValue $Hive $KeyPath $ValueName | Should-Be $Expected
    }

    It '移除右鍵選單「傳送至」' {
        Use-WinBuildRegistryHive -MountDir $mountDir -Hive Software -ScriptBlock {
            param($Root)
            Test-Path -LiteralPath "$($Root.Software)\Classes\AllFilesystemObjects\shellex\ContextMenuHandlers\SendTo"
        } | Should-BeFalse
    }
}
