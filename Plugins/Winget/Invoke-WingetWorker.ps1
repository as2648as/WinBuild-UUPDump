# 以登入使用者從 GitHub 下載最新版 winget 與相依套件，驗證 SHA-256 後安裝套件。
#Requires -Version 5.1
param(
    [Parameter(Mandatory)][string]$ResultPath,
    [Parameter(Mandatory)][string]$RuntimeRoot
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$ReleasesUrl = 'https://github.com/microsoft/winget-cli/releases'
$DownloadDir = Join-Path $env:TEMP 'WinBuild-winget'
$results = [System.Collections.Generic.List[object]]::new()
$errorMessage = $null

# 本腳本在使用者的互動工作階段以主控台視窗執行：每則進度同時顯示在視窗與寫入記錄，讓使用者知道正在安裝什麼。
function Write-WingetStatus {
    param([Parameter(Mandatory)][string]$Message, [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO')

    $color = @{ INFO = 'Gray'; WARN = 'Yellow'; ERROR = 'Red' }[$Level]
    Write-Host ('{0:HH:mm:ss} {1}' -f (Get-Date), $Message) -ForegroundColor $color
    if (Get-Command Write-WinBuildLog -ErrorAction SilentlyContinue) {
        Write-WinBuildLog -Source 'Winget.User' -Message $Message -Level $Level
    }
}

$Host.UI.RawUI.WindowTitle = 'WinBuild 首次登入設定：安裝軟體中，請勿關閉此視窗'
Write-Host 'WinBuild 首次登入設定：正在以 winget 安裝軟體，完成後此視窗會自動關閉。' -ForegroundColor Cyan

try {
    Import-Module (Join-Path $RuntimeRoot 'Runtime\WinBuild.Runtime.psm1') -Force
    . (Join-Path $PSScriptRoot 'Winget.Helpers.ps1')

    $configPath = Join-Path $PSScriptRoot 'config.psd1'
    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        throw '找不到 Winget 插件的 config.psd1'
    }
    $config = Import-PowerShellDataFile -LiteralPath $configPath -ErrorAction Stop
    $packages = @($config.Packages | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

    # releases/latest 轉址到正式版標籤，可同時檢查網路是否就緒。
    function Get-LatestWingetTag {
        for ($attempt = 1; $attempt -le 20; $attempt++) {
            try {
                $request = [System.Net.WebRequest]::Create("$ReleasesUrl/latest")
                $request.AllowAutoRedirect = $false
                $request.Method = 'HEAD'
                $request.UserAgent = 'WinBuild'
                $request.Timeout = 30000
                $response = $request.GetResponse()
                try { $location = $response.Headers['Location'] } finally { $response.Close() }
                if ($location -match '/releases/tag/([^/?#]+)$') { return $Matches[1] }
                throw "無法從轉址解析版本：$location"
            }
            catch {
                Write-WingetStatus -Message "無法取得 winget 最新版本資訊 ($($_.Exception.Message))，30 秒後重試 ($attempt/20)" -Level WARN
                Start-Sleep -Seconds 30
            }
        }
        throw '無法連線 GitHub 取得 winget，請確認網路後執行繼續流程重試'
    }

    function Save-ReleaseAsset([string]$Tag, [string]$Name) {
        $path = Join-Path $DownloadDir $Name
        $client = New-Object System.Net.WebClient
        try { $client.DownloadFile("$ReleasesUrl/download/$Tag/$Name", $path) }
        finally { $client.Dispose() }
        return $path
    }

    # GitHub 發行資產附帶 .txt SHA-256，與下載檔案比對後才安裝。
    function Test-AssetHash([string]$Path, [string]$HashFile) {
        $expected = (Get-Content -LiteralPath $HashFile -Raw).Trim()
        $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
        if ($actual -ne $expected) {
            throw "winget 套件雜湊不符：$(Split-Path $Path -Leaf) (預期 $expected，實際 $actual)"
        }
    }

    function Install-LatestWinget([string]$Tag) {
        $packageArch = switch ($env:PROCESSOR_ARCHITECTURE) {
            'AMD64' { 'x64' }
            'ARM64' { 'arm64' }
            'x86' { 'x86' }
            default { throw "winget 不支援的架構：$env:PROCESSOR_ARCHITECTURE" }
        }
        if (Test-Path -LiteralPath $DownloadDir) { Remove-Item -LiteralPath $DownloadDir -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $DownloadDir | Out-Null
        try {
            Write-WingetStatus -Message "下載 winget $Tag..."
            $bundle = Save-ReleaseAsset $Tag 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle'
            $depsZip = Save-ReleaseAsset $Tag 'DesktopAppInstaller_Dependencies.zip'
            Test-AssetHash $bundle (Save-ReleaseAsset $Tag 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.txt')
            Test-AssetHash $depsZip (Save-ReleaseAsset $Tag 'DesktopAppInstaller_Dependencies.txt')

            $depsDir = Join-Path $DownloadDir 'Dependencies'
            $null = Expand-Archive -LiteralPath $depsZip -DestinationPath $depsDir -Force
            $dependencies = @(Get-ChildItem -LiteralPath (Join-Path $depsDir $packageArch) -Filter '*.appx' -File -ErrorAction SilentlyContinue |
                Select-Object -ExpandProperty FullName)
            if ($dependencies.Count -eq 0) { throw "winget 相依套件內找不到 $packageArch 架構的 .appx" }

            Write-WingetStatus -Message "安裝 winget $Tag..."
            $null = Add-AppxPackage -Path $bundle -DependencyPath $dependencies -ForceApplicationShutdown
        }
        finally {
            Remove-Item -LiteralPath $DownloadDir -Recurse -Force -ErrorAction SilentlyContinue
        }

        $deadline = (Get-Date).AddMinutes(2)
        while (-not ($winget = Get-WingetPath) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 5 }
        if (-not $winget) { throw '安裝 winget 後仍找不到 winget.exe' }
        return $winget
    }

    $latest = Get-LatestWingetTag
    $winget = Get-WingetPath
    $current = if ($winget) { (& $winget --version | Out-String).Trim() } else { $null }
    if ($current -eq $latest) {
        Write-WingetStatus -Message "winget 已是最新版 $current"
    }
    else {
        Write-WingetStatus -Message "目前 winget 版本：$(if ($current) { $current } else { '未安裝' })，最新版：$latest"
        $winget = Install-LatestWinget $latest
    }
    Write-WingetStatus -Message "winget 版本：$(& $winget --version)"

    if ($packages.Count -gt 0) {
        Sync-WingetSource -Winget $winget
    }

    $Host.UI.RawUI.WindowTitle = "WinBuild 首次登入設定：安裝軟體中 ($($packages.Count) 個)，請勿關閉此視窗"
    $packageResults = Install-WingetPackage -Winget $winget -Id $packages -AppRoot $config.AppRoot -GameRoot $config.GameRoot -Game $config.Games -FolderName $config.FolderNames `
        -LogDirectory (Join-Path $env:TEMP 'WinBuild-winget-logs') -OnStatus {
        param($Message, $Level)
        Write-WingetStatus -Message $Message -Level $Level
    }
    foreach ($packageResult in @($packageResults)) { $results.Add($packageResult) }
}
catch {
    $errorMessage = $_.Exception.Message
    Write-WingetStatus -Message "winget 安裝流程中止：$errorMessage" -Level ERROR
}
finally {
    $resultDirectory = Split-Path -Path $ResultPath -Parent
    if (-not (Test-Path -LiteralPath $resultDirectory -PathType Container)) {
        New-Item -ItemType Directory -Force -Path $resultDirectory | Out-Null
    }
    [PSCustomObject]@{
        error    = $errorMessage
        packages = @($results)
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ResultPath -Encoding UTF8
}
