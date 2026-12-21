# 流程檔：依時機列出要執行的插件，依序執行；只有列在這裡的插件才會執行。
# 插件位於 Plugins\<名稱>\，入口檔名即時機，例如 Plugins\Kms\FirstLogon.ps1。
# 'reboot' 只能用在 FirstLogon，表示在該處重新開機後繼續下一步。
# 執行 .\WinBuild.ps1 -Show 檢查並顯示流程。
#
# 範例：
#   Offline    = @('Tweaks', 'RemoveOneDrive')
#   FirstLogon = @('DriveLetters', 'Kms', 'reboot', 'Winget')
@{
    # 建置主機
    Offline    = @('Tweaks', 'RemoveOneDrive')                # 離線修改掛載的映像
    Iso        = @()                                          # 封裝 ISO 前

    # 目標機
    Setup      = @('Winget')                                  # 安裝期間 (SetupComplete)，SYSTEM 身分
    FirstLogon = @('DriveLetters', 'Kms', 'Winget')           # 首次登入，可用 'reboot'
    PerUser    = @('EnglishKeyboard', 'Personalization')      # 每位使用者首次登入
}
