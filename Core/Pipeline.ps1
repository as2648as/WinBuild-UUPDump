# 流程檔 pipeline.psd1：依時機列出要執行的插件與重新開機點。流程檔有列出的插件才會執行。

<#
.SYNOPSIS
    讀取流程檔並對照插件檢查，回傳依時機整理的步驟。
.DESCRIPTION
    所有問題一次列出：先對未使用的插件入口發出警告，再把全部錯誤合併成一個例外。
    同一插件重複列出時照列執行。
.OUTPUTS
    有序字典：時機 → 步驟陣列。步驟為 Kind ('Plugin' 或 'Reboot')、Name、Entry (插件該時機的入口檔)、Plugin (插件本身)。
#>
function Get-WinBuildPipeline {
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Plugin
    )

    $fileName = Split-Path -Path $Path -Leaf
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "找不到流程檔 $Path"
    }
    try {
        # PowerShell 7 對語法錯誤的資料檔只發出非終止錯誤；-ErrorAction Stop 才會進入 catch。
        $data = Import-PowerShellDataFile -LiteralPath $Path -ErrorAction Stop
    }
    catch {
        throw "流程檔 $fileName 無法讀取：$($_.Exception.Message)"
    }

    $hookNames = Get-WinBuildHookName
    $plugins = @{}
    foreach ($item in $Plugin) { $plugins[$item.Name] = $item }

    $problems = New-Object System.Collections.Generic.List[string]
    foreach ($key in $data.Keys | Where-Object { $hookNames -notcontains $_ } | Sort-Object) {
        $problems.Add("未知的時機 '$key'，可用的時機：$($hookNames -join '、')")
    }

    $used = @{}
    $pipeline = [ordered]@{}
    foreach ($hook in $hookNames) {
        $steps = New-Object System.Collections.Generic.List[object]
        $index = 0
        $items = if ($data.ContainsKey($hook)) { @($data[$hook]) } else { @() }
        foreach ($item in $items) {
            $index++
            $where = "$hook 第 $index 步"
            if ($item -isnot [string]) {
                $problems.Add("${where}：步驟必須是插件名稱或 'reboot'")
            }
            elseif ($item -eq 'reboot') {
                if ($hook -eq 'FirstLogon') {
                    $steps.Add([PSCustomObject]@{ Kind = 'Reboot'; Name = 'reboot'; Entry = $null; Plugin = $null })
                }
                else {
                    $problems.Add("${where}：reboot 只能用在 FirstLogon (建置主機不能重開機；Setup 期間 Windows 禁止重開機；PerUser 會打斷使用者登入)")
                }
            }
            elseif (-not $plugins.ContainsKey($item)) {
                $problems.Add("${where}：找不到插件 '$item'")
            }
            elseif (-not $plugins[$item].Hooks.Contains($hook)) {
                $problems.Add("${where}：插件 '$($plugins[$item].Name)' 沒有 $hook 入口 ($hook.ps1 或 $hook.psd1)")
            }
            else {
                $found = $plugins[$item]
                $used["$($found.Name)|$hook"] = $true
                $steps.Add([PSCustomObject]@{ Kind = 'Plugin'; Name = $found.Name; Entry = $found.Hooks[$hook]; Plugin = $found })
            }
        }
        $pipeline[$hook] = $steps.ToArray()
    }

    foreach ($item in $Plugin) {
        $unused = @($item.Hooks.Keys | Where-Object { -not $used.ContainsKey("$($item.Name)|$_") })
        if ($unused.Count -eq $item.Hooks.Count) {
            Write-Warning "插件 '$($item.Name)' 沒有列在流程檔中，不會執行"
        }
        else {
            foreach ($hook in $unused) {
                Write-Warning "插件 '$($item.Name)' 的 $hook 入口沒有列在流程檔中，不會執行"
            }
        }
    }

    if ($problems.Count -gt 0) {
        $lines = $problems | ForEach-Object { "  - $_" }
        throw (@("流程檔 $fileName 有 $($problems.Count) 個問題：") + $lines) -join [Environment]::NewLine
    }

    return $pipeline
}

<#
.SYNOPSIS
    把流程整理成文字，每個有步驟的時機一行，標示執行位置與重新開機點。
#>
function Format-WinBuildPipeline {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Pipeline
    )

    $buildHostHooks = 'Offline', 'Iso'
    foreach ($hook in $Pipeline.Keys) {
        $steps = @($Pipeline[$hook])
        if ($steps.Count -eq 0) { continue }

        $where = if ($buildHostHooks -contains $hook) { '[建置主機]' } else { '[目標機]  ' }
        $names = $steps | ForEach-Object { if ($_.Kind -eq 'Reboot') { '⟳ 重新開機' } else { $_.Name } }
        '{0} {1,-10} {2}' -f $where, $hook, ($names -join ' → ')
    }
}
