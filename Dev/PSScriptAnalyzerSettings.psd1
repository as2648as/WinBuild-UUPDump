# PSScriptAnalyzer 規則，由 `.\dev.ps1 -Lint` 使用。
# 相容性規則 (PSUseCompatible*) 鎖定 Windows PowerShell 5.1：目標機只有 5.1。
# 檔案開頭宣告 `#Requires -Version 7` 以上者只在建置端執行，dev.ps1 會對其停用相容性規則。
@{
    Severity     = @('Error', 'Warning')
    ExcludeRules = @(
        # 互動式主控台工具以 Write-Host 呈現畫面
        'PSAvoidUsingWriteHost'
    )
    Rules        = @{
        PSUseCompatibleSyntax   = @{
            Enable         = $true
            TargetVersions = @('5.1')
        }
        PSUseCompatibleCommands = @{
            Enable         = $true
            TargetProfiles = @('win-48_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework')
            # 相容性設定檔只認得 Windows 內建的 Pester 3.4；本專案使用 .tools\ 的 Pester 6。
            IgnoreCommands = @(
                'Invoke-Pester', 'New-PesterConfiguration'
                'Describe', 'Context', 'It', 'BeforeDiscovery', 'BeforeAll', 'BeforeEach', 'AfterAll', 'AfterEach'
                'Mock', 'Should', 'InModuleScope'
            )
        }
        PSUseCompatibleTypes    = @{
            Enable         = $true
            TargetProfiles = @('win-48_x64_10.0.17763.0_5.1.17763.316_x64_4.0.30319.42000_framework')
        }
    }
}
