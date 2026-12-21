BeforeAll {
    . (Join-Path $PSScriptRoot 'Plugin.ps1')
    . (Join-Path $PSScriptRoot 'Pipeline.ps1')
    . (Join-Path $PSScriptRoot 'Runner.ps1')
    . $PSCommandPath.Replace('.Tests.ps1', '.ps1')

    $script:hiveFiles = @{
        Software    = 'Windows\System32\config\SOFTWARE'
        System      = 'Windows\System32\config\SYSTEM'
        DefaultUser = 'Users\Default\NTUSER.DAT'
    }

    # 不經過受測程式，直接以 reg.exe 載入映像中的登錄檔，把根機碼交給 $Action 檢查。
    function Invoke-WithTestHive([string]$Hive, [scriptblock]$Action) {
        # 變數名稱避開呼叫端的 $Name/$Path：$Action 以動態範圍讀取它們。
        $verifyKey = 'WinBuildTestVerify'
        & reg.exe load "HKLM\$verifyKey" (Join-Path $mountDir $hiveFiles[$Hive]) | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "測試無法載入 $Hive" }
        $root = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($verifyKey, $true)
        try { & $Action $root }
        finally {
            $root.Dispose()
            [GC]::Collect()
            [GC]::WaitForPendingFinalizers()
            & reg.exe unload "HKLM\$verifyKey" | Out-Null
        }
    }

    function Get-TestValue([string]$Hive, [string]$Path, [string]$Name) {
        Invoke-WithTestHive $Hive {
            param($root)
            $key = $root.OpenSubKey($Path)
            if (-not $key) { return $null }
            try { [PSCustomObject]@{ Kind = $key.GetValueKind($Name).ToString(); Value = $key.GetValue($Name) } }
            finally { $key.Dispose() }
        }
    }

    function Test-TestKey([string]$Hive, [string]$Path) {
        Invoke-WithTestHive $Hive {
            param($root)
            $key = $root.OpenSubKey($Path)
            if ($key) { $key.Dispose(); $true } else { $false }
        }
    }

    function Add-TestKey([string]$Hive, [string]$Path) {
        Invoke-WithTestHive $Hive { param($root) $root.CreateSubKey($Path).Dispose() }
    }

    function Get-LoadedHiveName {
        @([Microsoft.Win32.Registry]::LocalMachine.GetSubKeyNames() | Where-Object { $_ -like 'WinBuild*' })
    }
}

