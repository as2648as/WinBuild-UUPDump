#Requires -Version 7.4
# 建置設定檔 settings.psd1。

# settings.psd1 的 Convert 區段可設定的轉換選項 (ConvertConfig.ini 的設定項名稱)。
function Get-WinBuildConvertOptionName {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    'AddUpdates', 'Cleanup', 'ResetBase', 'NetFx3', 'SkipEdge', 'UpdtBootFiles', 'ForceDism', 'SkipWinRE'
}

<#
.SYNOPSIS
    讀取並檢查建置設定檔；所有問題一次列出。Apps 一律轉為字串陣列。
#>
function Read-WinBuildSettingFile {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][string]$Path)

    $fileName = Split-Path -Path $Path -Leaf
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "找不到設定檔 $Path"
    }
    try {
        $settings = Import-PowerShellDataFile -LiteralPath $Path -ErrorAction Stop
    }
    catch {
        throw "設定檔 $fileName 無法讀取：$($_.Exception.Message)"
    }

    $fields = 'Arch', 'Language', 'Edition', 'VirtualEdition', 'Convert', 'Apps'
    $arches = 'amd64', 'arm64', 'x86'
    $problems = [System.Collections.Generic.List[string]]::new()

    if (-not $settings.Arch) {
        $problems.Add('缺少 Arch')
    }
    elseif ($arches -notcontains $settings.Arch) {
        $problems.Add("Arch '$($settings.Arch)' 不支援，可用：$($arches -join '、')")
    }
    foreach ($field in 'Language', 'Edition') {
        if ($settings[$field] -isnot [string] -or [string]::IsNullOrWhiteSpace($settings[$field])) {
            $problems.Add("缺少 $field")
        }
    }
    if (-not $settings.ContainsKey('VirtualEdition')) {
        $problems.Add("缺少 VirtualEdition (不產生虛擬版本請設為 '')")
    }
    elseif ($settings.VirtualEdition -isnot [string]) {
        $problems.Add('VirtualEdition 必須是字串')
    }

    $options = @(Get-WinBuildConvertOptionName)
    if ($settings.Convert -isnot [hashtable]) {
        $problems.Add('缺少 Convert (轉換設定)')
    }
    else {
        foreach ($option in $options) {
            if (-not $settings.Convert.ContainsKey($option)) {
                $problems.Add("Convert 缺少 $option")
            }
            elseif ($settings.Convert[$option] -isnot [int] -or $settings.Convert[$option] -notin 0, 1) {
                $problems.Add("Convert.$option 必須是 0 或 1")
            }
        }
        foreach ($key in $settings.Convert.Keys | Where-Object { $options -notcontains $_ } | Sort-Object) {
            $problems.Add("Convert 未知的欄位 '$key'，可用的欄位：$($options -join '、')")
        }
    }

    if (-not $settings.ContainsKey('Apps')) {
        $problems.Add('缺少 Apps (不加入任何 App 請設為 @())')
    }
    elseif (@($settings.Apps | Where-Object { $_ -isnot [string] -or [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
        $problems.Add('Apps 的每一項都必須是 App 名稱字串')
    }
    else {
        $settings.Apps = [string[]]@($settings.Apps)
    }

    foreach ($key in $settings.Keys | Where-Object { $fields -notcontains $_ } | Sort-Object) {
        $problems.Add("未知的欄位 '$key'，可用的欄位：$($fields -join '、')")
    }

    if ($problems.Count -gt 0) {
        $lines = $problems | ForEach-Object { "  - $_" }
        throw (@("設定檔 $fileName 有 $($problems.Count) 個問題：") + $lines) -join [Environment]::NewLine
    }
    return $settings
}
