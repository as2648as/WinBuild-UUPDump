BeforeAll {
    $script:entry = Join-Path (Split-Path $PSScriptRoot -Parent) 'WinBuild.ps1'
    $script:pwsh = (Get-Process -Id $PID).Path

    # 在 TestDrive 建立插件資料夾；$Files 為「檔名 = 內容」。
    function Add-TestPlugin([string]$Name, [hashtable]$Files) {
        $dir = Join-Path $TestDrive "Plugins\$Name"
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        foreach ($file in $Files.Keys) {
            Set-Content -LiteralPath (Join-Path $dir $file) -Value $Files[$file] -Encoding UTF8
        }
    }

    # 以子程序執行入口，才能檢查結束碼；回傳合併後的輸出文字 (含錯誤與警告) 與結束碼。
    function Invoke-Entry([string[]]$Arguments) {
        $previous = [Console]::OutputEncoding
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        try {
            $output = & $pwsh -NoProfile -NonInteractive -File $entry @Arguments 2>&1 | Out-String
            [PSCustomObject]@{ Output = $output; ExitCode = $LASTEXITCODE }
        }
        finally {
            [Console]::OutputEncoding = $previous
        }
    }

    function Invoke-Show {
        Invoke-Entry @('-Show', '-PipelinePath', $pipelinePath, '-PluginPath', $pluginsDir)
    }
}

