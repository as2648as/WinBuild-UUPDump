# 驗證 winget 同時安裝排程、範圍改用、失敗重試、安裝位置，以及桌面清單腳本內容。
BeforeAll {
    . (Join-Path $PSScriptRoot 'Winget.Helpers.ps1')

    # 假的 winget 程序：被查詢 $Polls 次後才結束，結束碼由 $script:ExitCodes 依 id 與範圍決定。
    function Get-FakeProcess([string]$Id, [bool]$MachineScope) {
        $key = '{0}|{1}' -f $Id, $(if ($MachineScope) { 'machine' } else { 'user' })
        $codes = $script:ExitCodes[$key]
        if ($codes -is [System.Collections.IList]) {
            $code = $codes[0]
            if ($codes.Count -gt 1) { $script:ExitCodes[$key] = @($codes | Select-Object -Skip 1) }
        }
        elseif ($null -ne $codes) { $code = $codes }
        else { $code = 0 }
        $process = [PSCustomObject]@{ Id = $Id; Remaining = 2; ExitCode = $code }
        $process | Add-Member -MemberType ScriptProperty -Name HasExited -Value { $this.Remaining--; $this.Remaining -lt 0 }
        $script:Processes.Add($process)
        $process
    }

    # 命令列中 --location 的值；沒有指定時回傳 $null。
    function Get-LocationArgument([string]$CommandLine) {
        $match = [regex]::Match($CommandLine, '--location "([^"]*)"')
        if ($match.Success) { return $match.Groups[1].Value }
        return $null
    }
}

Describe 'Install-WingetPackage 同時安裝' -Tag Target {
    BeforeEach {
        $script:ExitCodes = @{}
        $script:Processes = [System.Collections.Generic.List[object]]::new()
        $script:Started = [System.Collections.Generic.List[object]]::new()
        $script:PeakRunning = 0
        Mock Invoke-WingetInstallProcess {
            $running = @($script:Processes | Where-Object { $_.Remaining -ge 0 }).Count + 1
            if ($running -gt $script:PeakRunning) { $script:PeakRunning = $running }
            $script:Started.Add([PSCustomObject]@{ Id = $Id; MachineScope = [bool]$MachineScope; Running = $running })
            Get-FakeProcess -Id $Id -MachineScope ([bool]$MachineScope)
        }
        $installArgs = @{ Winget = 'winget.exe'; LogDirectory = (Join-Path $TestDrive 'logs'); PollMilliseconds = 1; StaggerMilliseconds = 0 }
    }

    It '同時執行的安裝不超過上限，結果依清單順序回傳' {
        $results = @(Install-WingetPackage @installArgs -Id 'A', 'B', 'C', 'D', 'E' -MaxParallel 3)

        $script:PeakRunning | Should-Be 3
        @($results.id) | Should-BeCollection @('A', 'B', 'C', 'D', 'E')
        @($results | Where-Object ok).Count | Should-Be 5
    }

    It '沒有電腦範圍安裝程式時改用預設範圍重新安裝' {
        $script:ExitCodes['B|machine'] = -1978335216

        $results = @(Install-WingetPackage @installArgs -Id 'A', 'B')

        @($script:Started | Where-Object Id -EQ 'B' | ForEach-Object MachineScope) | Should-BeCollection @($true, $false)
        ($results | Where-Object id -EQ 'B').ok | Should-BeTrue
    }

    It '失敗的套件等其他安裝結束後單獨重試一次' {
        $script:ExitCodes['B|machine'] = @(1, 0)

        $results = @(Install-WingetPackage @installArgs -Id 'A', 'B', 'C')

        $retry = @($script:Started | Where-Object Id -EQ 'B')[1]
        $retry.Running | Should-Be 1
        ($results | Where-Object id -EQ 'B').ok | Should-BeTrue
    }

    It '重試仍失敗時回報失敗與結束碼' {
        $script:ExitCodes['B|machine'] = @(1, 5)

        $results = @(Install-WingetPackage @installArgs -Id 'A', 'B')

        @($script:Started | Where-Object Id -EQ 'B').Count | Should-Be 2
        $failed = $results | Where-Object id -EQ 'B'
        $failed.ok | Should-BeFalse
        $failed.exitCode | Should-Be 5
    }

    It '找不到套件識別碼時不重試並說明原因' {
        $script:ExitCodes['X|machine'] = -1978335212

        $results = @(Install-WingetPackage @installArgs -Id 'X')

        @($script:Started).Count | Should-Be 1
        $results[0].ok | Should-BeFalse
        $results[0].message | Should-Be '找不到此套件識別碼'
    }

    It '清單重複或空白的項目只安裝一次' {
        $results = @(Install-WingetPackage @installArgs -Id 'A', ' ', 'a', 'B', '')

        @($script:Started.Id) | Should-BeCollection @('A', 'B')
        @($results.id) | Should-BeCollection @('A', 'B')
    }

    It '每完成一個套件回報進度' {
        $script:Messages = [System.Collections.Generic.List[string]]::new()

        Install-WingetPackage @installArgs -Id 'A', 'B' -OnStatus { param($Message, $Level) $script:Messages.Add("$Level $Message") } | Out-Null

        @($script:Messages | Where-Object { $_ -like 'INFO `[?/2`] *安裝成功*' }).Count | Should-Be 2
    }
}

