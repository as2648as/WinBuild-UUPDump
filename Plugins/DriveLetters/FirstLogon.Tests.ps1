BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\..\Runtime\WinBuild.Runtime.psm1') -Force
    $global:DriveLettersEntry = Join-Path $PSScriptRoot 'FirstLogon.ps1'
}

Describe 'DriveLetters FirstLogon 插件' -Tag Target {
    BeforeEach {
        $global:DriveContext = @{
            Plugin = 'DriveLetters'
            Config = @{ Drives = @(@{ Letter = 'D'; Label = 'Data'; Required = $false }) }
        }
        $global:DriveTargetVolume = [PSCustomObject]@{ FileSystemLabel = 'Data'; DriveType = 'Fixed'; DriveLetter = 'F' }
        $global:DriveConflictVolume = $null
        $global:DriveVolumeCall = 0

        # 第 1 次依標籤找目標磁碟區，第 2 次檢查目標代號是否被佔用，之後找暫時代號 (都可用)。
        Mock Get-Volume {
            $global:DriveVolumeCall++
            if ($global:DriveVolumeCall -eq 1) { return $global:DriveTargetVolume }
            if ($global:DriveVolumeCall -eq 2) { return $global:DriveConflictVolume }
            return $null
        }
        Mock Get-Partition { [PSCustomObject]@{ DriveLetter = 'F' } } -RemoveParameterType InputObject
        Mock Set-Partition {} -RemoveParameterType InputObject
        Mock Get-CimInstance { [PSCustomObject]@{ DriveLetter = 'D:' } }
        Mock Set-CimInstance {} -RemoveParameterType InputObject
        Mock Write-WinBuildLog {}
    }

    It '依標籤將固定磁碟區指派到設定的代號' {
        & $global:DriveLettersEntry -Context $global:DriveContext

        Should-Invoke Set-Partition -Exactly 1 -ParameterFilter { $NewDriveLetter -eq 'D' }
    }

    It '磁碟區已使用目標代號時不做變更' {
        $global:DriveTargetVolume.DriveLetter = 'D'

        & $global:DriveLettersEntry -Context $global:DriveContext

        Should-NotInvoke Set-Partition
    }

    It '必要標籤不存在時擲出錯誤' {
        $global:DriveTargetVolume = $null
        $global:DriveContext.Config.Drives[0].Required = $true

        { & $global:DriveLettersEntry -Context $global:DriveContext } | Should-Throw -ExceptionMessage '*必要項目*'
        Should-NotInvoke Set-Partition
    }

    It '選用標籤不存在時記錄警告並繼續' {
        $global:DriveTargetVolume = $null

        & $global:DriveLettersEntry -Context $global:DriveContext

        Should-Invoke Write-WinBuildLog -Exactly 1 -ParameterFilter { $Level -eq 'WARN' -and $Message -like '*Data*' }
        Should-NotInvoke Set-Partition
    }

    It '目標代號被光碟機等非分割區佔用時，先把它移到暫時代號再指派目標磁碟' {
        $global:DriveConflictVolume = [PSCustomObject]@{ FileSystemLabel = 'DVD'; DriveType = 'CD-ROM'; DriveLetter = 'D' }

        & $global:DriveLettersEntry -Context $global:DriveContext

        Should-Invoke Get-CimInstance -Exactly 1 -ParameterFilter { $ClassName -eq 'Win32_Volume' -and $Filter -like "*'D:'*" }
        Should-Invoke Set-CimInstance -Exactly 1 -ParameterFilter { $Property.DriveLetter -eq 'Z:' }
        Should-Invoke Set-Partition -Exactly 1 -ParameterFilter { $NewDriveLetter -eq 'D' }
    }
}
