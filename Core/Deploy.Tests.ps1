BeforeAll {
    foreach ($file in 'Plugin', 'Pipeline', 'Runner', 'Registry') { . (Join-Path $PSScriptRoot "$file.ps1") }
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
}

Describe 'Install-WinBuildRuntime' {
    BeforeEach {
        $workRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $mountDir = Join-Path $workRoot 'mount'
        $seed = Join-Path $TestDrive 'seed.hiv'
        if (-not (Test-Path -LiteralPath $seed)) { Save-TestHive $seed }
        foreach ($relative in $TestHiveFiles.Values) {
            $target = Join-Path $mountDir $relative
            New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
            Copy-Item -LiteralPath $seed -Destination $target
        }
        $runtimeDir = Join-Path $mountDir 'ProgramData\WinBuild'
        $setupComplete = Join-Path $mountDir 'Windows\Setup\Scripts\SetupComplete.cmd'

        Add-TestPlugin 'Tweaks' @{ 'Offline.psd1' = '@{}' }
        Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = 'param($Context)'; 'config.psd1' = "@{ server = 'kms.example.invalid' }"; 'config.sample.psd1' = "@{ server = '' }"; 'FirstLogon.Tests.ps1' = '' }
        Add-TestPlugin 'Keyboard' @{ 'Offline.ps1' = 'param($Context)'; 'PerUser.ps1' = 'param($Context)'; 'helper.ps1' = '' }
        Add-TestPlugin 'Drivers' @{ 'Setup.ps1' = 'param($Context)' }
    }

    It '部署執行期、核心與目標機時機用到的插件，排除建置端入口與測試' {
        $pipeline = Get-TestPipeline "@{ Offline = @('Tweaks', 'Keyboard'); Setup = @('Drivers'); FirstLogon = @('Kms', 'reboot'); PerUser = @('Keyboard') }"

        Install-WinBuildRuntime -MountDir $mountDir -Pipeline $pipeline

        foreach ($file in 'Runtime\WinBuild.Runtime.psm1', 'Runtime\Invoke-WinBuildFirstLogon.ps1', 'Core\Runner.ps1', 'Core\Pipeline.ps1', 'Core\Plugin.ps1',
            'Plugins\Kms\FirstLogon.ps1', 'Plugins\Kms\config.psd1', 'Plugins\Keyboard\PerUser.ps1', 'Plugins\Keyboard\helper.ps1', 'Plugins\Drivers\Setup.ps1') {
            Test-Path -LiteralPath (Join-Path $runtimeDir $file) | Should-BeTrue -Because $file
        }
        foreach ($file in 'Plugins\Tweaks', 'Plugins\Keyboard\Offline.ps1', 'Plugins\Kms\FirstLogon.Tests.ps1', 'Plugins\Kms\config.sample.psd1', 'Runtime\WinBuild.Runtime.Tests.ps1', 'Core\Image.ps1') {
            Test-Path -LiteralPath (Join-Path $runtimeDir $file) | Should-BeFalse -Because $file
        }
    }

    It '目標機流程檔只含目標機時機，且可在部署的插件上通過檢查' {
        $pipeline = Get-TestPipeline "@{ Offline = @('Tweaks', 'Keyboard'); Setup = @('Drivers'); FirstLogon = @('Kms', 'reboot'); PerUser = @('Keyboard') }"

        Install-WinBuildRuntime -MountDir $mountDir -Pipeline $pipeline

        $warnings = $null
        $deployed = Get-WinBuildPipeline -Path (Join-Path $runtimeDir 'pipeline.psd1') -Plugin @(Find-WinBuildPlugin -Path (Join-Path $runtimeDir 'Plugins')) -WarningVariable warnings -WarningAction SilentlyContinue
        @($deployed['FirstLogon'].Name) | Should-BeCollection @('Kms', 'reboot')
        @($deployed['Setup'].Name) | Should-BeCollection @('Drivers')
        @($deployed['Offline']).Count | Should-Be 0
        @($warnings).Count | Should-Be 0
        [System.IO.File]::ReadAllBytes((Join-Path $runtimeDir 'pipeline.psd1'))[0..2] | Should-BeCollection @(0xEF, 0xBB, 0xBF)
    }

    It 'SetupComplete.cmd 只有一行呼叫 Setup 執行器，UTF-8 無 BOM、CRLF' {
        $pipeline = Get-TestPipeline "@{ FirstLogon = @('Kms') }"

        Install-WinBuildRuntime -MountDir $mountDir -Pipeline $pipeline

        $bytes = [System.IO.File]::ReadAllBytes($setupComplete)
        $bytes[0] | Should-NotBe 0xEF
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        $text | Should-Be "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"%ProgramData%\WinBuild\Runtime\Invoke-WinBuildSetup.ps1`"`r`n"
    }

    It '映像已有 SetupComplete.cmd 時保留原內容並附加' {
        New-Item -ItemType Directory -Force -Path (Split-Path $setupComplete -Parent) | Out-Null
        [System.IO.File]::WriteAllText($setupComplete, "echo oem`r`n")
        $pipeline = Get-TestPipeline "@{ FirstLogon = @('Kms') }"

        Install-WinBuildRuntime -MountDir $mountDir -Pipeline $pipeline

        $lines = @(Get-Content -LiteralPath $setupComplete)
        $lines[0] | Should-Be 'echo oem'
        $lines[1] | Should-BeLikeString '*Invoke-WinBuildSetup.ps1*'
    }

    It '有 PerUser 步驟時註冊 Active Setup，並讓使用者可寫入記錄與狀態' {
        $pipeline = Get-TestPipeline "@{ PerUser = @('Keyboard') }"

        Install-WinBuildRuntime -MountDir $mountDir -Pipeline $pipeline

        $stub = Use-WinBuildRegistryHive -MountDir $mountDir -Hive Software -ScriptBlock {
            param($Root)
            Get-ItemProperty -LiteralPath "$($Root.Software)\Microsoft\Active Setup\Installed Components\$(Get-WinBuildActiveSetupId)"
        }
        $stub.StubPath | Should-BeLikeString '*powershell.exe*C:\ProgramData\WinBuild\Runtime\Invoke-WinBuildPerUser.ps1*'
        $stub.Version | Should-Be '1,0,0,0'
        Test-Path -LiteralPath $setupComplete | Should-BeFalse -Because '沒有 Setup 或 FirstLogon 步驟'

        foreach ($dir in 'Logs', 'State') {
            $rules = (Get-Acl -LiteralPath (Join-Path $runtimeDir $dir)).Access |
                Where-Object { $_.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value -eq 'S-1-5-32-545' }
            ($rules.FileSystemRights -join ',') | Should-BeLikeString '*Modify*' -Because $dir
        }
    }

    It '沒有目標機步驟時不部署' {
        $pipeline = Get-TestPipeline "@{ Offline = @('Tweaks') }"

        Install-WinBuildRuntime -MountDir $mountDir -Pipeline $pipeline

        Test-Path -LiteralPath $runtimeDir | Should-BeFalse
        Test-Path -LiteralPath $setupComplete | Should-BeFalse
    }
}
