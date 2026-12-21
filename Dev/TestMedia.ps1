#Requires -Version 7.4
# 測試用的小型 Windows 安裝媒體：install.wim 內含帶版本資訊的登錄檔、ntoskrnl.exe 與標記檔，以 Windows 內建 IMAPI2 包成 ISO。

# 映像中的登錄檔位置，與 Get-WinBuildRegistryHive 相同。
$script:TestHiveFiles = @{
    Software    = 'Windows\System32\config\SOFTWARE'
    System      = 'Windows\System32\config\SYSTEM'
    DefaultUser = 'Users\Default\NTUSER.DAT'
}

# 產生登錄檔：在 HKCU 建立暫時機碼 (含 $Keys 的「子機碼 → @{ 值名稱 = 值 }」) 並存成檔案；不帶 $Keys 時為空的登錄檔。
function Save-TestHive([string]$Path, [hashtable]$Keys = @{}) {
    $seedKey = 'Software\WinBuildTestSeed'
    $hkcu = [Microsoft.Win32.Registry]::CurrentUser
    $hkcu.CreateSubKey($seedKey).Dispose()
    try {
        foreach ($subKey in $Keys.Keys) {
            $key = $hkcu.CreateSubKey("$seedKey\$subKey")
            try { foreach ($value in $Keys[$subKey].GetEnumerator()) { $key.SetValue($value.Key, $value.Value) } }
            finally { $key.Dispose() }
        }
        & reg.exe save "HKCU\$seedKey" $Path /y | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "無法產生測試登錄檔 $Path" }
    }
    finally {
        $hkcu.DeleteSubKeyTree($seedKey, $false)
    }
}

# 測試映像的版本資訊：DISM 擷取與提交時由這些登錄值與 ntoskrnl.exe 產生 install.wim 的 Edition、Version、Languages。
$script:TestImageVersionKeys = @{
    Software = @{
        'Microsoft\Windows NT\CurrentVersion' = @{
            EditionID = 'Enterprise'; InstallationType = 'Client'; ProductName = 'Windows 10 Enterprise'
            CurrentBuild = '26300'; CurrentBuildNumber = '26300'; CurrentMajorVersionNumber = 10; CurrentMinorVersionNumber = 0; UBR = 10253
        }
    }
    System   = @{
        'Select'                                      = @{ Current = 1; Default = 1; LastKnownGood = 1; Failed = 0 }
        'ControlSet001\Control\ProductOptions'        = @{ ProductType = 'WinNT' }
        'ControlSet001\Control\Nls\Language'          = @{ Default = '0404'; InstallLanguage = '0404' }
        'ControlSet001\Control\MUI\UILanguages\zh-TW' = @{ LCID = 1028; Type = 145 }
    }
}

