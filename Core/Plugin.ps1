# 插件探索。插件 = Plugins\ 底下的子資料夾，資料夾名稱即插件名稱。
# 入口檔以「檔名即時機」約定：FirstLogon.ps1 為腳本、Offline.psd1 為宣告式資料。

# 所有時機，依執行先後排列。
function Get-WinBuildHookName {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    'Offline', 'Iso', 'Setup', 'FirstLogon', 'PerUser'
}

# PerUser 時機的 Active Setup 元件識別碼 (建置端註冊、目標機在失敗時清除使用者的執行記錄)。
function Get-WinBuildActiveSetupId {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    '{6E1D3C52-7A0B-4F7E-9C1D-5B2A8E4F0A31}'
}

<#
.SYNOPSIS
    掃描插件資料夾，依檔名找出每個插件支援的時機，並讀入插件自己的 config.psd1。
.OUTPUTS
    每個插件一個物件：Name、Path、Hooks (時機 → Kind/Path，依時機先後排列)、Config。
    沒有任何入口檔的資料夾發出警告並略過。
#>
function Find-WinBuildPlugin {
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$Path
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return }

    $hookNames = Get-WinBuildHookName
    $kinds = @{ '.ps1' = 'Script'; '.psd1' = 'Data' }

    foreach ($dir in Get-ChildItem -LiteralPath $Path -Directory | Sort-Object Name) {
        $found = @{}
        foreach ($file in Get-ChildItem -LiteralPath $dir.FullName -File) {
            $hook = $hookNames | Where-Object { $_ -eq $file.BaseName }
            $kind = $kinds[$file.Extension.ToLowerInvariant()]
            if (-not $hook -or -not $kind) { continue }
            if ($found.ContainsKey($hook)) {
                throw "插件 '$($dir.Name)' 的 $hook 時機同時有 .ps1 與 .psd1，只能保留一個"
            }
            $found[$hook] = [PSCustomObject]@{ Kind = $kind; Path = $file.FullName }
        }

        if ($found.Count -eq 0) {
            Write-Warning "插件資料夾 '$($dir.Name)' 沒有任何時機入口檔 (例如 FirstLogon.ps1)，已略過"
            continue
        }

        $hooks = [ordered]@{}
        foreach ($hook in $hookNames | Where-Object { $found.ContainsKey($_) }) {
            $hooks[$hook] = $found[$hook]
        }

        $config = $null
        $configPath = Join-Path $dir.FullName 'config.psd1'
        if (Test-Path -LiteralPath $configPath -PathType Leaf) {
            try {
                # PowerShell 7 對語法錯誤的資料檔只發出非終止錯誤；-ErrorAction Stop 才會進入 catch。
                $config = Import-PowerShellDataFile -LiteralPath $configPath -ErrorAction Stop
            }
            catch {
                throw "插件 '$($dir.Name)' 的 config.psd1 無法讀取：$($_.Exception.Message)"
            }
        }
        elseif (Test-Path -LiteralPath (Join-Path $dir.FullName 'config.sample.psd1') -PathType Leaf) {
            # 含個人設定的 config.psd1 不進版控 (.gitignore)，只提供範本；沒複製就建置會到目標機才失敗。
            throw "插件 '$($dir.Name)' 缺少 config.psd1：複製同資料夾的 config.sample.psd1 為 config.psd1 並填入設定"
        }

        [PSCustomObject]@{
            Name   = $dir.Name
            Path   = $dir.FullName
            Hooks  = $hooks
            Config = $config
        }
    }
}
