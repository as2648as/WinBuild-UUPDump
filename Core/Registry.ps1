#Requires -Version 7.4
# 離線修改掛載映像中的登錄檔：以 reg.exe 載入到 HKLM\WinBuild_<名稱>Hive，修改後卸載。需要系統管理員權限。

# 可修改的登錄檔 → 相對於映像掛載資料夾的檔案路徑。
function Get-WinBuildRegistryHive {
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param()

    [ordered]@{
        Software    = 'Windows\System32\config\SOFTWARE'
        System      = 'Windows\System32\config\SYSTEM'
        DefaultUser = 'Users\Default\NTUSER.DAT'
    }
}

function Test-WinBuildAdministrator {
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# 登錄檔載入在 HKLM 下的機碼名稱。名稱不以 Software 結尾：新版 Windows (UCPD) 會擋 *Software\Policies\Microsoft\Dsh 的 AllowNewsAndInterests 寫入。
function Get-WinBuildRegistryMountKey([string]$Hive) {
    "WinBuild_${Hive}Hive"
}

# 卸載登錄檔。仍有未關閉的機碼控制代碼時會失敗：先回收已不使用的物件釋放控制代碼，再重試。
function Dismount-WinBuildRegistryKey {
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][string]$Key)

    for ($attempt = 1; $attempt -le 5; $attempt++) {
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        & reg.exe unload "HKLM\$Key" 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

<#
.SYNOPSIS
    載入映像中的登錄檔，執行程式區塊，結束後一定卸載。
.DESCRIPTION
    程式區塊以 `param($Root)` 接收「登錄檔名稱 → PowerShell 登錄檔路徑」，
    例如 $Root.Software 為 Registry::HKEY_LOCAL_MACHINE\WinBuild_SoftwareHive，可直接用於 New-Item、New-ItemProperty 等。
    程式區塊出錯時仍會卸載，再傳出原本的錯誤。
#>
function Use-WinBuildRegistryHive {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$MountDir,
        [Parameter(Mandatory)][ValidateSet('Software', 'System', 'DefaultUser')][string[]]$Hive,
        [Parameter(Mandatory)][scriptblock]$ScriptBlock
    )

    if (-not (Test-WinBuildAdministrator)) {
        throw '修改映像的登錄檔需要以系統管理員身分執行'
    }

    $hiveFiles = Get-WinBuildRegistryHive
    $loaded = [System.Collections.Generic.List[string]]::new()
    $failure = $null
    $stuck = @()
    try {
        $root = @{}
        foreach ($name in $Hive | Select-Object -Unique) {
            $file = Join-Path $MountDir $hiveFiles[$name]
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
                throw "找不到登錄檔 $file"
            }
            $key = Get-WinBuildRegistryMountKey $name
            $output = & reg.exe load "HKLM\$key" $file 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "無法載入登錄檔 ${file}：$($output -join ' ')"
            }
            $loaded.Add($key)
            $root[$name] = "Registry::HKEY_LOCAL_MACHINE\$key"
        }
        & $ScriptBlock $root
    }
    catch {
        $failure = $_
    }
    finally {
        $stuck = @(foreach ($key in $loaded) { if (-not (Dismount-WinBuildRegistryKey $key)) { "HKLM\$key" } })
    }

    if ($stuck.Count -gt 0) {
        $message = "登錄檔無法卸載，仍掛在 $($stuck -join '、')；關閉使用這些機碼的程式後，以 reg.exe unload <位置> 卸載"
        if ($failure) { $message = "$($failure.Exception.Message)$([Environment]::NewLine)另外，$message" }
        throw $message
    }
    if ($failure) { throw $failure }
}

# 依 PowerShell 值決定登錄檔型別：整數 → DWord、字串 → String、字串陣列 → MultiString；其他回傳 $null。
function Get-WinBuildRegistryValueKind($Value) {
    if ($Value -is [int]) { return [Microsoft.Win32.RegistryValueKind]::DWord }
    if ($Value -is [string]) { return [Microsoft.Win32.RegistryValueKind]::String }
    if ($Value -is [array] -and @($Value | Where-Object { $_ -isnot [string] }).Count -eq 0) {
        return [Microsoft.Win32.RegistryValueKind]::MultiString
    }
    return $null
}