# 以 IMAPI2 把資料夾包成 UDF 格式的 ISO (不可開機，足以讓 Mount-DiskImage 掛載)。
function Build-TestIso([string]$SourceDir, [string]$Path) {
    if (-not ('WinBuildTest.IsoWriter' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.IO;
using System.Runtime.InteropServices.ComTypes;
namespace WinBuildTest {
    public static class IsoWriter {
        public static void Write(object stream, string path, int blockSize, int totalBlocks) {
            var source = (IStream)stream;
            var buffer = new byte[blockSize];
            using (var output = File.Create(path)) {
                for (int i = 0; i < totalBlocks; i++) {
                    source.Read(buffer, blockSize, IntPtr.Zero);
                    output.Write(buffer, 0, blockSize);
                }
            }
        }
    }
}
"@
    }
    $image = New-Object -ComObject IMAPI2FS.MsftFileSystemImage
    $image.FileSystemsToCreate = 4
    $image.VolumeName = 'WINBUILD_TEST'
    $image.Root.AddTree($SourceDir, $false)
    $result = $image.CreateResultImage()
    [WinBuildTest.IsoWriter]::Write($result.ImageStream, $Path, $result.BlockSize, $result.TotalBlocks)
}

<#
.SYNOPSIS
    在 $WorkDir 建立測試媒體 ISO，回傳路徑。
.DESCRIPTION
    install.wim 有 $EditionCount 個版本，名稱為 Edition A、Edition B…；每個版本都含三個登錄檔、ntoskrnl.exe 與 marker.txt，
    版本資訊為 Enterprise、10.0.26300.10253、zh-TW (以 dism.exe 擷取，Dism cmdlet 擷取會遺失這些資訊)。
    媒體含假的開機檔 boot\etfsboot.com 與 efi\microsoft\boot\efisys.bin (內容為零，足以封裝，不能真的開機)。
    -WithoutInstallWim 產生沒有 sources\install.wim 的 ISO；-WithoutBootFiles 不放開機檔。
#>
function Build-TestMediaIso([string]$WorkDir, [int]$EditionCount = 2, [switch]$WithoutInstallWim, [switch]$WithoutBootFiles) {
    $captureDir = Join-Path $WorkDir 'capture'
    $mediaDir = Join-Path $WorkDir 'media'
    $isoPath = Join-Path $WorkDir 'test.iso'
    New-Item -ItemType Directory -Force -Path (Join-Path $mediaDir 'sources') | Out-Null
    Set-Content -LiteralPath (Join-Path $mediaDir 'setup.txt') -Value 'setup'
    if (-not $WithoutBootFiles) {
        foreach ($boot in @{ 'boot\etfsboot.com' = 4096; 'efi\microsoft\boot\efisys.bin' = 1474560 }.GetEnumerator()) {
            $target = Join-Path $mediaDir $boot.Key
            New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
            [System.IO.File]::WriteAllBytes($target, [byte[]]::new($boot.Value))
        }
    }

    if (-not $WithoutInstallWim) {
        $seed = Join-Path $WorkDir 'seed.hiv'
        Save-TestHive $seed
        foreach ($hive in $TestHiveFiles.Keys) {
            $target = Join-Path $captureDir $TestHiveFiles[$hive]
            New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
            if ($TestImageVersionKeys.Contains($hive)) { Save-TestHive $target $TestImageVersionKeys[$hive] }
            else { Copy-Item -LiteralPath $seed -Destination $target }
        }
        Copy-Item -LiteralPath "$env:SystemRoot\System32\ntoskrnl.exe" -Destination (Join-Path $captureDir 'Windows\System32\ntoskrnl.exe')
        Set-Content -LiteralPath (Join-Path $captureDir 'marker.txt') -Value 'original'

        $wim = Join-Path $mediaDir 'sources\install.wim'
        for ($i = 0; $i -lt $EditionCount; $i++) {
            $action = ($i -eq 0) ? '/Capture-Image' : '/Append-Image'
            $output = & "$env:SystemRoot\System32\dism.exe" /English $action "/ImageFile:$wim" "/CaptureDir:$captureDir" "/Name:Edition $([char](65 + $i))" 2>&1
            if ($LASTEXITCODE -ne 0) { throw "無法擷取測試映像：$($output -join ' ')" }
        }
    }

    Build-TestIso -SourceDir $mediaDir -Path $isoPath
    return $isoPath
}

# 把 WIM 的某個版本展開到資料夾，供檢查內容 (不需掛載)。
function Expand-TestImage([string]$WimPath, [int]$Index, [string]$Destination) {
    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    Expand-WindowsImage -ImagePath $WimPath -Index $Index -ApplyPath $Destination | Out-Null
}

# 讀取展開後映像中的登錄值；機碼或值不存在回傳 $null。
function Get-TestImageValue([string]$ImageDir, [string]$Hive, [string]$KeyPath, [string]$ValueName) {
    $verifyKey = 'WinBuildTestVerify'
    & reg.exe load "HKLM\$verifyKey" (Join-Path $ImageDir $TestHiveFiles[$Hive]) | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "測試無法載入 $Hive" }
    try {
        $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey("$verifyKey\$KeyPath")
        if (-not $key) { return $null }
        try { $key.GetValue($ValueName) } finally { $key.Dispose() }
    }
    finally {
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        & reg.exe unload "HKLM\$verifyKey" | Out-Null
    }
}

# 讀取 ISO 的 El Torito 開機目錄，回傳各開機項目的平台代碼 (0 = BIOS、0xEF = UEFI)。
function Get-TestIsoBootPlatform([string]$Path) {
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $sector = [byte[]]::new(2048)
        $stream.Position = 17 * 2048
        $null = $stream.Read($sector, 0, 2048)
        $system = [System.Text.Encoding]::ASCII.GetString($sector, 7, 23)
        if ($system -ne 'EL TORITO SPECIFICATION') { return @() }

        $stream.Position = [long][BitConverter]::ToUInt32($sector, 0x47) * 2048
        $null = $stream.Read($sector, 0, 2048)
        # 第 1 筆為驗證項目 (含預設平台)；其後以 0x90/0x91 開頭的是各平台的區段標頭。
        $platforms = @([int]$sector[1])
        for ($offset = 64; $offset -lt 2048; $offset += 32) {
            if ($sector[$offset] -in 0x90, 0x91) { $platforms += [int]$sector[$offset + 1] }
        }
        return $platforms
    }
    finally {
        $stream.Dispose()
    }
}