Describe 'winget 安裝位置' -Tag Target {
    BeforeEach {
        $script:ExitCodes = @{}
        $script:Processes = [System.Collections.Generic.List[object]]::new()
        # 實際交給 winget 的命令列。
        $script:WingetCalls = [System.Collections.Generic.List[string]]::new()
        Mock Start-Process {
            $commandLine = $ArgumentList -join ' '
            $script:WingetCalls.Add($commandLine)
            $id = [regex]::Match($commandLine, '--id "([^"]+)"').Groups[1].Value
            Get-FakeProcess -Id $id -MachineScope ($commandLine -like '*--scope machine*')
        }
        $appRoot = Join-Path $TestDrive 'Apps'
        $gameRoot = Join-Path $TestDrive 'Games'
        $installArgs = @{
            Winget = 'winget.exe'; LogDirectory = (Join-Path $TestDrive 'logs'); PollMilliseconds = 1; StaggerMilliseconds = 0
            AppRoot = $appRoot; GameRoot = $gameRoot; Game = @('valve.steam', 'ppy.osu')
        }
    }

    It '遊戲清單內的套件_安裝到遊戲根目錄下的識別碼資料夾' {
        Install-WingetPackage @installArgs -Id 'Valve.Steam' | Out-Null

        Get-LocationArgument $script:WingetCalls[0] | Should-Be "$gameRoot\Valve.Steam"
    }

    It '一般套件_安裝到軟體根目錄下的識別碼資料夾' {
        Install-WingetPackage @installArgs -Id 'Git.Git' | Out-Null

        Get-LocationArgument $script:WingetCalls[0] | Should-Be "$appRoot\Git.Git"
    }

    It '設定資料夾名稱的套件_安裝到根目錄下的該名稱資料夾' {
        Install-WingetPackage @installArgs -Id 'Git.Git' -FolderName @{ 'git.git' = 'Git' } | Out-Null

        Get-LocationArgument $script:WingetCalls[0] | Should-Be "$appRoot\Git"
    }

    It '根目錄所在磁碟不存在_不指定安裝位置' {
        $missingDrive = [char[]](90..65) | Where-Object { -not (Test-Path -LiteralPath "$($_):\") } | Select-Object -First 1
        $installArgs.AppRoot = "$($missingDrive):\Program Files"

        Install-WingetPackage @installArgs -Id 'Git.Git' | Out-Null

        $script:WingetCalls[0] | Should-NotBeLikeString '*--location*'
    }

    It '根目錄留空_不指定安裝位置' {
        $installArgs.AppRoot = ''

        Install-WingetPackage @installArgs -Id 'Git.Git' | Out-Null

        $script:WingetCalls[0] | Should-NotBeLikeString '*--location*'
    }

    It '安裝失敗後重試_重試時不指定安裝位置' {
        $script:ExitCodes['Git.Git|machine'] = @(1, 0)

        Install-WingetPackage @installArgs -Id 'Git.Git' | Out-Null

        Get-LocationArgument $script:WingetCalls[0] | Should-Be "$appRoot\Git.Git"
        $script:WingetCalls[1] | Should-NotBeLikeString '*--location*'
    }

    It '沒有電腦範圍安裝程式_改用預設範圍時仍安裝到同一位置' {
        $script:ExitCodes['Git.Git|machine'] = -1978335216

        Install-WingetPackage @installArgs -Id 'Git.Git' | Out-Null

        $script:WingetCalls[1] | Should-NotBeLikeString '*--scope machine*'
        Get-LocationArgument $script:WingetCalls[1] | Should-Be "$appRoot\Git.Git"
    }

    It '開始安裝套件_進度訊息標示安裝位置' {
        $script:Messages = [System.Collections.Generic.List[string]]::new()

        Install-WingetPackage @installArgs -Id 'Git.Git' -OnStatus { param($Message) $script:Messages.Add($Message) } | Out-Null

        @($script:Messages | Where-Object { $_.Contains('開始安裝 Git.Git') -and $_.Contains("$appRoot\Git.Git") }).Count | Should-Be 1
    }
}

Describe '桌面安裝清單腳本' -Tag Target {
    BeforeEach {
        $installer = Join-Path $TestDrive 'installer.ps1'
        Set-Content -LiteralPath $installer -Encoding UTF8 -Value 'param([string[]]$Package, [string]$ListPath, [string]$AppRoot, [string]$GameRoot, [string[]]$Game, [hashtable]$FolderName) $global:WingetListCall = @{ Package = $Package; ListPath = $ListPath; AppRoot = $AppRoot; GameRoot = $GameRoot; Game = $Game; FolderName = $FolderName }'
        $listPath = Join-Path $TestDrive '安裝軟體清單.ps1'
        $global:WingetListCall = $null
    }

    AfterEach { Remove-Variable -Name WingetListCall -Scope Global -ErrorAction SilentlyContinue }

    It '執行清單腳本時把未註解的套件與自身路徑交給安裝程式' {
        $text = Get-WingetListScript -Package 'Git.Git', 'Microsoft.VisualStudioCode' -InstallerPath $installer
        $text = $text -replace "(?m)^(\s*)'Git\.Git'", '$1# ''Git.Git'''
        Set-Content -LiteralPath $listPath -Value $text -Encoding UTF8

        & $listPath

        @($global:WingetListCall.Package) | Should-BeCollection @('Microsoft.VisualStudioCode')
        $global:WingetListCall.ListPath | Should-Be $listPath
    }

    It '清單腳本含使用說明' {
        $text = Get-WingetListScript -Package 'Git.Git' -InstallerPath $installer

        $text | Should-BeLikeString '*行首加 #*'
    }

    It '使用者修改清單腳本的安裝根目錄與遊戲清單_安裝程式收到修改後的值' {
        $text = Get-WingetListScript -Package 'Git.Git' -AppRoot 'D:\Program Files' -GameRoot 'D:\Games' -Game 'Valve.Steam' -InstallerPath $installer
        $text = $text.Replace("`$AppRoot = 'D:\Program Files'", "`$AppRoot = 'E:\Apps'").Replace("`$GameRoot = 'D:\Games'", "`$GameRoot = ''")
        $text = $text.Replace("    'Valve.Steam'", "    'Valve.Steam'`r`n    'ppy.osu'")
        Set-Content -LiteralPath $listPath -Value $text -Encoding UTF8

        & $listPath

        $global:WingetListCall.AppRoot | Should-Be 'E:\Apps'
        $global:WingetListCall.GameRoot | Should-Be ''
        @($global:WingetListCall.Game) | Should-BeCollection @('Valve.Steam', 'ppy.osu')
    }

    It '使用者修改清單腳本的資料夾名稱_安裝程式收到修改後的名稱' {
        $text = Get-WingetListScript -Package 'Git.Git' -FolderName @{ 'Git.Git' = 'Git'; 'Example.Quote' = "It's" } -InstallerPath $installer
        $text = $text.Replace("'Git.Git' = 'Git'", "'Git.Git' = 'Git for Windows'")
        Set-Content -LiteralPath $listPath -Value $text -Encoding UTF8

        & $listPath

        $global:WingetListCall.FolderName['Git.Git'] | Should-Be 'Git for Windows'
        $global:WingetListCall.FolderName['Example.Quote'] | Should-Be "It's"
    }

    It '清單腳本_說明安裝位置的改法與留空的意思' {
        $text = Get-WingetListScript -Package 'Git.Git' -AppRoot 'D:\Program Files' -GameRoot 'D:\Games' -Game 'Valve.Steam' -InstallerPath $installer

        $text | Should-BeLikeString '*留空*預設位置*'
    }
}