Describe '離線登錄檔' {
    BeforeAll {
        # 產生一個空的登錄檔，每個測試複製到模擬的映像掛載資料夾。
        $script:seedHive = Join-Path $TestDrive 'seed.hiv'
        $seedKey = 'Software\WinBuildTestSeed'
        [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($seedKey).Dispose()
        & reg.exe save "HKCU\$seedKey" $seedHive /y | Out-Null
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($seedKey)
    }

    BeforeEach {
        $mountDir = Join-Path $TestDrive "mount-$([guid]::NewGuid().ToString('N'))"
        foreach ($relative in $hiveFiles.Values) {
            $target = Join-Path $mountDir $relative
            New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
            Copy-Item -LiteralPath $seedHive -Destination $target
        }
    }

    AfterEach {
        # 測試失敗時不讓殘留的登錄檔影響後續測試。
        if ($script:held) { $script:held.Dispose(); $script:held = $null }
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        foreach ($name in Get-LoadedHiveName) { & reg.exe unload "HKLM\$name" | Out-Null }
    }

    Context 'Invoke-WinBuildRegistryData 寫入' {
        It '寫入 DWORD、String、MultiString，型別與值正確' {
            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{
                registry = @(
                    @{ hive = 'Software'; path = 'Policies\Test'; values = @{ Number = 1; Negative = -1; Text = 'hello'; List = @('a', 'b') } }
                )
            }

            $number = Get-TestValue Software 'Policies\Test' 'Number'
            $number.Kind | Should-Be 'DWord'
            $number.Value | Should-Be 1
            (Get-TestValue Software 'Policies\Test' 'Negative').Value | Should-Be -1
            $text = Get-TestValue Software 'Policies\Test' 'Text'
            $text.Kind | Should-Be 'String'
            $text.Value | Should-Be 'hello'
            $list = Get-TestValue Software 'Policies\Test' 'List'
            $list.Kind | Should-Be 'MultiString'
            $list.Value | Should-BeCollection @('a', 'b')
        }

        It "'(default)' 寫入機碼預設值" {
            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{
                registry = @(@{ hive = 'Software'; path = 'Classes\x'; values = @{ '(default)' = 'URL:x' } })
            }

            (Get-TestValue Software 'Classes\x' '').Value | Should-Be 'URL:x'
        }

        It '三種登錄檔各自寫入對應的檔案' {
            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{
                registry = @(
                    @{ hive = 'Software'; path = 'T'; values = @{ Where = 'software' } }
                    @{ hive = 'System'; path = 'T'; values = @{ Where = 'system' } }
                    @{ hive = 'DefaultUser'; path = 'T'; values = @{ Where = 'user' } }
                )
            }

            (Get-TestValue Software 'T' 'Where').Value | Should-Be 'software'
            (Get-TestValue System 'T' 'Where').Value | Should-Be 'system'
            (Get-TestValue DefaultUser 'T' 'Where').Value | Should-Be 'user'
        }

        It '路徑不存在時自動建立整條路徑' {
            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{
                registry = @(@{ hive = 'Software'; path = 'A\B\C\D'; values = @{ V = 1 } })
            }

            (Get-TestValue Software 'A\B\C\D' 'V').Value | Should-Be 1
        }

        It '寫入既有機碼時保留其他值' {
            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{ registry = @(@{ hive = 'Software'; path = 'K'; values = @{ First = 1 } }) }
            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{ registry = @(@{ hive = 'Software'; path = 'K'; values = @{ Second = 2 } }) }

            (Get-TestValue Software 'K' 'First').Value | Should-Be 1
            (Get-TestValue Software 'K' 'Second').Value | Should-Be 2
        }

        It '完成後不殘留載入的登錄檔' {
            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{ registry = @(@{ hive = 'Software'; path = 'K'; values = @{ V = 1 } }) }

            @(Get-LoadedHiveName).Count | Should-Be 0
        }
    }

    Context 'Invoke-WinBuildRegistryData 刪除' {
        It 'remove 連同子機碼一起刪除' {
            Add-TestKey Software 'Classes\Target\Child'

            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{ remove = @(@{ hive = 'Software'; path = 'Classes\Target' }) }

            Test-TestKey Software 'Classes\Target' | Should-BeFalse
            Test-TestKey Software 'Classes' | Should-BeTrue
        }

        It '要刪除的機碼不存在時略過' {
            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{ remove = @(@{ hive = 'Software'; path = 'Nope' }) }

            @(Get-LoadedHiveName).Count | Should-Be 0
        }
    }

    Context '受保護的機碼' {
        BeforeEach {
            # 模擬映像中由 TrustedInstaller 擁有的機碼：擁有者與唯一的權限都是 SYSTEM。
            Invoke-WithTestHive Software {
                param($root)
                $key = $root.CreateSubKey('Protected\Inner')
                $key.Dispose()
                Enable-WinBuildPrivilege -Name 'SeRestorePrivilege', 'SeTakeOwnershipPrivilege'
                $key = $root.OpenSubKey('Protected', $true)
                $system = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-18')
                $acl = [System.Security.AccessControl.RegistrySecurity]::new()
                $acl.SetAccessRuleProtection($true, $false)
                $acl.AddAccessRule([System.Security.AccessControl.RegistryAccessRule]::new($system, 'FullControl', 'ContainerInherit', 'None', 'Allow'))
                $acl.SetOwner($system)
                $key.SetAccessControl($acl)
                $key.Dispose()
            }
        }

        It '取得擁有權與權限後寫入值、建立子機碼' {
            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{
                registry = @(
                    @{ hive = 'Software'; path = 'Protected'; values = @{ W = 2 } }
                    @{ hive = 'Software'; path = 'Protected\Child'; values = @{ V = 1 } }
                )
            }

            (Get-TestValue Software 'Protected' 'W').Value | Should-Be 2
            (Get-TestValue Software 'Protected\Child' 'V').Value | Should-Be 1
        }

        It '取得權限後刪除' {
            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{ remove = @(@{ hive = 'Software'; path = 'Protected' }) }

            Test-TestKey Software 'Protected' | Should-BeFalse
        }
    }

    Context '格式檢查' {
        It '一次列出所有問題，且一筆都不寫入' {
            $data = @{
                registry = @(
                    @{ hive = 'Software'; path = 'Valid'; values = @{ V = 1 } }
                    @{ hive = 'Bogus'; path = 'X'; values = @{ V = 1 } }
                    @{ hive = 'Software'; values = @{ V = 1 } }
                    @{ hive = 'Software'; path = 'X'; values = @{ Flag = $true } }
                    @{ hive = 'Software'; path = 'X'; values = @{ V = 1 }; typo = 1 }
                )
                remove = @(@{ path = 'X' })
                extra  = 1
            }

            $thrown = { Invoke-WinBuildRegistryData -MountDir $mountDir -Data $data } | Should-Throw

            $message = $thrown.Exception.Message
            $message | Should-BeLikeString '*有 6 個問題*'
            $message | Should-BeLikeString "*未知的欄位 'extra'*"
            $message | Should-BeLikeString "*registry 第 2 項：未知的登錄檔 'Bogus'*"
            $message | Should-BeLikeString '*registry 第 3 項：缺少 path*'
            $message | Should-BeLikeString "*registry 第 4 項：值 'Flag' 的型別 Boolean 不支援*"
            $message | Should-BeLikeString "*registry 第 5 項：未知的欄位 'typo'*"
            $message | Should-BeLikeString '*remove 第 1 項：缺少 hive*'
            Test-TestKey Software 'Valid' | Should-BeFalse
        }

        It '沒有任何項目時不載入登錄檔' {
            Mock Use-WinBuildRegistryHive {}

            Invoke-WinBuildRegistryData -MountDir $mountDir -Data @{}

            Should-NotInvoke Use-WinBuildRegistryHive
        }
    }

    Context 'Use-WinBuildRegistryHive' {
        It '程式區塊取得登錄檔路徑可直接寫入，結束後自動卸載' {
            Use-WinBuildRegistryHive -MountDir $mountDir -Hive Software, DefaultUser -ScriptBlock {
                param($Root)
                New-Item -Path "$($Root.Software)\Script" | Out-Null
                New-ItemProperty -Path "$($Root.Software)\Script" -Name V -Value 7 -PropertyType DWord | Out-Null
                New-Item -Path "$($Root.DefaultUser)\Script" | Out-Null
            }

            @(Get-LoadedHiveName).Count | Should-Be 0
            (Get-TestValue Software 'Script' 'V').Value | Should-Be 7
            Test-TestKey DefaultUser 'Script' | Should-BeTrue
        }

        It '程式區塊出錯時仍卸載並傳出錯誤' {
            { Use-WinBuildRegistryHive -MountDir $mountDir -Hive Software -ScriptBlock { throw '插件壞掉' } } |
                Should-Throw -ExceptionMessage '*插件壞掉*'

            @(Get-LoadedHiveName).Count | Should-Be 0
        }

        It '程式區塊留下未關閉的機碼仍能卸載' {
            Use-WinBuildRegistryHive -MountDir $mountDir -Hive Software -ScriptBlock {
                param($Root)
                $leaked = Get-Item -Path $Root.Software
                $null = $leaked
            }

            @(Get-LoadedHiveName).Count | Should-Be 0
        }

        It '登錄檔一直被佔用時報錯並說明殘留位置' {
            {
                Use-WinBuildRegistryHive -MountDir $mountDir -Hive Software -ScriptBlock {
                    param($Root)
                    $script:held = Get-Item -Path $Root.Software
                }
            } | Should-Throw -ExceptionMessage '*無法卸載*HKLM\WinBuild_SoftwareHive*'
        }

        It '找不到登錄檔檔案時說明路徑' {
            Remove-Item -LiteralPath (Join-Path $mountDir $hiveFiles.System)

            { Use-WinBuildRegistryHive -MountDir $mountDir -Hive System -ScriptBlock {} } |
                Should-Throw -ExceptionMessage '*找不到登錄檔*SYSTEM*'
        }

        It '沒有系統管理員權限時明確報錯' {
            Mock Test-WinBuildAdministrator { $false }

            { Use-WinBuildRegistryHive -MountDir $mountDir -Hive Software -ScriptBlock {} } |
                Should-Throw -ExceptionMessage '*系統管理員*'
            @(Get-LoadedHiveName).Count | Should-Be 0
        }
    }

    Context '透過執行器執行 Offline 時機' {
        It '插件的 Offline.psd1 寫入映像' {
            $plugin = Join-Path $TestDrive 'Plugins\Tweaks'
            New-Item -ItemType Directory -Force -Path $plugin | Out-Null
            Set-Content -LiteralPath (Join-Path $plugin 'Offline.psd1') -Encoding UTF8 -Value "@{
                registry = @(@{ hive = 'Software'; path = 'Policies\WU'; values = @{ NoAutoUpdate = 1 } })
            }"
            $pipelinePath = Join-Path $TestDrive 'pipeline.psd1'
            Set-Content -LiteralPath $pipelinePath -Encoding UTF8 -Value "@{ Offline = @('Tweaks') }"
            $pipeline = Get-WinBuildPipeline -Path $pipelinePath -Plugin @(Find-WinBuildPlugin -Path (Join-Path $TestDrive 'Plugins'))

            Invoke-WinBuildHook -Pipeline $pipeline -Hook Offline -Context @{ MountDir = $mountDir } -DataHandler {
                param($Data, $Context)
                Invoke-WinBuildRegistryData -MountDir $Context.MountDir -Data $Data
            }

            (Get-TestValue Software 'Policies\WU' 'NoAutoUpdate').Value | Should-Be 1
        }
    }
}