# 測試結束時清掉 $Root 底下仍掛載的 WIM 與 ISO，避免影響後續測試。
function Clear-TestMount([string]$Root) {
    foreach ($image in Get-WindowsImage -Mounted | Where-Object { $_.Path -like "$Root*" }) {
        Dismount-WindowsImage -Path $image.Path -Discard -ErrorAction SilentlyContinue | Out-Null
    }
    foreach ($iso in Get-ChildItem -LiteralPath $Root -Filter *.iso -Recurse -File -ErrorAction SilentlyContinue) {
        $disk = Get-DiskImage -ImagePath $iso.FullName -ErrorAction SilentlyContinue
        if ($disk.Attached) { Dismount-DiskImage -ImagePath $iso.FullName | Out-Null }
    }
}

# UUP dump 下載包 ConvertConfig.ini 的實際格式 (取自 28000.3086 的下載包)。
$script:TestConvertConfig = @'
[convert-UUP]
AutoStart    =1
AddUpdates   =1
Cleanup      =1
ResetBase    =1
NetFx3       =1
StartVirtual =1
wim2esd      =0
wim2swm      =0
SkipISO      =1
SkipWinRE    =0
LCUwinre     =1
LCUmsuExpand =0
UpdtBootFiles=1
ForceDism    =1
RefESD       =0
SkipLCUmsu   =0
SkipEdge     =1
AutoExit     =1
DisableUpdatingUpgrade=0
AddDrivers   =0
Drv_Source   =\Drivers

[Store_Apps]
SkipApps     =0
AppsLevel    =0
StubAppsFull =0
CustomList   =1

[create_virtual_editions]
vUseDism     =1
vAutoStart   =1
vDeleteSource=1
vPreserve    =0
vwim2esd     =0
vwim2swm     =0
vSkipISO     =1
vAutoEditions=Enterprise
vSortEditions=
'@

<#
.SYNOPSIS
    建立假的 UUP dump 下載包 zip，回傳路徑。
.DESCRIPTION
    內含實際格式的 ConvertConfig.ini、CustomAppsList.txt 與假的 uup_download_windows.cmd。
    假腳本每次執行在 runs.txt 加一行，並依環境變數動作：
      WINBUILD_FAKE_SOURCE  要當成轉換結果的 ISO (複製成 *.ISO)；空白則不產出
      WINBUILD_FAKE_COPIES  產出幾個 ISO (預設 1)
      WINBUILD_FAKE_EXIT    結束碼 (預設 0)
    -ConvertConfig 可替換 ConvertConfig.ini 內容。
#>
function Build-TestUupPackage([string]$Path, [string]$ConvertConfig = $TestConvertConfig) {
    $dir = Join-Path ([System.IO.Path]::GetDirectoryName($Path)) ([System.IO.Path]::GetFileNameWithoutExtension($Path))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Set-Content -LiteralPath (Join-Path $dir 'ConvertConfig.ini') -Value $ConvertConfig -Encoding ascii
    Set-Content -LiteralPath (Join-Path $dir 'CustomAppsList.txt') -Value '### placeholder' -Encoding ascii
    Set-Content -LiteralPath (Join-Path $dir 'uup_download_windows.cmd') -Encoding ascii -Value @'
@echo off
echo run>>runs.txt
echo %PSModulePath%>psmodulepath.txt
if "%WINBUILD_FAKE_COPIES%"=="" set WINBUILD_FAKE_COPIES=1
if not "%WINBUILD_FAKE_SOURCE%"=="" (
    copy /y "%WINBUILD_FAKE_SOURCE%" "28000.3086.FAKE_X64FRE_ZH-TW.ISO" >nul
    if "%WINBUILD_FAKE_COPIES%"=="2" copy /y "%WINBUILD_FAKE_SOURCE%" "28000.3086.SECOND_X64FRE_ZH-TW.ISO" >nul
)
if "%WINBUILD_FAKE_EXIT%"=="" exit /b 0
exit /b %WINBUILD_FAKE_EXIT%
'@
    Compress-Archive -Path (Join-Path $dir '*') -DestinationPath $Path -Force
    Remove-Item -LiteralPath $dir -Recurse -Force
    return $Path
}
