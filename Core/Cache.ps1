#Requires -Version 7.4
# 乾淨 ISO 的快取：UUP dump 下載包 → 改寫轉換設定 → 下載並轉換 → 只保留 clean.iso 與 cache.json。
# 快取位置 <CacheRoot>\<組建>_<語言>_<版本>_<架構>\；轉換設定 (版本、虛擬版本、Convert、Apps) 改變或檔案損毀時重新下載轉換。

<#
.SYNOPSIS
    影響乾淨 ISO 內容的轉換設定；App 名稱排序並轉小寫，順序不影響結果。
#>
function Get-WinBuildConversionProfile {
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param([Parameter(Mandatory)][hashtable]$Settings)

    $convert = [ordered]@{}
    foreach ($option in Get-WinBuildConvertOptionName) { $convert[$option] = [int]$Settings.Convert[$option] }
    [ordered]@{
        Edition        = $Settings.Edition.ToLowerInvariant()
        VirtualEdition = $Settings.VirtualEdition
        Convert        = $convert
        Apps           = @($Settings.Apps | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique)
    }
}

# 轉換設定指紋：轉換設定的 SHA256 前 16 碼。
function Get-WinBuildConvertFingerprint {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][hashtable]$Settings)

    $json = Get-WinBuildConversionProfile -Settings $Settings | ConvertTo-Json -Compress -Depth 3
    $hash = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($json))
    [Convert]::ToHexString($hash).Substring(0, 16)
}

# 比較快取記錄與目前的轉換設定，回傳差異說明。
function Compare-WinBuildConversionProfile {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]$Cached,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Current
    )

    foreach ($field in 'Edition', 'VirtualEdition') {
        if ("$($Cached.$field)" -ne "$($Current[$field])") { "$field：'$($Cached.$field)' → '$($Current[$field])'" }
    }
    foreach ($option in $Current.Convert.Keys) {
        if ("$($Cached.Convert.$option)" -ne "$($Current.Convert[$option])") { "Convert.$option：$($Cached.Convert.$option) → $($Current.Convert[$option])" }
    }
    $cachedApps = @($Cached.Apps)
    $added = @($Current.Apps | Where-Object { $cachedApps -notcontains $_ })
    $removed = @($cachedApps | Where-Object { $Current.Apps -notcontains $_ })
    if ($added.Count -gt 0) { "Apps 新增：$($added -join '、')" }
    if ($removed.Count -gt 0) { "Apps 移除：$($removed -join '、')" }
}

<#
.SYNOPSIS
    判斷快取狀態：Ready (可用)、Missing、SettingsChanged、Corrupt；Reason 說明需要重新下載轉換的原因。
#>
function Get-WinBuildCacheState {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$SlotDir,
        [Parameter(Mandatory)][hashtable]$Settings
    )

    $isoPath = Join-Path $SlotDir 'clean.iso'
    $recordPath = Join-Path $SlotDir 'cache.json'
    $state = { param($Name, $Reason) [PSCustomObject]@{ State = $Name; Reason = $Reason; IsoPath = $isoPath } }

    if (-not (Test-Path -LiteralPath $isoPath -PathType Leaf)) {
        return & $state 'Missing' '快取中沒有這個組建的乾淨 ISO'
    }
    if (-not (Test-Path -LiteralPath $recordPath -PathType Leaf)) {
        return & $state 'Missing' '快取記錄 cache.json 遺失'
    }
    $record = Get-Content -LiteralPath $recordPath -Raw | ConvertFrom-Json

    $fingerprint = Get-WinBuildConvertFingerprint -Settings $Settings
    if ($record.Fingerprint -ne $fingerprint) {
        $changes = @(Compare-WinBuildConversionProfile -Cached $record.Conversion -Current (Get-WinBuildConversionProfile -Settings $Settings))
        return & $state 'SettingsChanged' ("轉換設定已變更：" + ($changes -join '；'))
    }
    Write-Host '驗證乾淨 ISO 的 SHA256…' -ForegroundColor DarkGray
    if ((Get-FileHash -LiteralPath $isoPath -Algorithm SHA256).Hash -ne $record.Sha256) {
        return & $state 'Corrupt' '乾淨 ISO 的 SHA256 與記錄不符，檔案可能已損毀'
    }
    return & $state 'Ready' $null
}

