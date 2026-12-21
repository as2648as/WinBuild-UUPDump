# 目標機執行期：Setup、FirstLogon、PerUser 時機的執行器，以及插件可用的函式。需相容 Windows PowerShell 5.1。
# 部署在 C:\ProgramData\WinBuild\：Runtime\ (本模組與入口腳本)、Core\ (插件探索、流程檔、步驟執行)、
# Plugins\、pipeline.psd1 (只含目標機時機)、Logs\、State\。

foreach ($file in 'Plugin', 'Pipeline', 'Runner') {
    . (Join-Path (Split-Path -Path $PSScriptRoot -Parent) "Core\$file.ps1")
}

# 插件腳本在本模組的工作階段狀態中執行 (由 Invoke-WinBuildStep 呼叫)，從插件呼叫的函式裡 $script: 會解析到插件腳本的範圍，
# 因此供插件呼叫的函式不可依賴 $script: 變數；以下兩個只由執行器內部使用。
$script:FirstLogonTaskName = 'WinBuild-FirstLogon'
$script:ResumeShortcutName = 'WinBuild 繼續.lnk'

function Get-WinBuildRuntimePath {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][ValidateSet('Root', 'Runtime', 'Plugins', 'Pipeline', 'Logs', 'State')][string]$Name)

    # 執行期資料根目錄 (流程檔、插件、記錄、狀態) 是本模組所在 Runtime\ 的上一層；函式內的 $PSScriptRoot 固定是本模組的位置。
    $root = Split-Path -Path $PSScriptRoot -Parent
    switch ($Name) {
        'Root' { $root }
        'Runtime' { Join-Path $root 'Runtime' }
        'Plugins' { Join-Path $root 'Plugins' }
        'Pipeline' { Join-Path $root 'pipeline.psd1' }
        'Logs' { Join-Path $root 'Logs' }
        'State' { Join-Path $root 'State' }
    }
}

<#
.SYNOPSIS
    寫入執行期記錄 Logs\winbuild.log。
#>
function Write-WinBuildLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO',
        [string]$Source = 'WinBuild'
    )

    $dir = Get-WinBuildRuntimePath -Name Logs
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1,-5}] [{2}] {3}' -f (Get-Date), $Level, $Source, $Message
    Add-Content -LiteralPath (Join-Path $dir 'winbuild.log') -Value $line -Encoding UTF8
}

<#
.SYNOPSIS
    等使用者桌面出現：有 explorer，且首次登入動畫 (FirstLogonAnim)、隱私設定頁 (WWAHost) 與 userinit 都已結束。
    逾時記錄警告並回傳 $false。
.DESCRIPTION
    首次登入時 explorer 在「正在為您做好準備」動畫期間就已啟動；新帳戶在動畫後還有隱私設定頁 (由 WWAHost 顯示)。
    實測 FirstLogonAnim 在動畫結束時結束；userinit 與 WWAHost 在隱私設定頁前後結束，先後不一定，所以三者都要等。
    WWAHost 也可能是其他應用程式，最多等到逾時。
#>
function Wait-WinBuildDesktop {
    [CmdletBinding()]
    [OutputType([bool])]
    param([int]$TimeoutSeconds = 180)

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $waited = $false
    while ($true) {
        $processes = @(Get-Process -Name explorer, userinit, FirstLogonAnim, WWAHost -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -gt 0 })
        $hasShell = @($processes | Where-Object { $_.Name -eq 'explorer' }).Count -gt 0
        $starting = @($processes | Where-Object { $_.Name -ne 'explorer' }).Count -gt 0
        if ($hasShell -and -not $starting) {
            # 剛結束時桌面還在繪製，稍等再顯示。
            if ($waited) { Start-Sleep -Seconds 3 }
            return $true
        }
        if ((Get-Date) -ge $deadline) {
            Write-WinBuildLog -Message "等待桌面出現逾時 ($TimeoutSeconds 秒)，直接顯示通知" -Level WARN
            return $false
        }
        $waited = $true
        Start-Sleep -Seconds 2
    }
}

function Send-WinBuildMessage([string]$Session, [int]$Seconds, [string]$Text) {
    & msg.exe $Session "/TIME:$Seconds" $Text 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-WinBuildLog -Message "msg.exe 傳送失敗 (結束碼 $LASTEXITCODE)" -Level WARN }
}

<#
.SYNOPSIS
    等桌面出現後以訊息視窗通知登入的使用者 (msg.exe)，$Seconds 秒後自動關閉。
.DESCRIPTION
    -Detached 改由隱藏的背景程序等待並顯示，立即返回；用在桌面出現前就會執行的地方 (例如 Active Setup 呼叫的 PerUser)，
    在原地等待會卡住登入。
