# WinBuild-UUPDump

從 UUP dump 建置客製化 Windows ISO。核心只提供流程與修改介面，功能以插件提供。

> [!NOTE]
> 這個專案是 vibe coding (主要由 AI 撰寫) 的產物，但每次改版都以 Hyper-V VM 實際安裝驗證 (方法見〈Development〉的〈VM 驗證〉)。
> 最後一次 VM 驗證：Windows 11 26H2 組建 **26300.10253**，zh-TW Enterprise (2026-12-21)。

### 需求

- Windows 10 / 11
- [PowerShell 7.4 以上](https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows)（`pwsh`）
- [Windows ADK 部署工具](https://learn.microsoft.com/windows-hardware/get-started/adk-install)（封裝 ISO 用的 `oscdimg`），以系統管理員執行：

  ```powershell
  winget install --id Microsoft.WindowsADK --exact --override "/quiet /norestart /features OptionId.DeploymentTools"
  ```

- 網路連線（下載開發工具、UUP dump 組建）

### 使用

#### 檢查流程

流程檔 `pipeline.psd1` 依時機列出要執行的插件（`Plugins\<名稱>\`）；顯示流程與檢查結果，不建置

```powershell
.\WinBuild.ps1 -Show
```

#### 建置設定

`settings.psd1` 設定要下載的組建條件 (架構、語言、版本、虛擬版本)、轉換設定與轉換時加入的內建 App；轉換設定或 App 改變後，下次建置會自動重新下載並轉換

有 `config.sample.psd1` 的插件 (目前為 `Kms`) 需先複製範本為 `config.psd1` 並填入設定，否則建置時報錯；`config.psd1` 不進版控

```powershell
Copy-Item Plugins\Kms\config.sample.psd1 Plugins\Kms\config.psd1
```

#### 建置 ISO

執行 `Offline`、`Iso` 時機的插件，封裝成可開機 ISO（BIOS + UEFI）放到 `Output\`；來源 ISO 不會被修改，工作資料夾在結束後刪除。需以系統管理員身分執行

不指定 ISO 時，輸入關鍵字搜尋或貼上 UUP dump 網址選擇組建；乾淨 ISO 快取在 `Work\Cache\`，沒有或設定已變更時才下載並轉換 (約 10 GB，中斷後重新執行會續傳)

> [!WARNING]
> 第一次建置某個組建很花時間：下載約 10 GB，再轉換成乾淨 ISO，實測約 1 小時 (下載約 2 分鐘、轉換約 50 分鐘，期間 Defender 會占用約一顆 CPU 核心)。之後同組建使用快取，只做客製化，約 5–15 分鐘。實際時間依網路與硬體而定，建置中不要重開機或刪除 `Work\`。

```powershell
.\WinBuild.ps1 -Build
.\WinBuild.ps1 -Build -UupId <UUP dump 網址或組建 ID>
.\WinBuild.ps1 -Build -IsoPath <ISO>
```

#### 只取得乾淨 ISO

下載並轉換成乾淨 ISO（已有快取則直接使用），不做客製化

```powershell
.\WinBuild.ps1 -Download [-UupId <UUP dump 網址或組建 ID>]
```

#### 交給 AI 建置最新版本

把下面整段貼給 AI coding agent (需能在這台電腦執行 PowerShell)，由它完成建置並回報 ISO 位置

```text
請在這個 repo (WinBuild) 建置最新版 Windows 11 的客製化 ISO，依序完成並回報每一步的結果：

1. 先讀 README.md、settings.psd1、pipeline.psd1，了解建置流程與設定；不要修改 settings.psd1 與 pipeline.psd1，除非我要求。
2. 檢查需求：PowerShell 7.4 以上 (pwsh)、Windows ADK 部署工具 (oscdimg.exe)、可用磁碟空間至少 40 GB。缺 ADK 時照 README〈需求〉的 winget 指令安裝。
3. 若 Plugins\Kms\config.psd1 不存在，停下來問我 KMS 伺服器位址 (或是否要從 pipeline.psd1 拿掉 Kms)；不要自行填入任何第三方 KMS 伺服器。
4. 執行 .\WinBuild.ps1 -Show，確認流程檢查沒有錯誤。
5. 找最新組建：呼叫 https://api.uupdump.net/listid.php?search=windows%2011&sortByDate=1，挑最新、架構符合 settings.psd1 的 Arch、且不是 Server 的 Windows 11 組建；
   再以 https://api.uupdump.net/listlangs.php?id=<組建 ID> 與 https://api.uupdump.net/listeditions.php?id=<組建 ID>&lang=<Language> 確認有 settings.psd1 的 Language 與 Edition。列出選定的組建名稱、ID，等我確認後再繼續。
6. 以系統管理員身分執行 .\WinBuild.ps1 -Build -UupId <組建 ID>。目前不是系統管理員時，用 Start-Process pwsh -Verb RunAs 啟動並把輸出寫到記錄檔 (Start-Transcript)，等它結束再讀記錄。
   第一次建置某個組建要下載約 10 GB 並轉換成乾淨 ISO，約 1 小時 (中斷後重新執行會續傳)；已有快取時約 5–15 分鐘。過程中不要重開機或刪除 Work\，也不要因為久沒輸出就中止。
7. 建置完成後驗證 Output\ 最新的 ISO：掛載後執行 dism /Get-WimInfo /WimFile:<磁碟>:\sources\install.wim /Index:1，確認 Edition、Version、Languages 都不是 <undefined>，且與選定組建一致；確認後卸載 ISO。
8. 回報：ISO 完整路徑、大小、組建版本、Edition、語言，以及過程中的警告或錯誤。失敗時附記錄檔中的錯誤訊息，不要自行修改程式繞過。
```

#### 安裝後

用產出的 ISO 安裝 Windows 後自動執行目標機時機，執行期放在 `C:\ProgramData\WinBuild\`，記錄在 `Logs\winbuild.log`：

- `Setup`：安裝結束前以 SYSTEM 執行一次
- `FirstLogon`：使用者首次登入後依序執行，`reboot` 步驟會重新開機後接續；某一步失敗時暫停並在公用桌面建立「WinBuild 繼續」捷徑，修正後雙擊從失敗的步驟繼續
- `PerUser`：每位使用者首次登入時以該使用者身分執行一次；某個插件失敗時其餘照常執行，並通知使用者，下次登入重試

### 插件

插件放在 `Plugins\<名稱>\`，入口檔名即時機（例如 `FirstLogon.ps1`，`Offline` 也可用宣告式的 `Offline.psd1` 寫入登錄檔），插件設定放在同資料夾的 `config.psd1`；列在 `pipeline.psd1` 的插件才會執行

| 插件 | 時機 | 內容 |
|---|---|---|
| `Tweaks` | Offline | 系統調校登錄檔 (更新、驅動程式、隱私、廣告、右鍵選單等 26 項) |
| `RemoveOneDrive` | Offline | 移除內建 OneDrive 並以原則封鎖 |
| `EnglishKeyboard` | PerUser | 語言清單加入英文（美式鍵盤） |
| `Personalization` | PerUser | 深色模式、工作列、檔案總管等個人化設定 |
| `DriveLetters` | FirstLogon | 依磁碟區標籤指派代號（`config.psd1`） |
| `Kms` | FirstLogon | 以 KMS 啟用 Windows (`config.psd1`，由 `config.sample.psd1` 複製後填入伺服器) |
| `Winget` | Setup、FirstLogon | 首次登入安裝最新 winget 與 `Packages` (預設 PowerShell 7、Winhance、rtk、VC++ 2015+ 執行階段、Steam)；安裝期間在公用桌面放置「安裝軟體清單.ps1」(預設為 `DesktopPackages`) 與「安裝軟體」捷徑；兩者都依 `AppRoot`、`GameRoot`、`Games`、`FolderNames` 指定安裝位置 (`config.psd1`) |

#### Winget 安裝位置

- `Games` 內的套件 (識別碼不分大小寫) 裝到 `<GameRoot>\<資料夾名稱>`，其他裝到 `<AppRoot>\<資料夾名稱>`；預設 `AppRoot` 為 `D:\Program Files`、`GameRoot` 為 `D:\Games`、`Games` 為 osu!
- 資料夾名稱由 `FolderNames` (`識別碼 = 資料夾名稱`) 設定，預設為應用程式名稱，例如 `Git.Git` 裝到 `D:\Program Files\Git`；沒有列出的套件用識別碼
- Steam 主程式裝到 `D:\Program Files\Steam`，與遊戲庫分開；重灌後在 Steam「設定 > 儲存空間」加入原有的遊戲庫 (例如 `D:\Games\Steam`)
- 根目錄留空或所在磁碟不存在時不指定位置，裝到安裝程式的預設位置；安裝失敗後的重試也不指定位置
- 桌面「安裝軟體清單.ps1」內的 `$AppRoot`、`$GameRoot`、`$Games`、`$FolderNames` 預設來自 `config.psd1`，可直接修改
- 實際以 winget 的 `--location` 指定，只對支援指定位置的安裝程式有效

#### 桌面「安裝軟體」

- 用記事本開啟公用桌面的「安裝軟體清單.ps1」編輯：行首加 `#` 不安裝，新增一行 `'套件識別碼'` 加裝（識別碼可用 `winget search` 查詢）
- 雙擊「安裝軟體」捷徑以系統管理員身分同時安裝清單中的軟體 (最多 16 個同時下載，每 3 秒啟動一個；安裝程式由 winget 一次執行一個，先下載完的先安裝；失敗的套件最後以預設位置單獨重試一次)，視窗顯示進度與結果
- 已安裝的軟體會略過，可以重複執行；清單與捷徑不會自動刪除

### Development

#### Start

使用 `.\dev.ps1` 查看功能

先建置基本環境

```powershell
.\dev.ps1 -Restore
```

#### Test

執行所有 `*.Tests.ps1`：先以 PowerShell 7 全部執行，再以 Windows PowerShell 5.1 執行標記 `-Tag Target` 的測試（會在目標機執行的程式）。需以系統管理員身分執行（登錄檔測試會實際載入登錄檔）

```powershell
.\dev.ps1 -Test
```

#### Lint

靜態分析，預設檢查 Windows PowerShell 5.1 相容性；只在建置端執行的檔案開頭加上 `#Requires -Version 7.4` 即略過相容性檢查

```powershell
.\dev.ps1 -Lint
```

#### VM 驗證

自動測試涵蓋不到安裝程式與目標機實際執行，改版後以 Hyper-V VM 實際安裝驗證

1. 建置後檢查產出 ISO：掛載後執行 `dism /Get-WimInfo /WimFile:<磁碟>:\sources\install.wim /Index:1`，Edition、Version、Languages 不能是 `<undefined>` (否則安裝程式會無法驗證產品金鑰)
2. 建立 VM：Generation 2、Secure Boot 範本 `MicrosoftWindows`、vTPM、4 核心、動態記憶體 4–12 GB、100 GB 系統碟；另加一顆 20 GB 資料碟，事先在主機以 `Mount-VHD` 格式化為 NTFS、標籤 `Data` (DriveLetters 與 Winget 安裝位置都在首次登入判斷，資料碟要在登入前就存在)
3. 開機順序 DVD → 系統碟，開機後約 1–2 秒內按任意鍵才會從 ISO 開機；安裝時選「我沒有產品金鑰」，安裝目標選系統碟
4. 到 OOBE 還沒建立使用者時建立 checkpoint，之後可回復重測首次登入；OOBE 期間 Production checkpoint 會逾時，改用 Standard
5. 建立本機帳號並登入，等待「WinBuild 首次登入設定全部完成」通知，期間不要關機
6. 檢查 (PowerShell Direct 不接受空密碼，從主機收集資料時先替帳號設密碼)：
   - `C:\ProgramData\WinBuild\Logs\winbuild.log`：Setup、PerUser、FirstLogon 各步驟完成；OOBE 暫時帳戶期間不執行首次登入步驟
   - `C:\ProgramData\WinBuild\State\firstlogon.json` 為 `Completed`、`LastError` 為空，首次登入排程已移除
   - 標籤 `Data` 的磁碟為 D 槽；KMS 啟用 (`LicenseStatus = 1`)
   - Winget `Packages` 全部成功，支援指定位置的套件裝在 `D:\Program Files\<資料夾名稱>`、`D:\Games\<資料夾名稱>`
   - 公用桌面有「安裝軟體」捷徑與清單；內建 App 與 `settings.psd1` 的 Apps 一致
   - Tweaks 抽查登錄值、OneDrive 已移除、英文鍵盤與深色模式已套用
7. 驗證通過後更新本文件開頭的「最後一次 VM 驗證」組建與日期
