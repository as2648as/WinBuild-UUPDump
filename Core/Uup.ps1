#Requires -Version 7.4
# 選擇 UUP dump 組建：搜尋、貼網址或組建 ID，並以設定的語言與版本確認組建可用。

$script:WinBuildGuidPattern = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'

<#
.SYNOPSIS
    呼叫 UUP dump API，回傳 response 物件。
.DESCRIPTION
    API 以 HTTP 400 回報的錯誤 (例如 SEARCH_NO_RESULTS) 會以 response.error 原樣回傳，由呼叫端判斷；
    無法連線或回應不是 API 格式時才擲出例外。不重試。
#>
function Invoke-WinBuildUupApi {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][hashtable]$Query
    )

    try {
        (Invoke-RestMethod -Uri "https://api.uupdump.net/$Name.php" -Body $Query -TimeoutSec 30).response
    }
    catch {
        $body = $_.ErrorDetails.Message
        if ($body -and (Test-Json -Json $body -ErrorAction SilentlyContinue)) {
            $parsed = $body | ConvertFrom-Json
            if ($parsed.response.error) { return $parsed.response }
        }
        throw "無法連線 UUP dump API ($Name)：$($_.Exception.Message)"
    }
}

# 從網址或文字中擷取組建 ID (GUID)，回傳小寫。
function Get-WinBuildUupId {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Text)

    if ($Text -notmatch $script:WinBuildGuidPattern) {
        throw "無法辨識組建 ID：$Text (請貼上 UUP dump 網址或組建 ID)"
    }
    return $Matches[0].ToLowerInvariant()
}

<#
.SYNOPSIS
    以關鍵字搜尋組建，只留指定架構，新的在前。
#>
function Find-WinBuildUupBuild {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$Search,
        [Parameter(Mandatory)][string]$Arch
    )

    $response = Invoke-WinBuildUupApi -Name 'listid' -Query @{ search = $Search; sortByDate = 1 }
    if ($response.error -and $response.error -ne 'SEARCH_NO_RESULTS') {
        throw "UUP dump API (listid) 回報錯誤：$($response.error)"
    }
    # 結果以連續鍵值回傳時是陣列，否則是以索引為屬性名稱的物件。
    $raw = if ($response.error -or -not $response.builds) { @() }
    elseif ($response.builds -is [array]) { $response.builds }
    else { @($response.builds.PSObject.Properties.Value) }

    $builds = @($raw | Where-Object { $_.arch -eq $Arch } | Sort-Object -Property created -Descending | ForEach-Object {
            [PSCustomObject]@{
                Id      = $_.uuid
                Title   = $_.title
                Build   = $_.build
                Arch    = $_.arch
                Created = [DateTimeOffset]::FromUnixTimeSeconds($_.created).LocalDateTime
            }
        })
    if ($builds.Count -eq 0) {
        throw "找不到符合「$Search」且架構為 $Arch 的組建，請調整關鍵字"
    }
    return $builds
}

<#
.SYNOPSIS
    確認組建存在且提供指定的語言與版本，回傳組建選擇結果。
.OUTPUTS
    Id、Title、Build、Arch、Language、LanguageName、Edition (UUP dump 的版本代碼)、EditionName。
#>
function Get-WinBuildUupBuild {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][string]$Language,
        [Parameter(Mandatory)][string]$Edition
    )

    $langs = Invoke-WinBuildUupApi -Name 'listlangs' -Query @{ id = $Id }
    if ($langs.error -or -not $langs.updateInfo) {
        throw "查無組建 $Id，請確認組建 ID 或網址是否正確"
    }
    $info = $langs.updateInfo

    $matchedLanguage = @($langs.langList) | Where-Object { $_ -eq $Language } | Select-Object -First 1
    if (-not $matchedLanguage) {
        $available = @($langs.langList) | ForEach-Object { "$_ ($($langs.langFancyNames.$_))" }
        throw "組建 $($info.title) 沒有語言 '$Language'，可用的語言：$($available -join '、')"
    }

    $editions = Invoke-WinBuildUupApi -Name 'listeditions' -Query @{ id = $Id; lang = $matchedLanguage }
    if ($editions.error) {
        throw "UUP dump API (listeditions) 回報錯誤：$($editions.error)"
    }
    $matchedEdition = @($editions.editionList) | Where-Object { $_ -eq $Edition } | Select-Object -First 1
    if (-not $matchedEdition) {
        $available = @($editions.editionList) | ForEach-Object { "$_ ($($editions.editionFancyNames.$_))" }
        throw "組建 $($info.title) 沒有版本 '$Edition'，可用的版本：$($available -join '、')"
    }

    [PSCustomObject]@{
        Id           = $Id
        Title        = $info.title
        Build        = $info.build
        Arch         = $info.arch
        Language     = $matchedLanguage
        LanguageName = $langs.langFancyNames.$matchedLanguage
        Edition      = $matchedEdition
        EditionName  = $editions.editionFancyNames.$matchedEdition
    }
}

<#
.SYNOPSIS
    互動選擇組建：輸入關鍵字搜尋並選編號，或直接貼上網址 / 組建 ID。取消時回傳 $null。
.DESCRIPTION
    搜尋結果最多顯示 15 筆；語言與版本取自設定。
#>
function Select-WinBuildUupBuild {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][hashtable]$Settings)

    $maxShown = 15
    do {
        $text = Read-Host '搜尋關鍵字，或貼上 UUP dump 網址 / 組建 ID (例如：windows 11 26h1、https://uupdump.net/selectlang.php?id=…)'
    } while ([string]::IsNullOrWhiteSpace($text))

    if ($text -match $script:WinBuildGuidPattern) {
        $id = Get-WinBuildUupId -Text $text
    }
    else {
        $builds = @(Find-WinBuildUupBuild -Search $text.Trim() -Arch $Settings.Arch)
        $shown = @($builds | Select-Object -First $maxShown)
        Write-Host ''
        Write-Host "找到 $($builds.Count) 個組建 (架構 $($Settings.Arch))：" -ForegroundColor Cyan
        for ($i = 0; $i -lt $shown.Count; $i++) {
            Write-Host ('  [{0}] {1}  (Build {2}, {3:yyyy-MM-dd})' -f ($i + 1), $shown[$i].Title, $shown[$i].Build, $shown[$i].Created)
        }
        if ($builds.Count -gt $shown.Count) {
            Write-Host "  … 還有 $($builds.Count - $shown.Count) 筆較舊的組建未顯示，請用更精確的關鍵字縮小範圍" -ForegroundColor DarkGray
        }
        Write-Host '  [0] 取消'

        while ($true) {
            $answer = Read-Host '請選擇編號'
            $number = 0
            if ([int]::TryParse($answer, [ref]$number) -and $number -ge 0 -and $number -le $shown.Count) { break }
            Write-Host "請輸入 0 到 $($shown.Count) 的編號" -ForegroundColor Yellow
        }
        if ($number -eq 0) { return $null }
        $id = $shown[$number - 1].Id
    }

    Get-WinBuildUupBuild -Id $id -Language $Settings.Language -Edition $Settings.Edition
}
