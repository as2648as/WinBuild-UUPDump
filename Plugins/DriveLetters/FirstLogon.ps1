# 首次登入依磁碟區標籤穩定指派磁碟代號，避免重灌後代號變動。
param($Context)

$ErrorActionPreference = 'Stop'
$source = $Context.Plugin
$mappings = @($Context.Config.Drives | Where-Object { $_ })

foreach ($entry in $mappings) {
    $label = [string]$entry.Label
    $target = ([string]$entry.Letter).ToUpperInvariant().TrimEnd(':')
    $required = [bool]$entry.Required

    $volume = Get-Volume -FileSystemLabel $label -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $volume) {
        if ($required) {
            $message = "找不到標籤為 '$label' 的磁碟區 (必要項目)"
            Write-WinBuildLog -Message $message -Source $source
            throw $message
        }
        Write-WinBuildLog -Message "找不到標籤為 '$label' 的磁碟區，略過" -Level WARN -Source $source
        continue
    }

    if ($volume.DriveType -ne 'Fixed') {
        Write-WinBuildLog -Message "'$label' 不是固定磁碟 (DriveType: $($volume.DriveType))，略過" -Source $source
        continue
    }

    $currentLetter = $volume.DriveLetter
    if ($currentLetter -and $currentLetter.ToString().ToUpperInvariant() -eq $target) {
        Write-WinBuildLog -Message "'$label' 已經是 $target 代號，略過" -Source $source
        continue
    }

    $conflict = Get-Volume -DriveLetter $target -ErrorAction SilentlyContinue
    if ($conflict) {
        $tempLetter = 90..67 | ForEach-Object { [char]$_ } | Where-Object {
            -not (Get-Volume -DriveLetter $_ -ErrorAction SilentlyContinue)
        } | Select-Object -First 1

        if (-not $tempLetter) {
            Write-WinBuildLog -Message "找不到暫時可用代號來解決 '$target' 的衝突，略過此磁碟區" -Level WARN -Source $source
            continue
        }

        # 佔用者可能是光碟機或 USB 等非分割區，以 Win32_Volume 搬移才能涵蓋所有磁碟區。
        try {
            $occupant = Get-CimInstance -ClassName Win32_Volume -Filter "DriveLetter = '${target}:'" -ErrorAction Stop
            if (-not $occupant) { throw "找不到使用 ${target}: 的磁碟區" }
            Set-CimInstance -InputObject $occupant -Property @{ DriveLetter = "${tempLetter}:" } -ErrorAction Stop
            Write-WinBuildLog -Message "代號 $target 原本被佔用，暫時換到 $tempLetter" -Source $source
        }
        catch {
            Write-WinBuildLog -Message "無法重新指派暫時代號 $tempLetter：$($_.Exception.Message)，略過此磁碟區" -Level WARN -Source $source
            continue
        }
    }

    try {
        $volume | Get-Partition -ErrorAction Stop | Set-Partition -NewDriveLetter $target -ErrorAction Stop
        Write-WinBuildLog -Message "'$label' 已指派為 $target" -Source $source
    }
    catch {
        Write-WinBuildLog -Message "無法指派代號 $target 到 '$label'：$($_.Exception.Message)，略過此磁碟區" -Level WARN -Source $source
        continue
    }
}
