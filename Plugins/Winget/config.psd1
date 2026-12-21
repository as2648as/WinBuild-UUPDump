# Packages：首次登入自動安裝的套件；空清單仍會安裝 winget 本身。
# DesktopPackages：寫進公用桌面「安裝軟體清單.ps1」的預設清單，由使用者自行編輯並雙擊「安裝軟體」同時安裝；空清單時不放置。
# AppRoot、GameRoot、Games：安裝位置，首次登入與桌面「安裝軟體」都套用 (桌面清單內可再修改)。
#   Games 內的套件 (不分大小寫) 裝到「GameRoot\識別碼」，其他裝到「AppRoot\識別碼」。
#   根目錄留空或所在磁碟不存在時不指定位置 (裝到安裝程式的預設位置)；安裝失敗後的重試也不指定位置。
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
        'Valve.Steam',
        'ppy.osu'
    )
}