if (-not ('WinBuildPrivilege' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;

public static class WinBuildPrivilege {
    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct TokenPrivileges { public int Count; public long Luid; public int Attributes; }

    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool OpenProcessToken(IntPtr process, int access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool LookupPrivilegeValue(string system, string name, out long luid);
    [DllImport("advapi32.dll", SetLastError = true)]
    static extern bool AdjustTokenPrivileges(IntPtr token, bool disableAll, ref TokenPrivileges state, int length, IntPtr previous, IntPtr returnLength);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);

    public static void Enable(string name) {
        IntPtr token;
        if (!OpenProcessToken(Process.GetCurrentProcess().Handle, 0x28, out token)) throw new Win32Exception();
        try {
            var state = new TokenPrivileges { Count = 1, Attributes = 2 };
            if (!LookupPrivilegeValue(null, name, out state.Luid)) throw new Win32Exception();
            if (!AdjustTokenPrivileges(token, false, ref state, 0, IntPtr.Zero, IntPtr.Zero)) throw new Win32Exception();
            if (Marshal.GetLastWin32Error() != 0) throw new Win32Exception();
        }
        finally { CloseHandle(token); }
    }
}
'@
}

# 啟用目前處理程序的權限 (例如 SeTakeOwnershipPrivilege)；系統管理員擁有但預設停用。
function Enable-WinBuildPrivilege {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string[]]$Name)

    foreach ($privilege in $Name) { [WinBuildPrivilege]::Enable($privilege) }
}

function Test-WinBuildAccessDenied([System.Management.Automation.ErrorRecord]$ErrorRecord) {
    for ($exception = $ErrorRecord.Exception; $exception; $exception = $exception.InnerException) {
        if ($exception -is [System.UnauthorizedAccessException] -or $exception -is [System.Security.SecurityException]) { return $true }
    }
    return $false
}

<#
.SYNOPSIS
    取得 HKLM 下受保護機碼的存取權限：擁有者改為 Administrators，並授予 Administrators 可繼承的完全控制。
.DESCRIPTION
    映像中部分機碼只允許 TrustedInstaller 或 SYSTEM 寫入；這是登錄檔檔案裡的權限設定，離線掛載後以系統管理員執行仍會被拒。
    機碼不存在時改為處理路徑上最近一個已存在的上層機碼，讓之後建立的子機碼繼承權限。
