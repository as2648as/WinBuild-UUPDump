# winget 共用函式：首次登入工作程序與桌面「安裝軟體」腳本共用。需相容 Windows PowerShell 5.1。
function Get-WingetPackageResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][int]$ExitCode
    )

    $ok = $true
    switch ($ExitCode) {
        0 { $message = '安裝成功' }
        -1978335189 { $message = '已是最新版本' }
        -1978335135 { $message = '已安裝' }
        -1978334963 { $message = '已安裝其他版本' }
        -1978334967 { $message = '需重新開機以完成安裝' }
        -1978334965 { $message = '將重新開機以完成安裝' }
        -1978335212 {
            $ok = $false
            $message = '找不到此套件識別碼'
        }
        default {
            $ok = $false
            $message = '安裝失敗'
        }
    }

    [PSCustomObject]@{
        id       = $Id
        exitCode = $ExitCode
        ok       = $ok
        message  = $message
    }
}

function Test-WingetMachineScopeUnavailable {
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][int]$ExitCode)

    $ExitCode -eq -1978335216
}

# 目前使用者的 winget 執行檔 (App Installer 的執行別名)；沒有時回傳 $null。
function Get-WingetPath {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $alias -PathType Leaf) { return $alias }
    return $null
}

# 更新 winget 來源。同時安裝前先依序做一次，避免多個 winget 同時初始化來源。
function Sync-WingetSource {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Winget)

    & $Winget source update --name winget --disable-interactivity | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw ('更新 winget 來源失敗 (0x{0:X8})，請確認網路後重試' -f $LASTEXITCODE)
    }
}

# 套件的安裝位置：識別碼在 $Game 清單 (不分大小寫) 用 $GameRoot，否則用 $AppRoot，位置為「根目錄\資料夾名稱」。
# 資料夾名稱取自 $FolderName (識別碼 = 名稱)，沒有設定的套件使用識別碼。
# 根目錄留空或所在磁碟不存在時回傳 $null，由安裝程式決定位置。
function Get-WingetInstallLocation {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Id,
        [string]$AppRoot,
        [string]$GameRoot,
        [string[]]$Game,
        [hashtable]$FolderName
    )

    $root = $AppRoot
    foreach ($item in $Game) {
        if ("$item".Trim() -eq $Id) {
            $root = $GameRoot
            break
        }
    }
    if ([string]::IsNullOrWhiteSpace($root)) { return $null }
    $root = $root.Trim()
    $drive = [IO.Path]::GetPathRoot($root)
    if (-not $drive -or -not (Test-Path -LiteralPath $drive -PathType Container)) { return $null }
    $folder = $Id
    if ($FolderName -and -not [string]::IsNullOrWhiteSpace($FolderName[$Id])) { $folder = $FolderName[$Id].Trim() }
    Join-Path $root $folder
}