#>
function Show-WinBuildNotice {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Text,
        [int]$Seconds = 60,
        [string]$Session = '*',
        [switch]$Detached
    )

    # msg.exe 以命令列傳遞訊息的長度上限。
    $maxLength = 255
    if ($Text.Length -gt $maxLength) { $Text = $Text.Substring(0, $maxLength - 1) + '…' }

    if ($Detached) {
        $module = Join-Path (Get-WinBuildRuntimePath -Name Runtime) 'WinBuild.Runtime.psm1'
        $command = "Import-Module '{0}'; Show-WinBuildNotice -Text '{1}' -Seconds {2} -Session '{3}'" -f
            ($module -replace "'", "''"), ($Text -replace "'", "''"), $Seconds, ($Session -replace "'", "''")
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
        Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -WindowStyle Hidden `
            -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand $encoded"
        return
    }

    Wait-WinBuildDesktop | Out-Null
    Write-WinBuildLog -Message "通知：$($Text -replace "`r?`n", ' / ')"
    Send-WinBuildMessage -Session $Session -Seconds $Seconds -Text $Text
}

<#
.SYNOPSIS
    讀取插件狀態 (State\plugin-<名稱>.json)；沒有時回傳 $null。
#>
function Get-WinBuildPluginState {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Name)

    $path = Join-Path (Get-WinBuildRuntimePath -Name State) "plugin-$Name.json"
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
}

<#
.SYNOPSIS
    保存插件狀態 (State\plugin-<名稱>.json)，例如已完成的項目，供重跑時略過。
#>
function Save-WinBuildPluginState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)]$State
    )

    $dir = Get-WinBuildRuntimePath -Name State
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $State | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $dir "plugin-$Name.json") -Encoding UTF8
}

<#
.SYNOPSIS
    目前互動登入的使用者 (網域\帳號)；沒有人登入時回傳 $null。
.DESCRIPTION
    登入後使用者資訊可能稍晚出現，最多等待 2 分鐘。
#>
function Get-WinBuildInteractiveUser {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $deadline = (Get-Date).AddMinutes(2)
    do {
        $user = (Get-CimInstance -ClassName Win32_ComputerSystem).UserName
        if ($user) { break }
        Start-Sleep -Seconds 5
    } while ((Get-Date) -lt $deadline)
    return $user
}

# OOBE 期間 Windows 以暫時帳戶 defaultuser0 登入，同樣會觸發登入排程與 Active Setup；這時不執行插件。
function Test-WinBuildOobeUser([string]$User) {
    $User -match '(^|\\)defaultuser\d+$'
}

# 最近一次開機時間 (Unix 秒)。
function Get-WinBuildLastBootTime {
    [CmdletBinding()]
    [OutputType([long])]
    param()

    ([DateTimeOffset](Get-CimInstance -ClassName Win32_OperatingSystem).LastBootUpTime).ToUnixTimeSeconds()
}

function Invoke-WinBuildReboot {
    [CmdletBinding()]
    param([string]$Reason = 'WinBuild 首次登入設定需要重新開機')

    Write-WinBuildLog -Message '立即重新開機'
    & shutdown.exe /r /t 0 /d p:4:1 /c $Reason 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-WinBuildLog -Message "shutdown.exe 結束碼 $LASTEXITCODE，重新開機未執行；下次登入時會再嘗試" -Level WARN
    }
}

# 註冊首次登入排程：任何使用者登入時以 SYSTEM 執行首次登入執行器，直到全部完成後自我移除。
function Register-WinBuildFirstLogonTask {
    [CmdletBinding()]
    param()

    $script = Join-Path (Get-WinBuildRuntimePath -Name Runtime) 'Invoke-WinBuildFirstLogon.ps1'
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script`""
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
    Register-ScheduledTask -TaskName $script:FirstLogonTaskName -Action $action -Trigger (New-ScheduledTaskTrigger -AtLogOn) `
        -Principal $principal -Settings $settings -Force | Out-Null
}

function Unregister-WinBuildFirstLogonTask {
    [CmdletBinding()]
    param()

    Unregister-ScheduledTask -TaskName $script:FirstLogonTaskName -Confirm:$false -ErrorAction SilentlyContinue
}

# 公用桌面上的「WinBuild 繼續」捷徑：首次登入流程失敗時建立，修正後雙擊即可從失敗的步驟繼續。
function Add-WinBuildResumeShortcut {
    [CmdletBinding()]
    param()

    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut((Join-Path "$env:PUBLIC\Desktop" $script:ResumeShortcutName))
    $shortcut.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $shortcut.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path (Get-WinBuildRuntimePath -Name Runtime) 'Resume-WinBuildFirstLogon.ps1')`""
    $shortcut.Description = '修正問題後，從失敗的步驟繼續 WinBuild 首次登入設定'
    $shortcut.Save()
}