# 向 UUP dump 取得下載包 (下載腳本、轉換設定、App 清單) 並解壓縮到 $Destination。
function Save-WinBuildUupPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]$Selection,
        [Parameter(Mandatory)][hashtable]$Settings,
        [Parameter(Mandatory)][string]$Destination
    )

    $uri = "https://uupdump.net/get.php?id=$($Selection.Id)&pack=$($Selection.Language)&edition=$($Selection.Edition.ToLowerInvariant())"
    $body = @{ updates = $Settings.Convert.AddUpdates; cleanup = $Settings.Convert.Cleanup }
    if ($Settings.VirtualEdition) {
        $body.autodl = 3
        $body['virtualEditions[]'] = $Settings.VirtualEdition
    }
    else {
        $body.autodl = 2
    }

    New-Item -ItemType Directory -Force -Path $Destination | Out-Null
    $zip = Join-Path $Destination 'package.zip'
    Write-Host '取得 UUP dump 下載包…' -ForegroundColor Cyan
    Invoke-WebRequest -Method Post -Uri $uri -Body $body -OutFile $zip | Out-Null
    Expand-Archive -LiteralPath $zip -DestinationPath $Destination -Force
    Remove-Item -LiteralPath $zip -Force
    # 下載的檔案帶有網際網路來源標記，執行 .cmd 前先解除。
    Get-ChildItem -LiteralPath $Destination -Recurse -File | Unblock-File
}

<#
.SYNOPSIS
    依設定改寫下載包的 ConvertConfig.ini 與 CustomAppsList.txt。
.DESCRIPTION
    固定：自動開始與結束、產出含 install.wim 的 ISO、以 CustomAppsList 決定 App；虛擬版本由 VirtualEdition 決定。
    ConvertConfig.ini 缺少任何預期的設定項時報錯 (UUP dump 可能改了格式)。
#>
function Write-WinBuildConvertConfig {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$PackageDir,
        [Parameter(Mandatory)][hashtable]$Settings
    )

    $values = [ordered]@{ AutoStart = 1; AutoExit = 1; SkipISO = 0; wim2esd = 0; wim2swm = 0; CustomList = 1 }
    foreach ($option in Get-WinBuildConvertOptionName) { $values[$option] = $Settings.Convert[$option] }
    if ($Settings.VirtualEdition) {
        $values.StartVirtual = 1
        $values.vAutoStart = 1
        $values.vAutoEditions = $Settings.VirtualEdition
        $values.vDeleteSource = 1
        $values.vSkipISO = 0
    }
    else {
        $values.StartVirtual = 0
    }

    $configPath = Join-Path $PackageDir 'ConvertConfig.ini'
    $lines = @(Get-Content -LiteralPath $configPath)
    $missing = foreach ($key in $values.Keys) {
        $pattern = '^(' + [regex]::Escape($key) + '\s*)='
        $index = @(0..($lines.Count - 1) | Where-Object { $lines[$_] -match $pattern })
        if ($index.Count -ne 1) { $key; continue }
        $lines[$index[0]] = $lines[$index[0]] -replace "$pattern.*", "`${1}=$($values[$key])"
    }
    if (@($missing).Count -gt 0) {
        throw "下載包的 ConvertConfig.ini 找不到設定項：$(@($missing) -join '、') (UUP dump 可能改了格式)"
    }
    Set-Content -LiteralPath $configPath -Value $lines -Encoding ascii

    # 轉換工具以 ASCII 讀取此檔，標頭只用英文。
    $apps = @('### Generated by WinBuild from Apps in settings.psd1') + @($Settings.Apps)
    Set-Content -LiteralPath (Join-Path $PackageDir 'CustomAppsList.txt') -Value $apps -Encoding ascii
}

<#
.SYNOPSIS
    執行下載包的 uup_download_windows.cmd：下載轉換工具與 UUPs (aria2 可續傳)，接著轉換。回傳產出的 ISO 路徑。
.DESCRIPTION
    下載腳本出錯時可能先 pause 再以結束碼 0 結束；標準輸入導向空檔避免卡住，並以「恰好產出一個 ISO」確認成功。
#>
function Invoke-WinBuildUupConversion {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$PackageDir)

    $emptyInput = Join-Path $PackageDir 'winbuild-stdin.txt'
    Set-Content -LiteralPath $emptyInput -Value $null
    Write-Host '下載 UUPs 並轉換 (耗時較長，中斷後重新執行會從中斷處續傳)…' -ForegroundColor Cyan
    # 下載腳本會呼叫 Windows PowerShell 5.1；繼承 pwsh 7 的模組路徑會讓它載入不到內建模組 (例如 Get-FileHash)。
    $previousModulePath = $env:PSModulePath
    $env:PSModulePath = "$env:ProgramFiles\WindowsPowerShell\Modules;$env:SystemRoot\system32\WindowsPowerShell\v1.0\Modules"
    try {
        $process = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', 'uup_download_windows.cmd' -WorkingDirectory $PackageDir `
            -RedirectStandardInput $emptyInput -NoNewWindow -Wait -PassThru
    }
    finally {
        $env:PSModulePath = $previousModulePath
    }
    $resume = "已下載的檔案保留在 $PackageDir，重新執行會從中斷處續傳"
    if ($process.ExitCode -ne 0) {
        throw "UUP 下載或轉換失敗 (結束碼 $($process.ExitCode))；$resume"
    }

    $isos = @(Get-ChildItem -LiteralPath $PackageDir -Filter '*.iso' -File)
    if ($isos.Count -eq 0) {
        throw "UUP 下載或轉換沒有產出 ISO，請檢查上方的輸出訊息；$resume"
    }
    if ($isos.Count -gt 1) {
        throw "UUP 轉換產出 $($isos.Count) 個 ISO，無法判斷哪個是乾淨 ISO：$($isos.Name -join '、')"
    }
    return $isos[0].FullName
}

