BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\..\Runtime\WinBuild.Runtime.psm1') -Force
    $entry = Join-Path $PSScriptRoot 'PerUser.ps1'

    function Get-PersonalValue([string]$Path, [string]$Name) {
        $item = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop
        $item.PSObject.Properties[$Name].Value
    }

    function Get-PersonalDefaultValue([string]$Path) {
        $relative = $Path.Substring('HKCU:\'.Length)
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($relative)
        if (-not $key) { return $null }
        try { $key.GetValue('') } finally { $key.Dispose() }
    }
}

Describe 'Personalization PerUser 插件' -Tag Target {
    BeforeEach {
        $registryRoot = Join-Path 'HKCU:\Software\WinBuildPersonalizationTests' ([guid]::NewGuid().ToString('N'))
        New-Item -Path $registryRoot -Force | Out-Null
        Mock Write-WinBuildLog { }
    }

    AfterEach {
        Remove-Item -LiteralPath $registryRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It '寫入各項個人化值並可安全重跑' {
        $expected = @(
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'AppsUseLightTheme'; Value = 0 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Name = 'SystemUsesLightTheme'; Value = 0 }
            @{ Path = 'Control Panel\Desktop'; Name = 'Wallpaper'; Value = '' }
            @{ Path = 'Control Panel\Desktop'; Name = 'WallpaperStyle'; Value = '0' }
            @{ Path = 'Control Panel\Desktop'; Name = 'TileWallpaper'; Value = '0' }
            @{ Path = 'Control Panel\Colors'; Name = 'Background'; Value = '0 0 0' }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Search'; Name = 'SearchboxTaskbarMode'; Value = 0 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Search'; Name = 'SearchboxTaskbarModeCache'; Value = 1 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'ShowTaskViewButton'; Value = 0 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'TaskbarAl'; Value = 0 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'MMTaskbarMode'; Value = 2 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'HideFileExt'; Value = 0 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'Hidden'; Value = 1 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'LaunchTo'; Value = 1 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'SnapAssist'; Value = 0 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'EnableSnapAssistFlyout'; Value = 0 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'EnableSnapBar'; Value = 0 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'EnableTaskGroups'; Value = 0 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer'; Name = 'ShowFrequent'; Value = 0 }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer'; Name = 'ShowRecent'; Value = 0 }
            @{ Path = 'Control Panel\Mouse'; Name = 'MouseSpeed'; Value = '0' }
            @{ Path = 'Control Panel\Mouse'; Name = 'MouseThreshold1'; Value = '0' }
            @{ Path = 'Control Panel\Mouse'; Name = 'MouseThreshold2'; Value = '0' }
            @{ Path = 'Control Panel\Accessibility\StickyKeys'; Name = 'Flags'; Value = '506' }
            @{ Path = 'Control Panel\Accessibility\ToggleKeys'; Name = 'Flags'; Value = '58' }
            @{ Path = 'Control Panel\Accessibility\Keyboard Response'; Name = 'Flags'; Value = '122' }
            @{ Path = 'Control Panel\Keyboard'; Name = 'InitialKeyboardIndicators'; Value = '2' }
            @{ Path = 'Software\Microsoft\IME\15.0\IMETC'; Name = 'Default Input Mode'; Value = '0x00000001' }
            @{ Path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings\Zones\3'; Name = '1806'; Value = 0 }
        )

        & $entry -Context @{ RegistryRoot = $registryRoot; Plugin = 'Personalization' } | Out-Null

        foreach ($item in $expected) {
            Get-PersonalValue (Join-Path $registryRoot $item.Path) $item.Name | Should-Be $item.Value
        }
        $classicMenuKey = Join-Path $registryRoot 'SOFTWARE\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'
        Get-PersonalDefaultValue $classicMenuKey | Should-Be ''

        $before = @(
            foreach ($item in $expected) {
                Get-PersonalValue (Join-Path $registryRoot $item.Path) $item.Name
            }
        )
        & $entry -Context @{ RegistryRoot = $registryRoot; Plugin = 'Personalization' } | Out-Null
        $after = @(
            foreach ($item in $expected) {
                Get-PersonalValue (Join-Path $registryRoot $item.Path) $item.Name
            }
        )

        $after | Should-BeCollection $before
        Get-PersonalDefaultValue $classicMenuKey | Should-Be ''
    }
}