function Clear-WinBuildResumeShortcut {
    [CmdletBinding()]
    param()

    Remove-Item -LiteralPath (Join-Path "$env:PUBLIC\Desktop" $script:ResumeShortcutName) -Force -ErrorAction SilentlyContinue
}

<#
.SYNOPSIS
    以目前登入使用者的身分 (最高權限、互動工作階段) 執行 PowerShell 腳本並等待完成，回傳結束碼。
.DESCRIPTION
    供以 SYSTEM 執行的插件使用，例如 winget 不支援在 SYSTEM 下執行。透過一次性排程工作達成，完成後移除。
#>
function Invoke-WinBuildAsUser {
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$ArgumentList = '',
        [string]$TaskName = 'WinBuild-AsUser'
    )

    $user = Get-WinBuildInteractiveUser
    if (-not $user -or (Test-WinBuildOobeUser $user)) { throw '找不到登入的使用者，無法以使用者身分執行' }

    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$FilePath`" $ArgumentList"
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
    Register-ScheduledTask -TaskName $TaskName -Action $action -Principal $principal -Settings $settings -Force | Out-Null
    try {
        Start-ScheduledTask -TaskName $TaskName
        Write-WinBuildLog -Message "以 $user 身分執行 $FilePath，等待完成…"
        do {
            Start-Sleep -Seconds 5
            $state = (Get-ScheduledTask -TaskName $TaskName).State
        } while ($state -eq 'Running' -or $state -eq 'Queued')
        return [int](Get-ScheduledTaskInfo -TaskName $TaskName).LastTaskResult
    }
    finally {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    }
}

# 讀取目標機流程檔；插件或流程有問題時擲出例外，警告寫入記錄。
function Read-WinBuildTargetPipeline {
    [CmdletBinding()]
    param()

    $warnings = $null
    $plugins = @(Find-WinBuildPlugin -Path (Get-WinBuildRuntimePath -Name Plugins) -WarningVariable +warnings -WarningAction SilentlyContinue)
    $pipeline = Get-WinBuildPipeline -Path (Get-WinBuildRuntimePath -Name Pipeline) -Plugin $plugins -WarningVariable +warnings -WarningAction SilentlyContinue
    foreach ($warning in @($warnings)) { Write-WinBuildLog -Message "$warning" -Level WARN }
    return $pipeline
}

# 目標機插件收到的執行資訊 (另含執行器加上的 Plugin、PluginDir、Config、Hook)。
function Get-WinBuildTargetContext([string]$User) {
    @{ RuntimeRoot = (Get-WinBuildRuntimePath -Name Root); User = $User }
}

# 執行某個時機的全部插件，插件輸出寫入記錄。
function Invoke-WinBuildTargetHook([System.Collections.IDictionary]$Pipeline, [string]$Hook, [string]$User) {
    Invoke-WinBuildHook -Pipeline $Pipeline -Hook $Hook -Context (Get-WinBuildTargetContext -User $User) |
        ForEach-Object { Write-WinBuildLog -Message "$_" -Source $Hook }
}

<#
.SYNOPSIS
    Setup 時機執行器 (SetupComplete.cmd 以 SYSTEM 呼叫一次)。
.DESCRIPTION
    執行 Setup 插件，有 FirstLogon 步驟時註冊首次登入排程。不擲出例外也不重新開機 (Setup 期間禁止)；
    失敗記錄在 State\setup.json，首次登入時暫停並通知使用者。
#>
function Invoke-WinBuildSetupRunner {
    [CmdletBinding()]
    param()

    Write-WinBuildLog -Message 'Setup 時機開始' -Source 'Setup'
    try {
        $pipeline = Read-WinBuildTargetPipeline
    }
    catch {
        Write-WinBuildLog -Message "流程檔讀取失敗：$($_.Exception.Message)" -Level ERROR -Source 'Setup'
        return
    }

    try {
        Invoke-WinBuildTargetHook -Pipeline $pipeline -Hook 'Setup' -User 'SYSTEM'
        Write-WinBuildLog -Message 'Setup 時機完成' -Source 'Setup'
    }
    catch {
        Write-WinBuildLog -Message $_.Exception.Message -Level ERROR -Source 'Setup'
        $dir = Get-WinBuildRuntimePath -Name State
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        @{ Error = $_.Exception.Message } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'setup.json') -Encoding UTF8
    }

    if (@($pipeline['FirstLogon']).Count -gt 0) {
        Register-WinBuildFirstLogonTask
        Write-WinBuildLog -Message '已註冊首次登入排程' -Source 'Setup'
    }
}

function Read-WinBuildFirstLogonState {
    $path = Join-Path (Get-WinBuildRuntimePath -Name State) 'firstlogon.json'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        return Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    [PSCustomObject]@{ Index = 0; Status = 'Pending'; RebootAt = $null; LastError = $null }
}

function Save-WinBuildFirstLogonState($State) {
    $dir = Get-WinBuildRuntimePath -Name State
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $State | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir 'firstlogon.json') -Encoding UTF8
}

# 記錄失敗、暫停流程並提示使用者修正後以桌面捷徑繼續。
function Suspend-WinBuildFirstLogon($State, [string]$Message) {
    $State.Status = 'Failed'
    $State.LastError = $Message
    Save-WinBuildFirstLogonState $State
    Write-WinBuildLog -Message $Message -Level ERROR -Source 'FirstLogon'
    Add-WinBuildResumeShortcut
    Show-WinBuildNotice -Seconds 86400 -Text "[WinBuild] 首次登入設定已暫停：$Message`r`n修正後雙擊桌面「WinBuild 繼續」。記錄：$(Get-WinBuildRuntimePath -Name Logs)"
}

<#
.SYNOPSIS
    首次登入執行器：依流程逐步執行 FirstLogon 插件，回傳 Waiting、Rebooting、Failed 或 Completed。
.DESCRIPTION
    進度保存在 State\firstlogon.json。reboot 步驟先保存進度再重新開機；下次登入確認確實重開過才繼續，否則再次重新開機。
    步驟失敗時暫停 (不再自動執行)，以 Resume-WinBuildFirstLogon 重設後從失敗的步驟重跑。全部完成後移除排程。
#>
function Invoke-WinBuildFirstLogonRunner {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $user = Get-WinBuildInteractiveUser
    if (-not $user -or (Test-WinBuildOobeUser $user)) {
        Write-WinBuildLog -Message '目前沒有使用者登入或為 OOBE 暫時帳戶，等使用者登入後再執行' -Source 'FirstLogon'
        return 'Waiting'
    }

    $state = Read-WinBuildFirstLogonState
    $setupPath = Join-Path (Get-WinBuildRuntimePath -Name State) 'setup.json'
    if ($state.Status -ne 'Failed' -and (Test-Path -LiteralPath $setupPath -PathType Leaf)) {
        $setupError = (Get-Content -LiteralPath $setupPath -Raw -Encoding UTF8 | ConvertFrom-Json).Error
        Suspend-WinBuildFirstLogon $state "Setup 時機失敗：$setupError"
        return 'Failed'
    }

    if ($state.RebootAt) {
        if ((Get-WinBuildLastBootTime) -ge [long]$state.RebootAt) {
            Write-WinBuildLog -Message '已完成排定的重新開機' -Source 'FirstLogon'
            $state.RebootAt = $null
            Save-WinBuildFirstLogonState $state
        }
        else {
            Write-WinBuildLog -Message '上次排定的重新開機沒有發生，再次重新開機' -Level WARN -Source 'FirstLogon'
            Invoke-WinBuildReboot
            return 'Rebooting'
        }
    }
    if ($state.Status -eq 'Failed') {
        Write-WinBuildLog -Message "流程已暫停 ($($state.LastError))，等待使用者繼續" -Source 'FirstLogon'
        return 'Failed'
    }

    try {
        $steps = @((Read-WinBuildTargetPipeline)['FirstLogon'])
    }
    catch {
        Suspend-WinBuildFirstLogon $state "流程檔讀取失敗：$($_.Exception.Message)"
        return 'Failed'
    }
    $context = Get-WinBuildTargetContext -User $user
    if ($state.Index -lt $steps.Count) {
        Show-WinBuildNotice -Text "[WinBuild] 首次登入設定進行中 (第 $($state.Index + 1)/$($steps.Count) 步)，完成前請勿關機。"
    }

    while ($state.Index -lt $steps.Count) {
        $step = $steps[$state.Index]
        $label = "第 $($state.Index + 1)/$($steps.Count) 步"
        if ($step.Kind -eq 'Reboot') {
            $state.Index = $state.Index + 1
            $state.RebootAt = [DateTimeOffset]::Now.ToUnixTimeSeconds()
            $state.Status = 'Pending'
            Save-WinBuildFirstLogonState $state
            Show-WinBuildNotice -Seconds 15 -Text "[WinBuild] $label：即將重新開機，登入後會自動繼續。"
            Invoke-WinBuildReboot
            return 'Rebooting'
        }

        $state.Status = 'Running'
        Save-WinBuildFirstLogonState $state
        Write-WinBuildLog -Message "$label：$($step.Name)" -Source 'FirstLogon'
        try {
            Invoke-WinBuildStep -Step $step -Hook 'FirstLogon' -Context $context |
                ForEach-Object { Write-WinBuildLog -Message "$_" -Source $step.Name }
        }
        catch {
            Suspend-WinBuildFirstLogon $state $_.Exception.Message
            return 'Failed'
        }
        $state.Index = $state.Index + 1
        Save-WinBuildFirstLogonState $state
    }

    $state.Status = 'Completed'
    Save-WinBuildFirstLogonState $state
    Unregister-WinBuildFirstLogonTask
    Clear-WinBuildResumeShortcut
    Write-WinBuildLog -Message '首次登入設定全部完成' -Source 'FirstLogon'
    Show-WinBuildNotice -Seconds 86400 -Text '[WinBuild] 首次登入設定全部完成，可以開始使用。'
    return 'Completed'
}

<#
.SYNOPSIS
    把暫停的首次登入流程重設為待執行 (從失敗的步驟重跑)，並清除 Setup 失敗記錄。
#>
function Resume-WinBuildFirstLogon {
    [CmdletBinding()]
    param()

    $state = Read-WinBuildFirstLogonState
    $state.Status = 'Pending'
    $state.LastError = $null
    Save-WinBuildFirstLogonState $state
    Remove-Item -LiteralPath (Join-Path (Get-WinBuildRuntimePath -Name State) 'setup.json') -Force -ErrorAction SilentlyContinue
    Write-WinBuildLog -Message '使用者要求繼續首次登入設定' -Source 'FirstLogon'
}

# Active Setup 會記下目前使用者已執行過；有插件失敗時移除該記錄，讓下次登入重試。
function Clear-WinBuildPerUserMark {
    [CmdletBinding()]
    param()

    Remove-Item -LiteralPath "HKCU:\Software\Microsoft\Active Setup\Installed Components\$(Get-WinBuildActiveSetupId)" -Recurse -Force -ErrorAction SilentlyContinue
}

<#
.SYNOPSIS
    PerUser 時機執行器 (Active Setup 在每位使用者首次登入時以該使用者身分呼叫)。
.DESCRIPTION
    各插件互不相依：某個插件失敗時記錄後繼續執行其餘插件。有失敗時通知使用者並清除 Active Setup 記錄，
    下次登入全部重跑 (插件須可重複執行)。不擲出例外。
#>
function Invoke-WinBuildPerUserRunner {
    [CmdletBinding()]
    param([string]$UserName = $env:USERNAME)

    if (Test-WinBuildOobeUser $UserName) { return }
    $failures = @()
    try {
        $pipeline = Read-WinBuildTargetPipeline
        $context = Get-WinBuildTargetContext -User $UserName
        foreach ($step in @($pipeline['PerUser'])) {
            try {
                Invoke-WinBuildStep -Step $step -Hook 'PerUser' -Context $context |
                    ForEach-Object { Write-WinBuildLog -Message "$_" -Source 'PerUser' }
            }
            catch {
                $failures += $_.Exception.Message
                Write-WinBuildLog -Message "$UserName 的使用者設定失敗：$($_.Exception.Message)" -Level ERROR -Source 'PerUser'
            }
        }
    }
    catch {
        $failures += $_.Exception.Message
        Write-WinBuildLog -Message "$UserName 的使用者設定失敗：$($_.Exception.Message)" -Level ERROR -Source 'PerUser'
    }

    if ($failures.Count -eq 0) {
        Write-WinBuildLog -Message "$UserName 的使用者設定完成" -Source 'PerUser'
        return
    }
    Clear-WinBuildPerUserMark
    # PerUser 由 Active Setup 在桌面出現前執行，通知交給背景程序等桌面出現後再顯示。
    Show-WinBuildNotice -Session $UserName -Detached -Text "[WinBuild] 使用者設定失敗，下次登入會重試：$($failures -join '；')"
}

Export-ModuleMember -Function Get-WinBuildRuntimePath, Write-WinBuildLog, Wait-WinBuildDesktop, Show-WinBuildNotice, Get-WinBuildPluginState, Save-WinBuildPluginState,
    Get-WinBuildInteractiveUser, Invoke-WinBuildAsUser, Invoke-WinBuildSetupRunner, Invoke-WinBuildFirstLogonRunner, Resume-WinBuildFirstLogon,
    Invoke-WinBuildPerUserRunner