<#
.SYNOPSIS
    取得組建的乾淨 ISO：快取可用就直接回傳，否則下載並轉換後存入快取。
.DESCRIPTION
    轉換失敗時保留 package\ (下次續傳)，舊的 clean.iso 與 cache.json 不受影響；成功後刪除 package\ (UUPs 與轉換工具)。
#>
function Get-WinBuildCleanIso {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]$Selection,
        [Parameter(Mandatory)][hashtable]$Settings,
        [Parameter(Mandatory)][string]$CacheRoot
    )

    $ErrorActionPreference = 'Stop'
    if (-not (Test-WinBuildAdministrator)) {
        throw 'UUP 轉換需要以系統管理員身分執行'
    }

    $slotDir = Join-Path $CacheRoot ('{0}_{1}_{2}_{3}' -f $Selection.Build, $Selection.Language, $Selection.Edition, $Selection.Arch)
    $state = Get-WinBuildCacheState -SlotDir $slotDir -Settings $Settings
    if ($state.State -eq 'Ready') {
        Write-Host "使用快取的乾淨 ISO：$($state.IsoPath)" -ForegroundColor Green
        return $state.IsoPath
    }
    Write-Host "$($state.Reason)，下載並轉換 $($Selection.Title)" -ForegroundColor Yellow

    $packageDir = Join-Path $slotDir 'package'
    if (Test-Path -LiteralPath (Join-Path $packageDir 'uup_download_windows.cmd') -PathType Leaf) {
        Write-Host "沿用上次的下載包，從中斷處續傳：$packageDir" -ForegroundColor DarkGray
    }
    else {
        if (Test-Path -LiteralPath $packageDir) { Remove-Item -LiteralPath $packageDir -Recurse -Force }
        Save-WinBuildUupPackage -Selection $Selection -Settings $Settings -Destination $packageDir
    }
    Write-WinBuildConvertConfig -PackageDir $packageDir -Settings $Settings
    $converted = Invoke-WinBuildUupConversion -PackageDir $packageDir

    Move-Item -LiteralPath $converted -Destination $state.IsoPath -Force
    $record = [ordered]@{
        Id          = $Selection.Id
        Title       = $Selection.Title
        Build       = $Selection.Build
        Language    = $Selection.Language
        Edition     = $Selection.Edition
        Arch        = $Selection.Arch
        Fingerprint = Get-WinBuildConvertFingerprint -Settings $Settings
        Conversion  = Get-WinBuildConversionProfile -Settings $Settings
        Sha256      = (Get-FileHash -LiteralPath $state.IsoPath -Algorithm SHA256).Hash
        Created     = (Get-Date).ToString('o')
    }
    $record | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $slotDir 'cache.json') -Encoding utf8NoBOM
    Remove-Item -LiteralPath $packageDir -Recurse -Force
    Write-Host "乾淨 ISO 已存入快取：$($state.IsoPath)" -ForegroundColor Green
    return $state.IsoPath
}

<#
.SYNOPSIS
    依 -UupId (網址或組建 ID) 或互動選擇組建，回傳乾淨 ISO 路徑；互動時取消回傳 $null。
#>
function Resolve-WinBuildCleanIso {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][hashtable]$Settings,
        [string]$UupId,
        [Parameter(Mandatory)][string]$CacheRoot
    )

    $selection = if ($UupId) {
        Get-WinBuildUupBuild -Id (Get-WinBuildUupId -Text $UupId) -Language $Settings.Language -Edition $Settings.Edition
    }
    else {
        Select-WinBuildUupBuild -Settings $Settings
    }
    if (-not $selection) { return $null }

    Write-Host "組建：$($selection.Title) ($($selection.LanguageName)，$($selection.EditionName)，$($selection.Arch))" -ForegroundColor Cyan
    Get-WinBuildCleanIso -Selection $selection -Settings $Settings -CacheRoot $CacheRoot
}
