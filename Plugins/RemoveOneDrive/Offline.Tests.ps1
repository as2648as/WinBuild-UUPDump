BeforeAll {
    $repo = Join-Path $PSScriptRoot '..\..'
    . (Join-Path $repo 'Core\Registry.ps1')
    . (Join-Path $repo 'Dev\TestMedia.ps1')
}

Describe 'RemoveOneDrive 插件' {
    BeforeEach {
        $mountDir = Join-Path $TestDrive "mount-$([guid]::NewGuid().ToString('N'))"
        $seed = Join-Path $TestDrive 'seed.hiv'
        if (-not (Test-Path -LiteralPath $seed)) { Save-TestHive $seed }
        foreach ($relative in $TestHiveFiles.Values) {
            $target = Join-Path $mountDir $relative
            New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
            Copy-Item -LiteralPath $seed -Destination $target
        }
        $setups = foreach ($folder in 'System32', 'SysWOW64') {
            $path = Join-Path $mountDir "Windows\$folder\OneDriveSetup.exe"
            New-Item -ItemType Directory -Force -Path (Split-Path $path -Parent) | Out-Null
            Set-Content -LiteralPath $path -Value 'setup'
            $path
        }
    }

    It '刪除兩個 OneDriveSetup.exe 並寫入封鎖原則' {
        & (Join-Path $PSScriptRoot 'Offline.ps1') -Context @{ MountDir = $mountDir } | Out-Null

        foreach ($path in $setups) { Test-Path -LiteralPath $path | Should-BeFalse }
        Use-WinBuildRegistryHive -MountDir $mountDir -Hive Software -ScriptBlock {
            param($Root)
            (Get-ItemProperty -LiteralPath "$($Root.Software)\Policies\Microsoft\Windows\OneDrive").DisableFileSyncNGSC
        } | Should-Be 1
    }

    It '檔案權限不允許刪除時取得擁有權後刪除' {
        # 模擬映像中由 TrustedInstaller 擁有的檔案：移除繼承，只允許 SYSTEM。
        $acl = Get-Acl -LiteralPath $setups[0]
        $acl.SetAccessRuleProtection($true, $false)
        $acl.Access | ForEach-Object { $null = $acl.RemoveAccessRule($_) }
        $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new('SYSTEM', 'FullControl', 'Allow'))
        Set-Acl -LiteralPath $setups[0] -AclObject $acl

        & (Join-Path $PSScriptRoot 'Offline.ps1') -Context @{ MountDir = $mountDir } | Out-Null

        Test-Path -LiteralPath $setups[0] | Should-BeFalse
    }

    It '映像中沒有 OneDriveSetup.exe 時略過' {
        foreach ($path in $setups) { Remove-Item -LiteralPath $path }

        @(& (Join-Path $PSScriptRoot 'Offline.ps1') -Context @{ MountDir = $mountDir }).Count | Should-Be 0
    }
}
