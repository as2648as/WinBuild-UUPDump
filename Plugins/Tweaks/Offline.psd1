# 系統調校：離線寫入映像的登錄檔 (由舊版 Presets 移植)。不需要的項目直接刪除該區塊。
# hive：Software = HKLM\SOFTWARE、System = HKLM\SYSTEM、DefaultUser = 新使用者的 HKCU。
@{
    registry = @(
        # 隱藏 Windows 安全性 (Defender) 通知
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows Defender Security Center\Notifications'; values = @{ 'DisableNotifications' = 1 } }
        # 關閉「可能不安全檔案」安全性警告
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\CurrentVersion\Internet Settings\Zones\3'; values = @{ '1806' = 0 } }
        # 停用 Windows Update 自動更新
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\WindowsUpdate\AU'; values = @{ 'NoAutoUpdate' = 1 } }
        # 品質更新不包含驅動程式
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\WindowsUpdate'; values = @{ 'ExcludeWUDriversInQualityUpdate' = 1 } }
        # 裝置安裝時不從 Windows Update 搜尋驅動程式，也不下載裝置中繼資料
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\DriverSearching'; values = @{ 'SearchOrderConfig' = 0; 'DontSearchWindowsUpdate' = 1 } }
        @{ hive = 'Software'; path = 'Microsoft\Windows\CurrentVersion\DriverSearching'; values = @{ 'SearchOrderConfig' = 0 } }
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\Device Metadata'; values = @{ 'PreventDeviceMetadataFromNetwork' = 1 } }
        # 不顯示/不預設「安裝更新並關機」選項
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\WindowsUpdate\AU'; values = @{ 'NoAUShutdownOption' = 1; 'NoAUAsDefaultShutdownOption' = 1 } }
        # 登入時不自動重開機以完成更新
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\WindowsUpdate\AU'; values = @{ 'NoAutoRebootWithLoggedOnUsers' = 1 } }
        # 關閉傳遞最佳化
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\DeliveryOptimization'; values = @{ 'DODownloadMode' = 99 } }
        # 關閉 Microsoft Store 自動下載與更新
        @{ hive = 'Software'; path = 'Policies\Microsoft\WindowsStore'; values = @{ 'AutoDownload' = 2 } }
        # 關閉程式相容性助理
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\AppCompat'; values = @{ 'DisablePCA' = 1 } }
        # 關閉應用程式相容性遙測
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\AppCompat'; values = @{ 'AITEnable' = 0 } }
        # 停用 SmartScreen
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\System'; values = @{ 'EnableSmartScreen' = 0 } }
        # 關閉自動播放
        @{ hive = 'Software'; path = 'Microsoft\Windows\CurrentVersion\Policies\Explorer'; values = @{ 'NoDriveTypeAutoRun' = 255 } }
        # 開始功能表移除最近新增/常用程式清單
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\Explorer'; values = @{ 'HideRecentlyAddedApps' = 1 } }
        @{ hive = 'Software'; path = 'Microsoft\Windows\CurrentVersion\Policies\Explorer'; values = @{ 'NoStartMenuMFUprogramsList' = 1 } }
        # 不保留最近開啟檔案紀錄
        @{ hive = 'Software'; path = 'Microsoft\Windows\CurrentVersion\Policies\Explorer'; values = @{ 'NoRecentDocsHistory' = 1 } }
        # 關閉系統還原
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows NT\SystemRestore'; values = @{ 'DisableSR' = 1; 'DisableConfig' = 1 } }
        # 關閉 Store/網際網路檔案關聯開啟方式
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\Explorer'; values = @{ 'NoUseStoreOpenWith' = 1 } }
        @{ hive = 'Software'; path = 'Microsoft\Windows\CurrentVersion\Policies\Explorer'; values = @{ 'NoInternetOpenWith' = 1 } }
        # [玩家] 關閉 Game DVR / Xbox Game Bar 背景擷取
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\GameDVR'; values = @{ 'AllowGameDVR' = 0 } }
        @{ hive = 'DefaultUser'; path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\GameDVR'; values = @{ 'HistoricalCaptureEnabled' = 0; 'AppCaptureEnabled' = 0 } }
        @{ hive = 'DefaultUser'; path = 'System\GameConfigStore'; values = @{ 'GameDVR_Enabled' = 0 } }
        # [玩家] 預設啟用高效能電源計畫
        @{ hive = 'System'; path = 'ControlSet001\Control\Power\User\Default\PowerSchemes'; values = @{ 'ActivePowerScheme' = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' } }
        @{ hive = 'System'; path = 'ControlSet001\Control\Power\User\PowerSchemes'; values = @{ 'ActivePowerScheme' = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' } }
        # [玩家] 啟用硬體加速 GPU 排程 (HAGS)
        @{ hive = 'System'; path = 'ControlSet001\Control\GraphicsDrivers'; values = @{ 'HwSchMode' = 2 } }
        # 關閉 UAC 管理員同意提示
        @{ hive = 'Software'; path = 'Microsoft\Windows\CurrentVersion\Policies\System'; values = @{ 'ConsentPromptBehaviorAdmin' = 0 } }
        # 停用無法開啟 ms-gamebar 連結對話框
        @{ hive = 'Software'; path = 'Classes\ms-gamebar'; values = @{ 'NoOpenWith' = ''; 'URL Protocol' = ''; '(default)' = 'URL:ms-gamebar' } }
        @{ hive = 'Software'; path = 'Classes\ms-gamebar\shell\open\command'; values = @{ '(default)' = 'C:\Windows\System32\systray.exe' } }
        @{ hive = 'Software'; path = 'Classes\ms-gamebarservices'; values = @{ 'NoOpenWith' = ''; 'URL Protocol' = ''; '(default)' = 'URL:ms-gamebarservices' } }
        @{ hive = 'Software'; path = 'Classes\ms-gamebarservices\shell\open\command'; values = @{ '(default)' = 'C:\Windows\System32\systray.exe' } }
        # 關閉工作列小工具 (Widgets)
        @{ hive = 'Software'; path = 'Policies\Microsoft\Dsh'; values = @{ 'AllowNewsAndInterests' = 0 } }
        # 右鍵選單移除還原舊版/共用/傳送至/列印項目
        @{ hive = 'Software'; path = 'Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked'; values = @{ '{e2bf9676-5f8f-435c-97eb-11607a5bedf7}' = 'Share - 共用'; '{596AB062-B4D2-4215-9F74-E9109B0A8153}' = 'Restore Previous Versions - 還原舊版' } }
        @{ hive = 'Software'; path = 'Classes\SystemFileAssociations\image\shell\print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\batfile\shell\print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\cmdfile\shell\print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\fonfile\shell\print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\htmlfile\shell\print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\JSEFile\Shell\Print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\otffile\shell\print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\pfmfile\shell\print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\regfile\shell\print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\ttcfile\shell\print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\ttffile\shell\print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\VBEFile\Shell\Print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\VBSFile\Shell\Print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        @{ hive = 'Software'; path = 'Classes\WSFFile\Shell\Print'; values = @{ 'ProgrammaticAccessOnly' = '' } }
        # 關閉廣告、個人化建議、Copilot 與首次登入推廣提示
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\AdvertisingInfo'; values = @{ 'DisabledByGroupPolicy' = 1 } }
        @{ hive = 'DefaultUser'; path = 'SOFTWARE\Microsoft\Windows\CurrentVersion\AdvertisingInfo'; values = @{ 'Enabled' = 0 } }
        @{ hive = 'DefaultUser'; path = 'SOFTWARE\Policies\Microsoft\Windows\CloudContent'; values = @{ 'DisableTailoredExperiencesWithDiagnosticData' = 1 } }
        @{ hive = 'Software'; path = 'Microsoft\Windows\CurrentVersion\Privacy'; values = @{ 'TailoredExperiencesWithDiagnosticDataEnabled' = 0 } }
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\CloudContent'; values = @{ 'DisableWindowsConsumerFeatures' = 1 } }
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\WindowsCopilot'; values = @{ 'TurnOffWindowsCopilot' = 1 } }
        @{ hive = 'Software'; path = 'Policies\Microsoft\OneDrive'; values = @{ 'KFMBlockOptIn' = 1 } }
        @{ hive = 'Software'; path = 'Microsoft\PolicyManager\default\Settings\AllowSignInOptions'; values = @{ 'value' = 1 } }
        # 關閉開始功能表建議磚塊與鎖定畫面 Spotlight 廣告
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\CloudContent'; values = @{ 'DisableThirdPartySuggestions' = 1; 'DisableWindowsSpotlightFeatures' = 1 } }
        @{ hive = 'Software'; path = 'Policies\Microsoft\Windows\Explorer'; values = @{ 'HideRecommendedSection' = 1 } }
    )
    remove = @(
        # 右鍵選單移除還原舊版/共用/傳送至/列印項目
        @{ hive = 'Software'; path = 'Classes\AllFilesystemObjects\shellex\ContextMenuHandlers\SendTo' }
        @{ hive = 'Software'; path = 'Classes\UserLibraryFolder\shellex\ContextMenuHandlers\SendTo' }
    )
}
