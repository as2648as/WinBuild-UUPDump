#Requires -Version 7.4
# 以乾淨 ISO 為起點執行 Offline 時機：ISO 內容複製到工作資料夾，逐一掛載 install.wim 的每個版本執行插件。
# 乾淨 ISO 永遠不會被修改；失敗時捨棄變更並刪除工作資料夾，不留下半成品。

# DISM 的架構代碼 → 名稱。
function ConvertTo-WinBuildArchitecture([int]$Code) {
    switch ($Code) {
        0 { 'x86' }
        5 { 'arm' }
        9 { 'amd64' }
        12 { 'arm64' }
        default { "$Code" }
    }
}

# 掛載 ISO 並把全部內容複製到 $Destination，完成後卸載 ISO。
function Expand-WinBuildIso {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$IsoPath,
        [Parameter(Mandatory)][string]$Destination
    )

    try {
        $disk = Mount-DiskImage -ImagePath $IsoPath -PassThru -ErrorAction Stop
    }
    catch {
        throw "無法掛載 ISO ${IsoPath}：$($_.Exception.Message)"
    }
    try {
        $volume = $disk | Get-Volume
        $letter = $volume.DriveLetter
        if (-not $letter) { throw "ISO $IsoPath 掛載後沒有磁碟機代號，無法讀取" }
        $root = "${letter}:\"
        if (-not (Test-Path -LiteralPath (Join-Path $root 'sources\install.wim') -PathType Leaf)) {
            throw "ISO $IsoPath 裡沒有 sources\install.wim"
        }
        New-Item -ItemType Directory -Force -Path $Destination | Out-Null
        Copy-Item -Path (Join-Path $root '*') -Destination $Destination -Recurse -Force
    }
    finally {
        Dismount-DiskImage -ImagePath $IsoPath | Out-Null
    }

    # 從光碟映像複製出的檔案帶唯讀屬性；唯讀的 WIM 無法以讀寫方式掛載。
    Get-ChildItem -LiteralPath $Destination -Recurse -File | Where-Object IsReadOnly | ForEach-Object { $_.IsReadOnly = $false }
    # 回傳 ISO 的磁碟區標籤，封裝時沿用。
    return $volume.FileSystemLabel
}

# 執行 dism.exe，失敗時以結束碼與最後幾行輸出拋出錯誤。
# 掛載與提交不用 Dism cmdlet：在 PowerShell 7 以 Dismount-WindowsImage -Save 提交時讀不到映像的登錄檔，
# install.wim 的 Edition、語言變成未定義、版本改取 ntoskrnl.exe，安裝程式因此無法驗證產品金鑰。
function Invoke-WinBuildDism {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string[]]$Arguments)

    $output = & "$env:SystemRoot\System32\dism.exe" /English @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) {
        $detail = @($output | ForEach-Object { "$_".Trim() } | Where-Object { $_ }) | Select-Object -Last 3
        throw "dism.exe 失敗 (結束碼 $LASTEXITCODE)：$($detail -join ' ')"
    }
}

function Mount-WinBuildImage([string]$ImagePath, [int]$Index, [string]$Path) {
    Invoke-WinBuildDism '/Mount-Wim', "/WimFile:$ImagePath", "/Index:$Index", "/MountDir:$Path"
}

# 卸載映像；-Save 提交變更，否則捨棄。
function Dismount-WinBuildImage([string]$Path, [switch]$Save) {
    Invoke-WinBuildDism '/Unmount-Wim', "/MountDir:$Path", ($Save ? '/Commit' : '/Discard')
}

