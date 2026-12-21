# 透過 Windows 軟體授權 CIM 方法安裝 GVLK 並啟用，讓首次登入失敗能清楚回報。
param($Context)

$ErrorActionPreference = 'Stop'

$script:GvlkMap = @{
    'Professional'             = 'W269N-WFGWX-YVC9B-4J6C9-T83GX'
    'ProfessionalN'            = 'MH37W-N47XK-V7XM9-C7227-GCQG9'
    'ProfessionalWorkstation'  = 'NRG8B-VKK3Q-CXVCJ-9G2XF-6Q84J'
    'ProfessionalWorkstationN' = '9FNHH-K3HBT-3W4TD-6383H-6XYWF'
    'ProfessionalEducation'    = '6TP4R-GNPTD-KYYHQ-7B7DP-J447Y'
    'ProfessionalEducationN'   = 'YVWGF-BXNMC-HTQYQ-CPQ99-66QFC'
    'Education'                = 'NW6C2-QMPVW-D7KKK-3GKT6-VCFB2'
    'EducationN'               = '2WH4N-8QGBV-H22JP-CT43Q-MDWWJ'
    'Enterprise'               = 'NPPR9-FWDCX-D2C8J-H872K-2YT43'
    'EnterpriseN'              = 'DPH2V-TTNVB-4X9Q3-TJR4H-KHJW4'
    'EnterpriseG'              = 'YYVX9-NTFWV-6MDM3-9PT4T-4M68B'
    'EnterpriseGN'             = '44RPN-FTY23-9VTTB-MP9BX-T84FV'
    'EnterpriseS'              = 'M7XTQ-FN8P6-TTKYV-9D4CC-J462D'
    'EnterpriseSN'             = '92NFX-8DJQP-P6BBQ-THF9C-7CG2H'
    'IoTEnterpriseS'            = 'KBN8V-HFGQ4-MGXVD-347P6-PDQGT'
}

$applicationId = '55c92734-d682-4d71-983e-d6ec3f16059f'
$source = $Context.Plugin

# 授權服務的方法成功時 ReturnValue 為空 (失敗會擲出例外)；只有明確回傳非零代碼才算失敗。
function Assert-KmsResult($Result, [string]$Action) {
    if ($Result -and $null -ne $Result.ReturnValue -and $Result.ReturnValue -ne 0) { throw "${Action}失敗 (代碼：$($Result.ReturnValue))" }
}

try {
    $products = @(Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "ApplicationID = '$applicationId'" -ErrorAction Stop)
    $windowsProducts = @($products | Where-Object { $_.ApplicationID -eq $applicationId -and $_.LicenseIsAddon -ne $true })
    $licensedProduct = $windowsProducts | Where-Object { $_.LicenseStatus -eq 1 } | Select-Object -First 1
    if ($licensedProduct) {
        Write-WinBuildLog -Message 'Windows 已啟用，略過 KMS 設定' -Source $source
        return
    }
    if ($windowsProducts.Count -eq 0) { throw '找不到 Windows 授權產品' }

    $editionId = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name EditionID -ErrorAction Stop).EditionID
    if ([string]::IsNullOrWhiteSpace($editionId)) { throw '無法讀取 Windows EditionID' }
    if (-not $script:GvlkMap.ContainsKey($editionId)) { throw "找不到 '$editionId' 對應的 GVLK" }
    $gvlk = $script:GvlkMap[$editionId]

    $server = [string]$Context.Config.Server
    if ([string]::IsNullOrWhiteSpace($server)) { throw '未設定 KMS 伺服器' }
    $port = 1688
    if ($Context.Config -and $Context.Config.Contains('Port') -and $Context.Config.Port) {
        $port = [uint32]$Context.Config.Port
    }

    $service = Get-CimInstance -ClassName SoftwareLicensingService -ErrorAction Stop
    if (-not $service) { throw '找不到 Windows 軟體授權服務' }

    Write-WinBuildLog -Message "設定 KMS 伺服器為 $server`:$port" -Source $source
    Assert-KmsResult (Invoke-CimMethod -InputObject $service -MethodName SetKeyManagementServiceMachine -Arguments @{ MachineName = $server } -ErrorAction Stop) '設定 KMS 主機'

    Assert-KmsResult (Invoke-CimMethod -InputObject $service -MethodName SetKeyManagementServicePort -Arguments @{ PortNumber = $port } -ErrorAction Stop) '設定 KMS 連接埠'

    Write-WinBuildLog -Message "安裝 $editionId 版 GVLK" -Source $source
    Assert-KmsResult (Invoke-CimMethod -InputObject $service -MethodName InstallProductKey -Arguments @{ ProductKey = $gvlk } -ErrorAction Stop) '安裝 GVLK'

    $partialKey = $gvlk.Substring($gvlk.Length - 5)
    $products = @(Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "ApplicationID = '$applicationId'" -ErrorAction Stop)
    $activationProduct = $products | Where-Object {
        $_.ApplicationID -eq $applicationId -and $_.LicenseIsAddon -ne $true -and $_.PartialProductKey -eq $partialKey
    } | Select-Object -First 1
    if (-not $activationProduct) { throw '找不到已安裝 GVLK 的 Windows 授權產品' }

    Write-WinBuildLog -Message '正在向 KMS 伺服器啟用 Windows' -Source $source
    Assert-KmsResult (Invoke-CimMethod -InputObject $activationProduct -MethodName Activate -ErrorAction Stop) 'Windows 啟用指令'

    $products = @(Get-CimInstance -ClassName SoftwareLicensingProduct -Filter "ApplicationID = '$applicationId'" -ErrorAction Stop)
    $licensedProduct = $products | Where-Object {
        $_.ApplicationID -eq $applicationId -and $_.LicenseIsAddon -ne $true -and $_.PartialProductKey -eq $partialKey -and $_.LicenseStatus -eq 1
    } | Select-Object -First 1
    if (-not $licensedProduct) { throw 'Windows 啟用後仍未取得已授權狀態' }

    Write-WinBuildLog -Message 'Windows 已透過 KMS 啟用' -Source $source
}
catch {
    throw "KMS 啟用失敗：$($_.Exception.Message)"
}