# 啟動一個 winget 安裝程序但不等待，輸出寫入 $LogPath。$Location 為空時不指定安裝位置。
function Invoke-WingetInstallProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Winget,
        [Parameter(Mandatory)][string]$Id,
        [switch]$MachineScope,
        [string]$Location,
        [Parameter(Mandatory)][string]$LogPath
    )

    $arguments = "install --id `"$Id`" --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity"
    if ($MachineScope) { $arguments += ' --scope machine' }
    if ($Location) { $arguments += " --location `"$Location`"" }
    $process = Start-Process -FilePath $Winget -ArgumentList $arguments -WindowStyle Hidden -PassThru `
        -RedirectStandardOutput $LogPath -RedirectStandardError "$LogPath.err"
    # 先取得程序控制代碼，程序結束後 ExitCode 才讀得到。
    $null = $process.Handle
    $process
}

<#
.SYNOPSIS
    同時安裝多個 winget 套件，依清單順序回傳每個套件的結果 (Get-WingetPackageResult)。
.DESCRIPTION
    最多 $MaxParallel 個 winget 同時執行：下載同時進行，安裝程式由 winget 與 Windows Installer 自行排隊 (一次一個)。
    上限預設 16，讓清單一開始就全部下載，小套件先下載完就先排進安裝，不必等大套件下載。
    先以電腦範圍安裝，套件沒有電腦範圍安裝程式時改用預設範圍 (安裝位置不變)。失敗的套件 (找不到識別碼除外) 等其他安裝都結束後，不指定安裝位置單獨重試一次。
    安裝位置見 Get-WingetInstallLocation：$Game 清單內的套件裝到 $GameRoot，其他裝到 $AppRoot，資料夾名稱取自 $FolderName。
    多個 winget 在同一瞬間啟動時偶爾會立即以 0x8A150001 結束且沒有輸出，因此每次啟動間隔 $StaggerMilliseconds。
    $OnStatus 收到 (訊息, 等級)，用於顯示進度與寫入記錄。
#>
function Install-WingetPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Winget,
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Id,
        [Parameter(Mandatory)][string]$LogDirectory,
        [ValidateRange(1, 16)][int]$MaxParallel = 16,
        [string]$AppRoot,
        [string]$GameRoot,
        [string[]]$Game,
        [hashtable]$FolderName,
        [scriptblock]$OnStatus = {},
        [int]$PollMilliseconds = 1000,
        [int]$StaggerMilliseconds = 3000
    )

    $ids = [System.Collections.Generic.List[string]]::new()
    foreach ($item in $Id) {
        if ([string]::IsNullOrWhiteSpace($item)) { continue }
        $item = $item.Trim()
        if (-not ($ids | Where-Object { $_ -eq $item })) { $ids.Add($item) }
    }
    New-Item -ItemType Directory -Force -Path $LogDirectory | Out-Null

    $pending = [System.Collections.Generic.List[object]]::new()
    foreach ($item in $ids) {
        $location = Get-WingetInstallLocation -Id $item -AppRoot $AppRoot -GameRoot $GameRoot -Game $Game -FolderName $FolderName
        $pending.Add([PSCustomObject]@{ Id = $item; MachineScope = $true; Location = $location; Retried = $false; Process = $null })
    }
    $running = [System.Collections.Generic.List[object]]::new()
    $results = @{}
    $total = $ids.Count

    while ($pending.Count -gt 0 -or $running.Count -gt 0) {
        # 重試的套件只在沒有其他安裝時執行。
        while ($pending.Count -gt 0 -and $running.Count -lt $MaxParallel -and (-not $pending[0].Retried -or $running.Count -eq 0)) {
            $job = $pending[0]
            $pending.RemoveAt(0)
            if ($running.Count -gt 0) { Start-Sleep -Milliseconds $StaggerMilliseconds }
            if ($job.MachineScope) { $scope = '電腦範圍' } else { $scope = '預設範圍' }
            if ($job.Location) { $where = "安裝到 $($job.Location)" } else { $where = '預設位置' }
            & $OnStatus "開始安裝 $($job.Id) ($scope，$where)" 'INFO'
            $logPath = Join-Path $LogDirectory "$($job.Id).log"
            $job.Process = Invoke-WingetInstallProcess -Winget $Winget -Id $job.Id -MachineScope:$job.MachineScope -Location $job.Location -LogPath $logPath
            $running.Add($job)
        }

        Start-Sleep -Milliseconds $PollMilliseconds
        foreach ($job in @($running)) {
            if (-not $job.Process.HasExited) { continue }
            [void]$running.Remove($job)
            $exitCode = [int]$job.Process.ExitCode
            $code = '0x{0:X8}' -f $exitCode

            if ($job.MachineScope -and (Test-WingetMachineScopeUnavailable -ExitCode $exitCode)) {
                & $OnStatus "$($job.Id) 沒有電腦範圍安裝程式，改用預設範圍安裝" 'INFO'
                $job.MachineScope = $false
                $pending.Insert(0, $job)
                continue
            }

            $result = Get-WingetPackageResult -Id $job.Id -ExitCode $exitCode
            if (-not $result.ok -and -not $job.Retried -and $exitCode -ne -1978335212) {
                & $OnStatus "$($job.Id) 安裝失敗 ($code)，其他安裝結束後以預設位置重試" 'WARN'
                $job.Retried = $true
                $job.Location = $null
                $pending.Add($job)
                continue
            }

            $results[$job.Id] = $result
            if ($result.ok) { $level = 'INFO' } else { $level = 'ERROR' }
            & $OnStatus ('[{0}/{1}] {2}：{3} ({4})' -f $results.Count, $total, $job.Id, $result.message, $code) $level
        }
    }

    foreach ($item in $ids) { $results[$item] }
}

<#
.SYNOPSIS
    產生桌面「安裝軟體清單.ps1」的內容：使用說明、套件清單、安裝位置，最後交給 $InstallerPath 安裝。
#>
function Get-WingetListScript {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Package,
        [string]$AppRoot,
        [string]$GameRoot,
        [string[]]$Game,
        [hashtable]$FolderName,
        [Parameter(Mandatory)][string]$InstallerPath
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('# WinBuild 安裝軟體清單：雙擊桌面「安裝軟體」捷徑，以系統管理員身分用 winget 同時安裝下列軟體。')
    $lines.Add('# 編輯方式：')
    $lines.Add('#   - 不想安裝的軟體，在該行行首加 # 註解掉。')
    $lines.Add('#   - 要新增軟體，加一行 ''套件識別碼''。識別碼可在命令列用 winget search 軟體名稱 查詢 (Id 欄)。')
    $lines.Add('#   - 已安裝的軟體會略過，可以重複執行。')
    $lines.Add('$Packages = @(')
    foreach ($item in $Package) {
        if (-not [string]::IsNullOrWhiteSpace($item)) { $lines.Add("    '$($item.Trim() -replace "'", "''")'") }
    }
    $lines.Add(')')
    $lines.Add('')
    $lines.Add('# 安裝位置：每個軟體裝到「根目錄\資料夾名稱」，例如 D:\Program Files\Git。')
    $lines.Add('#   - $AppRoot 是一般軟體的根目錄，$GameRoot 是 $Games 清單中遊戲的根目錄，改引號內的路徑即可。')
    $lines.Add('#   - 要把軟體裝到遊戲根目錄，在 $Games 加一行 ''套件識別碼''。')
    $lines.Add('#   - $FolderNames 是各軟體的資料夾名稱 (''套件識別碼'' = ''資料夾名稱'')，沒有列出的軟體用套件識別碼當資料夾名稱。')
    $lines.Add('#   - 根目錄留空 ('''') 或所在磁碟不存在時，裝到軟體的預設位置。')
    $lines.Add('#   - 安裝失敗後的重試不指定位置，裝到預設位置。')
    $lines.Add("`$AppRoot = '$("$AppRoot".Trim() -replace "'", "''")'")
    $lines.Add("`$GameRoot = '$("$GameRoot".Trim() -replace "'", "''")'")
    $lines.Add('$Games = @(')
    foreach ($item in $Game) {
        if (-not [string]::IsNullOrWhiteSpace($item)) { $lines.Add("    '$($item.Trim() -replace "'", "''")'") }
    }
    $lines.Add(')')
    $lines.Add('$FolderNames = @{')
    if ($FolderName) {
        foreach ($key in ($FolderName.Keys | Sort-Object)) {
            $lines.Add("    '$($key -replace "'", "''")' = '$("$($FolderName[$key])".Trim() -replace "'", "''")'")
        }
    }
    $lines.Add('}')
    $lines.Add('')
    $lines.Add('# 以下不需修改。')
    $lines.Add("& '$($InstallerPath -replace "'", "''")' -Package `$Packages -AppRoot `$AppRoot -GameRoot `$GameRoot -Game `$Games -FolderName `$FolderNames -ListPath `$PSCommandPath")
    ($lines -join "`r`n") + "`r`n"
}

# 所有使用者共用的桌面 (C:\Users\Public\Desktop)。
function Get-WingetDesktopPath {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    [Environment]::GetFolderPath('CommonDesktopDirectory')
}

# 建立以系統管理員身分執行 $ListPath 的捷徑。
function Add-WingetDesktopShortcut {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$ListPath
    )

    $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($Path)
    $shortcut.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $shortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$ListPath`""
    $shortcut.Description = '以 winget 安裝「安裝軟體清單」中的軟體'
    $shortcut.Save()

    # WScript.Shell 無法設定「以系統管理員身分執行」：直接設定 .lnk 標頭 LinkFlags (位移 0x14) 的 RunAsUser 位元 0x2000。
    $bytes = [IO.File]::ReadAllBytes($Path)
    $bytes[0x15] = $bytes[0x15] -bor 0x20
    [IO.File]::WriteAllBytes($Path, $bytes)
}
