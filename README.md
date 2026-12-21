# WinBuild

從 UUP dump 建置客製化 Windows ISO。核心只提供流程與修改介面，功能以插件提供。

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

不指定 ISO 時，輸入關鍵字搜尋或貼上 UUP dump 網址選擇組建；乾淨 ISO 快取在 `Work\Cache\`，沒有或設定已變更時才下載並轉換（約 10 GB，中斷後重新執行會續傳）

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
| `Winget` | Setup、FirstLogon | 首次登入安裝最新 winget 與 `Packages` (預設 PowerShell 7、Winhance、rtk、VC++ 2015+ 執行階段、Steam)；安裝期間在公用桌面放置「安裝軟體清單.ps1」(預設為 `DesktopPackages`) 與「安裝軟體」捷徑；兩者都依 `AppRoot`、`GameRoot`、`Games` 指定安裝位置 (`config.psd1`) |

#### Winget 安裝位置

- `Games` 內的套件 (識別碼不分大小寫) 裝到 `<GameRoot>\<識別碼>`，其他裝到 `<AppRoot>\<識別碼>`；預設 `AppRoot` 為 `D:\Program Files`、`GameRoot` 為 `D:\Games`、`Games` 為 Steam 與 osu!
- 根目錄留空或所在磁碟不存在時不指定位置，裝到安裝程式的預設位置；安裝失敗後的重試也不指定位置
- 桌面「安裝軟體清單.ps1」內的 `$AppRoot`、`$GameRoot`、`$Games` 預設來自 `config.psd1`，可直接修改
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
