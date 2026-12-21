#Requires -Version 7.4
# 部署目標機執行期到掛載的映像：C:\ProgramData\WinBuild\、SetupComplete.cmd 與 Active Setup。
# 目標機只拿到目標機時機 (Setup、FirstLogon、PerUser) 的流程與插件；建置端入口 (Offline.*、Iso.*) 與測試檔不部署。

# 目標機上執行期的位置。
$script:WinBuildRuntimeLivePath = 'C:\ProgramData\WinBuild'

function Get-WinBuildTargetHookName {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    'Setup', 'FirstLogon', 'PerUser'
}

# 由流程產生只含指定時機的流程檔內容。
function ConvertTo-WinBuildPipelineText {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$Pipeline,
        [Parameter(Mandatory)][string[]]$Hook
    )

    $lines = @('# 目標機流程檔：建置時由 pipeline.psd1 的目標機時機產生。', '@{')
    foreach ($name in $Hook) {
        $steps = @($Pipeline[$name] | ForEach-Object { "'" + ($_.Name -replace "'", "''") + "'" })
        if ($steps.Count -gt 0) { $lines += "    $name = @($($steps -join ', '))" }
    }
    $lines += '}'
    ($lines -join "`r`n") + "`r`n"
}

# 複製插件資料夾，排除建置端入口檔、測試檔與設定範本。
function Copy-WinBuildTargetPlugin([string]$Source, [string]$Destination) {
    $buildHostHooks = 'Offline', 'Iso'
    foreach ($file in Get-ChildItem -LiteralPath $Source -Recurse -File) {
        $relative = [System.IO.Path]::GetRelativePath($Source, $file.FullName)
        if ($file.Name -like '*.Tests.ps1' -or $file.Name -eq 'config.sample.psd1') { continue }
        $isEntry = $relative -eq $file.Name -and $file.Extension -in '.ps1', '.psd1' -and $buildHostHooks -contains $file.BaseName
        if ($isEntry) { continue }
        $target = Join-Path $Destination $relative
        New-Item -ItemType Directory -Force -Path (Split-Path -Path $target -Parent) | Out-Null
        Copy-Item -LiteralPath $file.FullName -Destination $target
    }
}

# 讓一般使用者可寫入 (PerUser 時機以使用者身分執行，需要寫入記錄與狀態)。
function Grant-WinBuildUserWrite([string]$Path) {
    New-Item -ItemType Directory -Force -Path $Path | Out-Null
    $acl = Get-Acl -LiteralPath $Path
    $users = [System.Security.Principal.SecurityIdentifier]::new('S-1-5-32-545')
    $acl.AddAccessRule([System.Security.AccessControl.FileSystemAccessRule]::new($users, 'Modify', 'ContainerInherit, ObjectInherit', 'None', 'Allow'))
    Set-Acl -LiteralPath $Path -AclObject $acl
}

<#
.SYNOPSIS
    把目標機執行期部署到掛載的映像；流程沒有目標機步驟時不做任何事。
.DESCRIPTION
    - C:\ProgramData\WinBuild\：Runtime\、Core\ (插件探索、流程檔、步驟執行)、用到的插件、目標機流程檔、Logs\ 與 State\ (使用者可寫入)。
    - 有 Setup 或 FirstLogon 步驟：SetupComplete.cmd 加一行呼叫 Setup 執行器 (保留映像原有內容)。
    - 有 PerUser 步驟：註冊 Active Setup，每位使用者首次登入時執行 PerUser 執行器。
#>
function Install-WinBuildRuntime {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$MountDir,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Pipeline
    )

    $hooks = @(Get-WinBuildTargetHookName)
    $steps = @($hooks | ForEach-Object { @($Pipeline[$_]) } | Where-Object { $_ })
    if ($steps.Count -eq 0) { return }

    $sourceRoot = Split-Path -Path $PSScriptRoot -Parent
    $destination = Join-Path $MountDir ($script:WinBuildRuntimeLivePath.Substring(3))
    if (Test-Path -LiteralPath $destination) { Remove-Item -LiteralPath $destination -Recurse -Force }
    Write-Host "部署目標機執行期到 $script:WinBuildRuntimeLivePath" -ForegroundColor Cyan

    Copy-WinBuildTargetPlugin -Source (Join-Path $sourceRoot 'Runtime') -Destination (Join-Path $destination 'Runtime')
    New-Item -ItemType Directory -Force -Path (Join-Path $destination 'Core') | Out-Null
    foreach ($file in 'Plugin.ps1', 'Pipeline.ps1', 'Runner.ps1') {
        Copy-Item -LiteralPath (Join-Path $sourceRoot "Core\$file") -Destination (Join-Path $destination "Core\$file")
    }
    foreach ($plugin in @($steps | Where-Object Kind -eq 'Plugin' | ForEach-Object Plugin | Sort-Object Name -Unique)) {
        Copy-WinBuildTargetPlugin -Source $plugin.Path -Destination (Join-Path $destination "Plugins\$($plugin.Name)")
    }
    [System.IO.File]::WriteAllText((Join-Path $destination 'pipeline.psd1'), (ConvertTo-WinBuildPipelineText -Pipeline $Pipeline -Hook $hooks), [System.Text.UTF8Encoding]::new($true))
    Grant-WinBuildUserWrite (Join-Path $destination 'Logs')
    Grant-WinBuildUserWrite (Join-Path $destination 'State')

    if (@($Pipeline['Setup']).Count + @($Pipeline['FirstLogon']).Count -gt 0) {
        $scripts = Join-Path $MountDir 'Windows\Setup\Scripts'
        New-Item -ItemType Directory -Force -Path $scripts | Out-Null
        $line = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"%ProgramData%\WinBuild\Runtime\Invoke-WinBuildSetup.ps1`"`r`n"
        [System.IO.File]::AppendAllText((Join-Path $scripts 'SetupComplete.cmd'), $line, [System.Text.UTF8Encoding]::new($false))
    }

    if (@($Pipeline['PerUser']).Count -gt 0) {
        $stub = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$script:WinBuildRuntimeLivePath\Runtime\Invoke-WinBuildPerUser.ps1`""
        Invoke-WinBuildRegistryData -MountDir $MountDir -Data @{
            registry = @(@{
                    hive   = 'Software'
                    path   = "Microsoft\Active Setup\Installed Components\$(Get-WinBuildActiveSetupId)"
                    values = @{ '(default)' = 'WinBuild PerUser'; StubPath = $stub; Version = '1,0,0,0' }
                })
        }
    }
}
