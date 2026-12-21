# 建置設定：要下載的組建條件，以及轉換成乾淨 ISO 的設定。
# 轉換設定或 App 清單改變後，下次建置會自動重新下載並轉換該組建。
@{
    Arch           = 'amd64'           # amd64、arm64、x86
    Language       = 'zh-tw'           # UUP dump 的語言代碼
    Edition        = 'Professional'    # UUP dump 下載的基礎版本，例如 Core、Professional
    VirtualEdition = 'Enterprise'      # 由基礎版本衍生的版本，產生後刪除基礎版本；'' 表示不產生

    # 轉換設定 (0 = 關、1 = 開)，說明見轉換工具的 ReadMe
    Convert        = @{
        AddUpdates    = 1    # 整合累積更新
        Cleanup       = 1    # 清理被取代的元件
        ResetBase     = 0    # 進一步移除被取代的元件；會破壞「重設此電腦」
        NetFx3        = 0    # 啟用 .NET 3.5；組建 27965 以後已無此功能
        SkipEdge      = 1    # 不加入 Microsoft Edge
        UpdtBootFiles = 1    # 以累積更新更新開機檔 (含 UEFI CA 2023)
        ForceDism     = 1    # 以 DISM 產生 boot.wim
        SkipWinRE     = 0    # 不放修復環境
    }

    # 轉換時加入的內建 App (CustomAppsList)；沒列出的不會加入
    Apps           = @(
        'Microsoft.WindowsStore_8wekyb3d8bbwe'
        'Microsoft.StorePurchaseApp_8wekyb3d8bbwe'
        'Microsoft.SecHealthUI_8wekyb3d8bbwe'
        'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe'
        'Microsoft.Paint_8wekyb3d8bbwe'
        'Microsoft.WindowsTerminal_8wekyb3d8bbwe'
        'Microsoft.WindowsNotepad_8wekyb3d8bbwe'
        'Microsoft.WindowsCalculator_8wekyb3d8bbwe'
        'Microsoft.XboxIdentityProvider_8wekyb3d8bbwe'
        'Microsoft.Xbox.TCUI_8wekyb3d8bbwe'
        'Microsoft.HEIFImageExtension_8wekyb3d8bbwe'
        'Microsoft.WebpImageExtension_8wekyb3d8bbwe'
        'Microsoft.VP9VideoExtensions_8wekyb3d8bbwe'
        'Microsoft.AV1VideoExtension_8wekyb3d8bbwe'
        'Microsoft.RawImageExtension_8wekyb3d8bbwe'
    )
}