Describe 'WinBuild.ps1' {
    BeforeEach {
        $pluginsDir = Join-Path $TestDrive 'Plugins'
        $pipelinePath = Join-Path $TestDrive 'pipeline.psd1'
        Remove-Item -LiteralPath $pluginsDir, $pipelinePath -Recurse -Force -ErrorAction SilentlyContinue
    }

    Context '不帶參數' {
        It '列出可用的任務' {
            $result = Invoke-Entry @()

            $result.ExitCode | Should-Be 0
            $result.Output | Should-BeLikeString '*-Show*-Build*-Download*'
        }

        It '-IsoPath 與 -UupId 不能同時使用' {
            $result = Invoke-Entry @('-Build', '-IsoPath', 'x.iso', '-UupId', '85607ef9-78bd-4a56-9d3e-ae965b063469')

            $result.ExitCode | Should-Be 1
            $result.Output | Should-BeLikeString '*-IsoPath*-UupId*擇一*'
        }
    }

    Context '-Show' {
        It '依時機顯示流程與重新開機點' {
            Add-TestPlugin 'Tweaks' @{ 'Offline.psd1' = '@{}' }
            Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = '' }
            Add-TestPlugin 'Winget' @{ 'FirstLogon.ps1' = '' }
            Set-Content -LiteralPath $pipelinePath -Encoding UTF8 -Value "@{
                Offline    = @('Tweaks')
                FirstLogon = @('Kms', 'reboot', 'Winget')
            }"

            $result = Invoke-Show

            $result.ExitCode | Should-Be 0
            $result.Output | Should-BeLikeString '*`[建置主機`] Offline*Tweaks*'
            $result.Output | Should-BeLikeString '*`[目標機`]*FirstLogon*Kms → ⟳ 重新開機 → Winget*'
        }

        It '流程沒有任何步驟時說明，並成功結束' {
            Set-Content -LiteralPath $pipelinePath -Encoding UTF8 -Value '@{ Offline = @(); FirstLogon = @() }'

            $result = Invoke-Show

            $result.ExitCode | Should-Be 0
            $result.Output | Should-BeLikeString '*流程中沒有任何步驟*'
        }

        It '插件未列入流程只警告，仍顯示流程並成功結束' {
            Add-TestPlugin 'Kms' @{ 'FirstLogon.ps1' = '' }
            Add-TestPlugin 'Unused' @{ 'Offline.ps1' = '' }
            Set-Content -LiteralPath $pipelinePath -Encoding UTF8 -Value "@{ FirstLogon = @('Kms') }"

            $result = Invoke-Show

            $result.ExitCode | Should-Be 0
            $result.Output | Should-BeLikeString "*'Unused' 沒有列在流程檔中*"
            $result.Output | Should-BeLikeString '*FirstLogon*Kms*'
        }

        It '流程檔有問題時一次列出所有問題，結束碼 1' {
            Set-Content -LiteralPath $pipelinePath -Encoding UTF8 -Value "@{ Offline = @('Missing'); Bogus = @() }"

            $result = Invoke-Show

            $result.ExitCode | Should-Be 1
            $result.Output | Should-BeLikeString '*有 2 個問題*'
            $result.Output | Should-BeLikeString "*找不到插件 'Missing'*"
            $result.Output | Should-BeLikeString "*未知的時機 'Bogus'*"
        }

        It '找不到流程檔時說明路徑，結束碼 1' {
            $result = Invoke-Show

            $result.ExitCode | Should-Be 1
            $result.Output | Should-BeLikeString "*找不到流程檔 $pipelinePath*"
        }

        It '沒有插件資料夾時視為沒有插件' {
            Set-Content -LiteralPath $pipelinePath -Encoding UTF8 -Value "@{ Offline = @('Tweaks') }"

            $result = Invoke-Show

            $result.ExitCode | Should-Be 1
            $result.Output | Should-BeLikeString "*找不到插件 'Tweaks'*"
        }

        It '插件本身有錯時指出插件，結束碼 1' {
            Add-TestPlugin 'Broken' @{ 'Offline.ps1' = ''; 'config.psd1' = '@{ oops' }
            Set-Content -LiteralPath $pipelinePath -Encoding UTF8 -Value "@{ Offline = @('Broken') }"

            $result = Invoke-Show

            $result.ExitCode | Should-Be 1
            $result.Output | Should-BeLikeString "*'Broken'*"
        }
    }

    Context '-Build' {
        BeforeAll {
            . (Join-Path $PSScriptRoot 'TestMedia.ps1')
            $script:isoPath = Build-TestMediaIso -WorkDir (Join-Path $TestDrive 'fixture') -EditionCount 1
        }

        BeforeEach {
            $runDir = Join-Path $TestDrive "run-$([guid]::NewGuid().ToString('N'))"
            $workPath = Join-Path $runDir 'Work'
            $outputPath = Join-Path $runDir 'Output'
            $buildArguments = @('-Build', '-IsoPath', $isoPath, '-WorkPath', $workPath, '-OutputPath', $outputPath, '-PipelinePath', $pipelinePath, '-PluginPath', $pluginsDir)
        }

        AfterEach {
            Clear-TestMount $TestDrive
        }

        It '先顯示流程，建置完成後印出 ISO 路徑' {
            Add-TestPlugin 'Tweaks' @{ 'Offline.psd1' = "@{ registry = @(@{ hive = 'Software'; path = 'WinBuildTest'; values = @{ Applied = 1 } }) }" }
            Set-Content -LiteralPath $pipelinePath -Encoding UTF8 -Value "@{ Offline = @('Tweaks') }"

            $result = Invoke-Entry $buildArguments

            $result.ExitCode | Should-Be 0
            $iso = @(Get-ChildItem -LiteralPath $outputPath -Filter *.iso -File)
            $iso.Count | Should-Be 1
            $result.Output | Should-BeLikeString "*Offline*Tweaks*掛載*完成*$($iso[0].FullName)*"

            $letter = (Mount-DiskImage -ImagePath $iso[0].FullName -PassThru | Get-Volume).DriveLetter
            $applied = Join-Path $runDir 'applied'
            Expand-TestImage -WimPath "${letter}:\sources\install.wim" -Index 1 -Destination $applied
            Get-TestImageValue $applied Software 'WinBuildTest' 'Applied' | Should-Be 1
        }

        It '插件失敗時說明原因，結束碼 1，不產生 ISO' {
            Add-TestPlugin 'Broken' @{ 'Offline.ps1' = 'param($Context) throw "插件壞掉"' }
            Set-Content -LiteralPath $pipelinePath -Encoding UTF8 -Value "@{ Offline = @('Broken') }"

            $result = Invoke-Entry $buildArguments

            $result.ExitCode | Should-Be 1
            $result.Output | Should-BeLikeString "*'Broken'*插件壞掉*"
            Test-Path -LiteralPath $outputPath | Should-BeFalse
        }
    }
}