# 捨棄 $MountRoot 底下上次中斷時殘留的映像掛載，並刪除殘留的掛載資料夾。
function Clear-WinBuildStaleMount {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$MountRoot)

    $prefix = [System.IO.Path]::TrimEndingDirectorySeparator([System.IO.Path]::GetFullPath($MountRoot)) + '\'
    $stale = @(Get-WindowsImage -Mounted | Where-Object { "$($_.Path)\".StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase) })
    foreach ($image in $stale) {
        Write-Warning "捨棄上次殘留的映像掛載：$($image.Path)"
        Dismount-WinBuildImage -Path $image.Path
    }
    if (Test-Path -LiteralPath $MountRoot) {
        Get-ChildItem -LiteralPath $MountRoot -Directory | Remove-Item -Recurse -Force
    }
}

# 逐一掛載 install.wim 的每個版本執行 Offline 時機；成功提交，失敗捨棄並傳出指出版本的錯誤。
function Invoke-WinBuildOfflineImage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$MediaDir,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Pipeline,
        [Parameter(Mandatory)][hashtable]$Context,
        [Parameter(Mandatory)][string]$MountRoot
    )

    $wim = Join-Path $MediaDir 'sources\install.wim'
    foreach ($summary in @(Get-WindowsImage -ImagePath $wim)) {
        $info = Get-WindowsImage -ImagePath $wim -Index $summary.ImageIndex
        $image = [PSCustomObject]@{
            Index        = $info.ImageIndex
            Name         = $info.ImageName
            EditionId    = $info.EditionId
            Version      = $info.Version
            Architecture = ConvertTo-WinBuildArchitecture $info.Architecture
            Languages    = @($info.Languages)
        }
        $where = "install.wim 第 $($image.Index) 個版本 ($($image.Name))"
        $mountDir = Join-Path $MountRoot ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $mountDir | Out-Null

        try {
            Write-Host "掛載 $where" -ForegroundColor Cyan
            try {
                Mount-WinBuildImage -ImagePath $wim -Index $image.Index -Path $mountDir
            }
            catch {
                throw "$where 無法掛載：$($_.Exception.Message)"
            }

            $failure = $null
            try {
                $imageContext = $Context.Clone()
                $imageContext.MountDir = $mountDir
                $imageContext.MediaDir = $MediaDir
                $imageContext.Image = $image
                # 插件輸出直接顯示，不混入回傳值。
                Invoke-WinBuildHook -Pipeline $Pipeline -Hook Offline -Context $imageContext -DataHandler {
                    param($Data, $StepContext)
                    Invoke-WinBuildRegistryData -MountDir $StepContext.MountDir -Data $Data
                } | Out-Host
                Install-WinBuildRuntime -MountDir $mountDir -Pipeline $Pipeline
            }
            catch {
                $failure = $_
            }

            if ($failure) {
                Dismount-WinBuildImage -Path $mountDir
                throw "${where}：$($failure.Exception.Message)"
            }
            try {
                Dismount-WinBuildImage -Path $mountDir -Save
            }
            catch {
                $commitError = $_
                try { Dismount-WinBuildImage -Path $mountDir } catch { Write-Verbose "捨棄掛載失敗：$_" }
                throw "$where 無法提交變更：$($commitError.Exception.Message)"
            }
        }
        finally {
            Remove-Item -LiteralPath $mountDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

<#
.SYNOPSIS
    以乾淨 ISO 為起點執行 Offline 時機，回傳 MediaDir (工作資料夾) 與 Label (來源 ISO 的磁碟區標籤)。
.DESCRIPTION
    1. 捨棄 <WorkPath>\Mount 底下上次殘留的映像掛載。
    2. 把 ISO 內容複製到 <WorkPath>\Build\<ISO 檔名>\ (覆蓋上次的內容)。
    3. Offline 流程或目標機時機有步驟時，逐一掛載 sources\install.wim 的每個版本：執行 Offline 插件、部署目標機執行期，然後提交。
    插件的執行資訊另含 MountDir (映像掛載位置)、MediaDir (工作資料夾) 與 Image (版本資訊)。
    任何失敗都捨棄變更並刪除工作資料夾；乾淨 ISO 不會被修改。
#>
function Invoke-WinBuildOffline {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$IsoPath,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Pipeline,
        [Parameter(Mandatory)][hashtable]$Context,
        [Parameter(Mandatory)][string]$WorkPath
    )

    $ErrorActionPreference = 'Stop'
    if (-not (Test-WinBuildAdministrator)) {
        throw '掛載映像需要以系統管理員身分執行'
    }
    if (-not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) {
        throw "找不到 ISO $IsoPath"
    }

    $iso = (Resolve-Path -LiteralPath $IsoPath).ProviderPath
    $mountRoot = Join-Path $WorkPath 'Mount'
    $mediaDir = Join-Path $WorkPath "Build\$([System.IO.Path]::GetFileNameWithoutExtension($iso))"

    Clear-WinBuildStaleMount -MountRoot $mountRoot
    if (Test-Path -LiteralPath $mediaDir) {
        Remove-Item -LiteralPath $mediaDir -Recurse -Force
    }

    try {
        Write-Host "複製 ISO 內容到 $mediaDir" -ForegroundColor Cyan
        $label = Expand-WinBuildIso -IsoPath $iso -Destination $mediaDir
        $needsImage = @(@('Offline') + @(Get-WinBuildTargetHookName) | Where-Object { @($Pipeline[$_]).Count -gt 0 }).Count -gt 0
        if ($needsImage) {
            Invoke-WinBuildOfflineImage -MediaDir $mediaDir -Pipeline $Pipeline -Context $Context -MountRoot $mountRoot
        }
    }
    catch {
        Remove-Item -LiteralPath $mediaDir -Recurse -Force -ErrorAction SilentlyContinue
        throw
    }
    return [PSCustomObject]@{ MediaDir = $mediaDir; Label = $label }
}
