# Packages：首次登入自動安裝的套件；空清單仍會安裝 winget 本身。
# DesktopPackages：寫進公用桌面「安裝軟體清單.ps1」的預設清單，由使用者自行編輯並雙擊「安裝軟體」同時安裝；空清單時不放置。
# AppRoot、GameRoot、Games、FolderNames：安裝位置，首次登入與桌面「安裝軟體」都套用 (桌面清單內可再修改)。
#   Games 內的套件 (不分大小寫) 裝到「GameRoot\資料夾名稱」，其他裝到「AppRoot\資料夾名稱」。
#   FolderNames 為「識別碼 = 資料夾名稱」，沒有列出的套件用識別碼當資料夾名稱。
#   根目錄留空或所在磁碟不存在時不指定位置 (裝到安裝程式的預設位置)；安裝失敗後的重試也不指定位置。
#   Steam 主程式裝在 AppRoot，與遊戲庫 (D:\Games\Steam) 分開，重裝或移除 Steam 不影響已下載的遊戲。
@{
    Packages        = @(
        'Microsoft.PowerShell',
        'memstechtips.Winhance',
        'rtk-ai.rtk',
        'Microsoft.VCRedist.2015+.x64',
        'Microsoft.VCRedist.2015+.x86',
        'Valve.Steam'
    )
    DesktopPackages = @(
        'Microsoft.VisualStudioCode',
        'Notepad++.Notepad++',
        'MilosParipovic.OneCommander',
        'File-New-Project.EarTrumpet',
        'Microsoft.PowerToys',
        'voidtools.Everything',
        'Zen-Team.Zen-Browser',
        'Git.Git',
        'RARLab.WinRAR',
        'Vencord.Vesktop',
        'JanDeDobbeleer.OhMyPosh',
        'gerardog.gsudo',
        'ppy.osu',
        'Kesomannen.Gale',
        'BitSum.ProcessLasso',
        'OBSProject.OBSStudio',
        'MichaelTippach.ASIO4ALL',
        'ShareX.ShareX',
        'StartIsBack.StartAllBack',
        'CodeSector.TeraCopy',
        'Tonec.InternetDownloadManager',
        'LocalSend.LocalSend',
        'Bitwarden.Bitwarden',
        'Bitwarden.CLI',
        'AdGuard.AdGuard',
        'Cloudflare.Warp',
        'Tailscale.Tailscale',
        'OpenJS.NodeJS.LTS',
        'can1357.oh-my-pi',
        'StablyAI.Orca',
        'CitroLabs.EgoLite',
        'Apple.iTunes',
        'nabdev.iloader'
    )
    AppRoot         = 'D:\Program Files'
    GameRoot        = 'D:\Games'
    Games           = @(
        'ppy.osu'
    )
    FolderNames     = @{
        'Microsoft.PowerShell'          = 'PowerShell'
        'memstechtips.Winhance'         = 'Winhance'
        'rtk-ai.rtk'                    = 'rtk'
        'Valve.Steam'                   = 'Steam'
        'Microsoft.VisualStudioCode'    = 'Visual Studio Code'
        'Notepad++.Notepad++'           = 'Notepad++'
        'MilosParipovic.OneCommander'   = 'OneCommander'
        'File-New-Project.EarTrumpet'   = 'EarTrumpet'
        'Microsoft.PowerToys'           = 'PowerToys'
        'voidtools.Everything'          = 'Everything'
        'Zen-Team.Zen-Browser'          = 'Zen Browser'
        'Git.Git'                       = 'Git'
        'RARLab.WinRAR'                 = 'WinRAR'
        'Vencord.Vesktop'               = 'Vesktop'
        'JanDeDobbeleer.OhMyPosh'       = 'Oh My Posh'
        'gerardog.gsudo'                = 'gsudo'
        'ppy.osu'                       = 'osu!(lazer)'
        'Kesomannen.Gale'               = 'Gale'
        'BitSum.ProcessLasso'           = 'Process Lasso'
        'OBSProject.OBSStudio'          = 'OBS Studio'
        'MichaelTippach.ASIO4ALL'       = 'ASIO4ALL'
        'ShareX.ShareX'                 = 'ShareX'
        'StartIsBack.StartAllBack'      = 'StartAllBack'
        'CodeSector.TeraCopy'           = 'TeraCopy'
        'Tonec.InternetDownloadManager' = 'Internet Download Manager'
        'LocalSend.LocalSend'           = 'LocalSend'
        'Bitwarden.Bitwarden'           = 'Bitwarden'
        'Bitwarden.CLI'                 = 'Bitwarden CLI'
        'AdGuard.AdGuard'               = 'AdGuard'
        'Cloudflare.Warp'               = 'Cloudflare WARP'
        'Tailscale.Tailscale'           = 'Tailscale'
        'OpenJS.NodeJS.LTS'             = 'Node.js'
        'can1357.oh-my-pi'              = 'oh-my-pi'
        'StablyAI.Orca'                 = 'Orca'
        'CitroLabs.EgoLite'             = 'ego lite'
        'Apple.iTunes'                  = 'iTunes'
        'nabdev.iloader'                = 'iloader'
    }
}
