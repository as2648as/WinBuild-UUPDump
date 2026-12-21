# 驗證首次登入鉤子的使用者工作程序呼叫、結果判讀與 winget 結束碼決策。
BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\..\Runtime\WinBuild.Runtime.psm1') -Force
    . (Join-Path $PSScriptRoot 'Winget.Helpers.ps1')
    $workerPath = Join-Path $PSScriptRoot 'Invoke-WingetWorker.ps1'
}

Describe 'Winget 首次登入鉤子' -Tag Target {
    BeforeEach {
        $statePath = Join-Path $TestDrive 'State'
        $runtimeRoot = Join-Path $TestDrive 'WinBuild'
        $argumentPattern = '^-ResultPath "' + [regex]::Escape($statePath) + '\\winget-result-[0-9a-f]{32}\.json" -RuntimeRoot "' + [regex]::Escape($runtimeRoot) + '"$'
        $context = @{
            PluginDir = $PSScriptRoot
            RuntimeRoot = $runtimeRoot
            Config = @{ Packages = @('Good.Package', 'Bad.Package') }
        }
        Mock Get-WinBuildRuntimePath { $statePath }
        Mock Write-WinBuildLog {}
    }

    It '以使用者身分執行工作程序，全部成功時記錄完成' {
        Mock Invoke-WinBuildAsUser {
            $match = [regex]::Match($ArgumentList, '-ResultPath "([^"]+)"')
            if (-not $match.Success) { throw '缺少結果路徑' }
            Set-Content -LiteralPath $match.Groups[1].Value -Value '{"error":null,"packages":[{"id":"Good.Package","exitCode":0,"ok":true,"message":"安裝成功"},{"id":"Bad.Package","exitCode":0,"ok":true,"message":"安裝成功"}]}' -Encoding UTF8
            0
        }

        & (Join-Path $PSScriptRoot 'FirstLogon.ps1') -Context $context

        Should-Invoke Invoke-WinBuildAsUser -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq $workerPath -and $ArgumentList -match $argumentPattern
        }
        Should-Invoke Write-WinBuildLog -ParameterFilter {
            $Source -eq 'Winget' -and $Message -like '*Good.Package* OK*'
        }
        Should-Invoke Write-WinBuildLog -ParameterFilter {
            $Source -eq 'Winget' -and $Message -like '*全部安裝完成*'
        }
    }

    It '有套件失敗時擲出失敗套件清單' {
        Mock Invoke-WinBuildAsUser {
            $match = [regex]::Match($ArgumentList, '-ResultPath "([^"]+)"')
            if (-not $match.Success) { throw '缺少結果路徑' }
            Set-Content -LiteralPath $match.Groups[1].Value -Value '{"error":null,"packages":[{"id":"Good.Package","exitCode":0,"ok":true,"message":"安裝成功"},{"id":"Bad.Package","exitCode":1,"ok":false,"message":"安裝失敗"}]}' -Encoding UTF8
            0
        }

        { & (Join-Path $PSScriptRoot 'FirstLogon.ps1') -Context $context } |
            Should-Throw -ExceptionMessage '*winget 套件安裝失敗*Bad.Package*0x00000001*'
    }

    It '工作程序沒有產生結果檔時指出結束碼' {
        Mock Invoke-WinBuildAsUser { 1234 }

        { & (Join-Path $PSScriptRoot 'FirstLogon.ps1') -Context $context } |
            Should-Throw -ExceptionMessage '*未產生結果檔*0x000004D2*'
    }

    It '工作程序回報致命錯誤時擲出錯誤' {
        Mock Invoke-WinBuildAsUser {
            $match = [regex]::Match($ArgumentList, '-ResultPath "([^"]+)"')
            if (-not $match.Success) { throw '缺少結果路徑' }
            Set-Content -LiteralPath $match.Groups[1].Value -Value '{"error":"無法取得 winget 版本","packages":[]}' -Encoding UTF8
            0
        }

        { & (Join-Path $PSScriptRoot 'FirstLogon.ps1') -Context $context } |
            Should-Throw -ExceptionMessage '*winget 安裝流程中止*無法取得 winget 版本*'
    }
}

Describe 'Winget 結束碼判讀' -Tag Target {
    It '接受安裝成功、已存在與重新開機結束碼 <ExitCode>' -ForEach @(
        @{ ExitCode = 0; Message = '安裝成功' }
        @{ ExitCode = -1978335189; Message = '已是最新版本' }
        @{ ExitCode = -1978335135; Message = '已安裝' }
        @{ ExitCode = -1978334963; Message = '已安裝其他版本' }
        @{ ExitCode = -1978334967; Message = '需重新開機以完成安裝' }
        @{ ExitCode = -1978334965; Message = '將重新開機以完成安裝' }
    ) {
        $result = Get-WingetPackageResult -Id 'Example.Package' -ExitCode $ExitCode

        $result.ok | Should-BeTrue
        $result.id | Should-Be 'Example.Package'
        $result.exitCode | Should-Be $ExitCode
        $result.message | Should-Be $Message
    }

    It '將其他結束碼判為失敗' {
        $result = Get-WingetPackageResult -Id 'Example.Package' -ExitCode 1

        $result.ok | Should-BeFalse
        $result.message | Should-Be '安裝失敗'
    }

    It '只有沒有電腦範圍安裝程式時才使用預設範圍' {
        Test-WingetMachineScopeUnavailable -ExitCode -1978335216 | Should-BeTrue
        Test-WingetMachineScopeUnavailable -ExitCode 1 | Should-BeFalse
    }
}
