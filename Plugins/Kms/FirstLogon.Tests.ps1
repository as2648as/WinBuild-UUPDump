BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\..\Runtime\WinBuild.Runtime.psm1') -Force
    $global:KmsEntry = Join-Path $PSScriptRoot 'FirstLogon.ps1'
}

Describe 'Kms FirstLogon 插件' -Tag Target {
    BeforeEach {
        $global:KmsContext = @{ Plugin = 'Kms'; Config = @{ Server = 'kms.test'; Port = 1688 } }
        $global:KmsKeyInstalled = $false
        $global:KmsActivated = $false
        # 實機上授權服務的方法成功時 ReturnValue 為空，失敗時擲出例外或回傳非零代碼。
        $global:KmsActivationReturnValue = $null
        $global:KmsLeaveUnlicensed = $false
        $global:KmsProductsBefore = @(
            [PSCustomObject]@{ ApplicationID = '55c92734-d682-4d71-983e-d6ec3f16059f'; LicenseIsAddon = $false; LicenseStatus = 0; PartialProductKey = '12345' }
        )
        $global:KmsProductsAfterInstall = @(
            [PSCustomObject]@{ ApplicationID = '55c92734-d682-4d71-983e-d6ec3f16059f'; LicenseIsAddon = $false; LicenseStatus = 0; PartialProductKey = 'T83GX' }
        )
        $global:KmsProductsAfterActivation = @(
            [PSCustomObject]@{ ApplicationID = '55c92734-d682-4d71-983e-d6ec3f16059f'; LicenseIsAddon = $false; LicenseStatus = 1; PartialProductKey = 'T83GX' }
        )

        Mock Get-CimInstance {
            if ($global:KmsActivated) { return $global:KmsProductsAfterActivation }
            if ($global:KmsKeyInstalled) { return $global:KmsProductsAfterInstall }
            return $global:KmsProductsBefore
        }
        Mock Get-ItemProperty { [PSCustomObject]@{ EditionID = 'Professional' } }
        $global:KmsMethodCall = 0
        Mock Invoke-CimMethod {
            $global:KmsMethodCall++
            if ($global:KmsMethodCall -eq 3) { $global:KmsKeyInstalled = $true }
            if ($global:KmsMethodCall -eq 4) {
                if (-not $global:KmsActivationReturnValue -and -not $global:KmsLeaveUnlicensed) { $global:KmsActivated = $true }
                return [PSCustomObject]@{ ReturnValue = $global:KmsActivationReturnValue }
            }
            [PSCustomObject]@{ ReturnValue = $null }
        } -RemoveParameterType InputObject
        Mock Write-WinBuildLog {}
    }

    It '設定 KMS 主機、安裝版本 GVLK 並成功啟用' {
        & $global:KmsEntry -Context $global:KmsContext

        Should-Invoke Invoke-CimMethod -Exactly 1 -ParameterFilter {
            $MethodName -eq 'SetKeyManagementServiceMachine' -and $Arguments.MachineName -eq 'kms.test'
        }
        Should-Invoke Invoke-CimMethod -Exactly 1 -ParameterFilter {
            $MethodName -eq 'SetKeyManagementServicePort' -and $Arguments.PortNumber -eq 1688
        }
        Should-Invoke Invoke-CimMethod -Exactly 1 -ParameterFilter {
            $MethodName -eq 'InstallProductKey' -and $Arguments.ProductKey -eq 'W269N-WFGWX-YVC9B-4J6C9-T83GX'
        }
        Should-Invoke Invoke-CimMethod -Exactly 1 -ParameterFilter { $MethodName -eq 'Activate' }
        Should-Invoke Write-WinBuildLog -Exactly 1 -ParameterFilter { $Message -like '*已透過 KMS 啟用*' }
    }

    It '已啟用時記錄並略過所有變更' {
        $global:KmsProductsBefore[0].LicenseStatus = 1

        & $global:KmsEntry -Context $global:KmsContext

        Should-NotInvoke Invoke-CimMethod
        Should-NotInvoke Get-ItemProperty
        Should-Invoke Write-WinBuildLog -Exactly 1 -ParameterFilter { $Message -like '*已啟用*' }
    }

    It '啟用方法回報失敗代碼時擲出清楚錯誤' {
        $global:KmsActivationReturnValue = 5

        { & $global:KmsEntry -Context $global:KmsContext } | Should-Throw -ExceptionMessage '*KMS 啟用失敗*代碼：5*'
    }

    It '啟用呼叫成功但授權狀態未變更時仍擲出錯誤' {
        $global:KmsLeaveUnlicensed = $true

        { & $global:KmsEntry -Context $global:KmsContext } | Should-Throw -ExceptionMessage '*仍未取得已授權狀態*'
    }
}