#>
function Grant-WinBuildRegistryKeyAccess {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$KeyPath)

    $machine = [Microsoft.Win32.Registry]::LocalMachine
    $target = $KeyPath
    while ($target.Contains('\')) {
        try {
            $probe = $machine.OpenSubKey($target)
            if ($probe) { $probe.Dispose(); break }
        }
        catch {
            break
        }
        $target = $target.Substring(0, $target.LastIndexOf('\'))
    }

    Write-Host "取得受保護機碼的存取權限：HKLM\$target" -ForegroundColor DarkGray
    Enable-WinBuildPrivilege -Name 'SeTakeOwnershipPrivilege', 'SeRestorePrivilege'
    $admins = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
    $check = [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree
    $key = $machine.OpenSubKey($target, $check, [System.Security.AccessControl.RegistryRights]::TakeOwnership)
    try {
        $acl = [System.Security.AccessControl.RegistrySecurity]::new()
        $acl.SetOwner($admins)
        $key.SetAccessControl($acl)
    }
    finally { $key.Dispose() }

    $key = $machine.OpenSubKey($target, $check, [System.Security.AccessControl.RegistryRights]'ChangePermissions, ReadPermissions')
    try {
        $acl = $key.GetAccessControl()
        $acl.AddAccessRule([System.Security.AccessControl.RegistryAccessRule]::new($admins, 'FullControl', 'ContainerInherit', 'None', 'Allow'))
        $key.SetAccessControl($acl)
    }
    finally { $key.Dispose() }
}

# 執行登錄檔操作；存取被拒時取得該機碼的權限後重試一次。
function Invoke-WinBuildRegistryAction([string]$KeyPath, [scriptblock]$Action) {
    try {
        & $Action
    }
    catch {
        if (-not (Test-WinBuildAccessDenied $_)) { throw }
        Grant-WinBuildRegistryKeyAccess -KeyPath $KeyPath
        & $Action
    }
}

<#
.SYNOPSIS
    把宣告式的登錄檔設定寫入映像。
.DESCRIPTION
    $Data 格式：
        registry = @( @{ hive = 'Software'; path = '機碼路徑'; values = @{ 名稱 = 值 } } )
        remove   = @( @{ hive = 'Software'; path = '機碼路徑' } )
    hive 為 Software、System、DefaultUser。值名稱 '(default)' 代表機碼預設值。
    先檢查全部項目，有問題一次列出且不寫入任何項目；之後先執行 remove (連同子機碼刪除，不存在則略過)，再寫入 registry。
#>
function Invoke-WinBuildRegistryData {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$MountDir,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Data
    )

    $hiveNames = @((Get-WinBuildRegistryHive).Keys)
    $fields = [ordered]@{ registry = @('hive', 'path', 'values'); remove = @('hive', 'path') }
    $problems = [System.Collections.Generic.List[string]]::new()
    $plannedWrites = [System.Collections.Generic.List[object]]::new()
    $plannedRemoves = [System.Collections.Generic.List[string]]::new()
    $neededHives = [System.Collections.Generic.HashSet[string]]::new()

    foreach ($key in $Data.Keys | Where-Object { $fields.Keys -notcontains $_ } | Sort-Object) {
        $problems.Add("未知的欄位 '$key'，可用的欄位：$($fields.Keys -join '、')")
    }

    foreach ($section in $fields.Keys) {
        $items = if ($Data.Contains($section)) { @($Data[$section]) } else { @() }
        $index = 0
        foreach ($item in $items) {
            $index++
            $where = "$section 第 $index 項"
            if ($item -isnot [System.Collections.IDictionary]) {
                $problems.Add("${where}：必須是 @{ $($fields[$section] -join '; ') }")
                continue
            }
            $before = $problems.Count

            foreach ($field in $item.Keys | Where-Object { $fields[$section] -notcontains $_ } | Sort-Object) {
                $problems.Add("${where}：未知的欄位 '$field'，可用的欄位：$($fields[$section] -join '、')")
            }
            $hive = $hiveNames | Where-Object { $_ -eq $item['hive'] }
            if (-not $item.Contains('hive')) {
                $problems.Add("${where}：缺少 hive")
            }
            elseif (-not $hive) {
                $problems.Add("${where}：未知的登錄檔 '$($item['hive'])'，可用的登錄檔：$($hiveNames -join '、')")
            }
            if ($item['path'] -isnot [string] -or [string]::IsNullOrWhiteSpace($item['path'])) {
                $problems.Add("${where}：缺少 path")
            }

            $values = @()
            if ($section -eq 'registry') {
                if ($item['values'] -isnot [System.Collections.IDictionary]) {
                    $problems.Add("${where}：values 必須是 @{ 名稱 = 值 }")
                }
                else {
                    $values = foreach ($name in $item['values'].Keys) {
                        $value = $item['values'][$name]
                        $kind = Get-WinBuildRegistryValueKind $value
                        if ($null -eq $kind) {
                            $type = if ($null -eq $value) { 'null' } else { $value.GetType().Name }
                            $problems.Add("${where}：值 '$name' 的型別 $type 不支援 (整數 → DWORD、字串 → String、字串陣列 → MultiString)")
                            continue
                        }
                        if ($kind -eq [Microsoft.Win32.RegistryValueKind]::MultiString) { $value = [string[]]$value }
                        [PSCustomObject]@{ Name = ($name -eq '(default)') ? '' : $name; Value = $value; Kind = $kind }
                    }
                }
            }

            if ($problems.Count -gt $before) { continue }
            $null = $neededHives.Add($hive)
            $keyPath = "$(Get-WinBuildRegistryMountKey $hive)\$($item['path'].Trim('\'))"
            if ($section -eq 'remove') { $plannedRemoves.Add($keyPath) }
            else { $plannedWrites.Add([PSCustomObject]@{ Key = $keyPath; Values = @($values) }) }
        }
    }

    if ($problems.Count -gt 0) {
        $lines = $problems | ForEach-Object { "  - $_" }
        throw (@("登錄檔設定有 $($problems.Count) 個問題：") + $lines) -join [Environment]::NewLine
    }
    if ($neededHives.Count -eq 0) { return }

    Use-WinBuildRegistryHive -MountDir $MountDir -Hive @($neededHives) -ScriptBlock {
        $machine = [Microsoft.Win32.Registry]::LocalMachine
        foreach ($keyPath in $plannedRemoves) {
            # 無法開啟的機碼會被 DeleteSubKeyTree 當成不存在而略過；先以可寫入方式開啟，存取被拒才會擲出。
            Invoke-WinBuildRegistryAction $keyPath {
                $existing = $machine.OpenSubKey($keyPath, $true)
                if ($existing) {
                    $existing.Dispose()
                    $machine.DeleteSubKeyTree($keyPath, $false)
                }
            }
        }
        foreach ($write in $plannedWrites) {
            Invoke-WinBuildRegistryAction $write.Key {
                $key = $machine.CreateSubKey($write.Key, $true)
                try {
                    foreach ($entry in $write.Values) { $key.SetValue($entry.Name, $entry.Value, $entry.Kind) }
                }
                finally {
                    $key.Dispose()
                }
            }
        }
    }
}
