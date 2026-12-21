#Requires -Version 7.4
# 完整建置：乾淨 ISO → Offline 時機 → Iso 時機 → 以 oscdimg (Windows ADK 部署工具) 封裝成可開機 ISO。

$script:WinBuildAdkInstallCommand = 'winget install --id Microsoft.WindowsADK --exact --override "/quiet /norestart /features OptionId.DeploymentTools"'

# Windows Kits 的安裝根目錄；未安裝時回傳 $null。
function Get-WinBuildKitsRoot {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $key = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots'
    (Get-ItemProperty -LiteralPath $key -Name KitsRoot10 -ErrorAction SilentlyContinue).KitsRoot10
}

# 找出符合本機架構的 oscdimg.exe；找不到時說明安裝方式。
function Find-WinBuildOscdimg {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $hostArch = switch ($env:PROCESSOR_ARCHITECTURE) {
        'ARM64' { 'arm64' }
        'x86' { 'x86' }
        default { 'amd64' }
    }
    $root = Get-WinBuildKitsRoot
    if ($root) {
        $exe = Join-Path $root "Assessment and Deployment Kit\Deployment Tools\$hostArch\Oscdimg\oscdimg.exe"
        if (Test-Path -LiteralPath $exe -PathType Leaf) { return $exe }
    }
    throw "找不到 oscdimg.exe (Windows ADK 部署工具)。以系統管理員執行安裝：$script:WinBuildAdkInstallCommand"
}

# 由 install.wim 第 1 個版本取得命名與封裝需要的資訊；缺少的欄位以 unknown 表示。
function Get-WinBuildImageSummary {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][string]$WimPath)

    $info = Get-WindowsImage -ImagePath $WimPath -Index 1
    $build = if ($info.Version) { $version = [version]$info.Version; "$($version.Build).$($version.Revision)" } else { 'unknown' }
    $language = @($info.Languages | Where-Object { $_ })[0]
    [PSCustomObject]@{
        Edition      = $info.EditionId ? $info.EditionId : 'unknown'
        Build        = $build
        Language     = $language ? $language.ToLowerInvariant() : 'unknown'
        Architecture = ConvertTo-WinBuildArchitecture $info.Architecture
    }
}

<#
.SYNOPSIS
    以 oscdimg 把工作資料夾封裝成可開機 ISO。
.DESCRIPTION
    arm64 只放 UEFI 開機項目；其他架構同時放 BIOS (boot\etfsboot.com) 與 UEFI (efi\microsoft\boot\efisys.bin)。
    efisys.bin 開機時會提示「按任意鍵從光碟開機」，避免安裝中途重新開機又回到安裝程式。
#>
function Build-WinBuildIso {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$MediaDir,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Label,
        [Parameter(Mandatory)][string]$Architecture,
        [Parameter(Mandatory)][string]$Oscdimg
    )

    $efi = Join-Path $MediaDir 'efi\microsoft\boot\efisys.bin'
    $etfs = Join-Path $MediaDir 'boot\etfsboot.com'
    $required = if ($Architecture -eq 'arm64') { @($efi) } else { @($etfs, $efi) }
    $missing = @($required | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) })
    if ($missing.Count -gt 0) {
        throw "工作資料夾缺少開機檔，無法封裝：$($missing -join '、')"
    }

    $bootData = if ($Architecture -eq 'arm64') { "-bootdata:1#pEF,e,b$efi" } else { "-bootdata:2#p0,e,b$etfs#pEF,e,b$efi" }
    # ISO 標籤只允許英數與底線，最長 32 字元。
    $safeLabel = ($Label -replace '[^A-Za-z0-9_]', '').ToUpperInvariant()
    if (-not $safeLabel) { $safeLabel = 'WINDOWS' }
    if ($safeLabel.Length -gt 32) { $safeLabel = $safeLabel.Substring(0, 32) }

    New-Item -ItemType Directory -Force -Path (Split-Path -Path $Path -Parent) | Out-Null
    $output = & $Oscdimg $bootData -o -m -u2 -udfver102 "-l$safeLabel" $MediaDir $Path 2>&1
    if ($LASTEXITCODE -ne 0) {
        Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        throw "oscdimg 封裝失敗 (結束碼 $LASTEXITCODE)：$((@($output) | Select-Object -Last 5) -join ' ')"
    }
}

<#
.SYNOPSIS
    完整建置：以乾淨 ISO 執行 Offline 與 Iso 時機並封裝，回傳產出的 ISO 路徑。
.DESCRIPTION
    產出 <OutputPath>\Win_<版本>_<組建>_<語言>_<架構>_<時間>.iso，標籤沿用來源 ISO。
    Iso 時機的插件以 $Context.MediaDir 修改 ISO 內容；不接受資料入口。
    不論成功或失敗都刪除工作資料夾；乾淨 ISO 不會被修改。
#>
function Invoke-WinBuild {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$IsoPath,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Pipeline,
        [Parameter(Mandatory)][hashtable]$Context,
        [Parameter(Mandatory)][string]$WorkPath,
        [Parameter(Mandatory)][string]$OutputPath
    )

    $ErrorActionPreference = 'Stop'
    # 先確認封裝工具，避免複製與修改映像後才失敗。
    $oscdimg = Find-WinBuildOscdimg
    $offline = Invoke-WinBuildOffline -IsoPath $IsoPath -Pipeline $Pipeline -Context $Context -WorkPath $WorkPath
    try {
        $isoContext = $Context.Clone()
        $isoContext.MediaDir = $offline.MediaDir
        Invoke-WinBuildHook -Pipeline $Pipeline -Hook Iso -Context $isoContext | Out-Host

        $summary = Get-WinBuildImageSummary -WimPath (Join-Path $offline.MediaDir 'sources\install.wim')
        $name = 'Win_{0}_{1}_{2}_{3}_{4:yyyyMMddHHmmss}.iso' -f $summary.Edition, $summary.Build, $summary.Language, $summary.Architecture, (Get-Date)
        $isoPath = Join-Path $OutputPath $name
        Write-Host "封裝 ISO：$isoPath" -ForegroundColor Cyan
        Build-WinBuildIso -MediaDir $offline.MediaDir -Path $isoPath -Label $offline.Label -Architecture $summary.Architecture -Oscdimg $oscdimg
    }
    finally {
        Remove-Item -LiteralPath $offline.MediaDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    return $isoPath
}
