# QuotaWindow

[English](README.md) · 繁體中文

**於 Mac 選單列查看 Claude Code、Codex 與 Antigravity 的額度，並以預熱讓額度在工作期間重置。**

![QuotaWindow：於 Mac 選單列查看 Claude Code、Codex 與 Antigravity 的額度。一個下午，用滿兩輪額度](docs/images/hero.zh-TW.png)

| | 特點 | 說明 |
|:-:|---|---|
| ![](docs/icons/gauge.svg) | **集中檢視** | 三項服務的五小時與每週額度、重置時間，一次呈現 |
| ![](docs/icons/send.svg) | **[預熱](#預熱)**（選用） | 於工作前送出一則簡短訊息，提前啟動五小時計時，使額度在工作期間重置 |
| ![](docs/icons/shield.svg) | **不保存憑證** | 由各服務的官方工具查詢，不要求另行登入 |
| ![](docs/icons/chart.svg) | **不消耗額度** | 查詢不送出訊息，亦不啟動五小時計時 |

> **預覽版本。** 1.0 之前，設定與介面仍可能改變（[版號的意義](RELEASING.md#what-a-number-promises)，英文）。已於 Apple 晶片、macOS 26 驗證；macOS 13 至 15 及 Intel 機型尚未驗證。

## 安裝

**系統需求**：macOS 13 以上，並已安裝及登入至少一項工具：
[Claude Code](https://code.claude.com/docs/en/setup)、[Codex CLI](https://developers.openai.com/codex/cli/) 或 Antigravity CLI。Codex、ChatGPT 或 Gemini 桌面 App 內附的版本亦可。

```bash
xcode-select --install        # Apple 編譯工具，已安裝者略過
git clone https://github.com/weichenyeh/quota-window.git
cd quota-window
./install.sh
```

安裝程式於本機完成編譯，存入「應用程式」後啟動。執行 `./install.sh --check` 可預覽將進行的變更。

### 由 AI 工具代為安裝

將下列文字貼至 Mac 上的 Claude Code、Codex CLI 或 Antigravity CLI。網頁版聊天無法在電腦上執行指令，因此不適用。

```text
請從 https://github.com/weichenyeh/quota-window 將 QuotaWindow 安裝到這台 Mac。
先下載到一個可以長期保留的資料夾，並先讀完其中的 README.zh-TW.md。
執行 ./install.sh --check 並讓我看結果，沒有問題再執行 ./install.sh。
需要我輸入密碼、同意或登入時，請停下來告訴我。
```

執行指令之前，AI 工具會先徵求同意。若缺少 Apple 編譯工具，macOS 會開啟視窗，須由本人確認。

### 一台或兩台 Mac

**一台 Mac 即可使用全部功能。** 第二台僅用於讓[預熱](#預熱)在平時使用的 Mac 睡眠時仍準時送出。

| 需求 | 執行的指令 | 預熱送出的時間 |
|---|---|---|
| 查看額度 | `./install.sh` | 不送出 |
| 以一台 Mac 查看額度並預熱 | `./install.sh prewarm` | 電腦開啟時準時送出；睡眠時於喚醒後送出 |
| 另有一台保持開機的 Mac | 於該電腦執行 `./install.sh server`，再於本機執行 `QW_SERVER=<SSH 主機名稱> ./install.sh app` | 準時送出，本機闔上亦然 |

安裝預熱後，每張卡片右上方會出現時鐘按鈕。展開卡片即可設定時間，設定之前不會送出任何訊息。使用兩台 Mac 時，請先閱讀[以兩台 Mac 預熱](docs/two-macs.zh-TW.md)。

<details>
<summary>以範例資料試用（無須帳號）</summary>

```bash
./app/scripts/build.sh --no-dmg
open -n app/build/QuotaWindow.app --args --demo
```

</details>

## 介面

點選選單列圖示開啟面板，每份額度對應一張卡片。介面文字為英文。

<img src="docs/images/panel.png" width="376" alt="面板，編號對應下表">

| 編號 | 項目 | 內容 |
|:-:|---|---|
| 1 | Session | 五小時額度、重置時間與剩餘時間；Not started 表示尚未啟動計時 |
| 2 | 圓點 | 本次計時的起始時間 |
| 3 | Week | 每週額度，寫法相同 |
| 4 | 箭頭 | 展開詳細資訊，包含最近七天的用量統計 |
| 5 | 重新整理 | 立即更新；平時每兩分鐘自動更新 |
| 6 | 卡片設定 | 調整順序、隱藏卡片、查看版本 |

- **顏色**：綠色為未滿 50%，橘色為 50% 以上，紅色為 80% 以上。
- **右鍵選單**：更新頻率，以及登入時自動啟動（Launch at Login）。
- **Antigravity**：Gemini 與 Claude 模型分別計算額度，故列為兩張卡片；「Antigravity › Claude」與 Claude 訂閱無關。

## 預熱

**額度自第一則訊息起算，五小時後重置。** 預熱於工作前送出一則簡短訊息，提前啟動計時，使重置時間落在工作期間。

![未預熱時，第一輪額度於 15:30 用完，須等到 18:00；於 10:30 送出一則訊息後，第二輪額度於 15:30 接上](docs/images/prewarm.zh-TW.gif)

上圖假設一輪額度可工作 2.5 小時，因此開工前 2.5 小時是最適合預熱的時間。預熱不會增加總額度：訊息本身消耗少量額度，所有用量仍計入每週額度。設定方式見[一台或兩台 Mac](#一台或兩台-mac)。

## 運作方式

![QuotaWindow 向本機的官方工具查詢，各工具以使用者的登入連線至服務商](docs/images/how-it-works.zh-TW.svg)

**QuotaWindow 僅接收已用比例與重置時間。** 登入與連線均由官方工具處理。

| 程式 | 讀取 | 寫入 | 連線 |
|---|---|---|---|
| QuotaWindow | 官方工具的查詢結果 | 應用程式設定、`~/.cache/quotawindow/usage.json` | 無 |
| 七天統計 | 本機的 Claude Code 與 Antigravity 對話紀錄 | `~/.cache/quotawindow/habits.json`：用量、專案名稱、部分對話的開頭文字 | 無 |
| 官方工具 | 各自的登入與設定 | 各自的檔案 | 所屬服務商 |

無須管理員密碼、完整磁碟取用權限或輔助使用權限，亦不建立背景工作。選擇安裝預熱時，才會於 `~/Library/LaunchAgents` 加入排程。Claude 五小時額度首次超過 75% 時，macOS 將詢問是否允許通知。

### 如何判斷已安裝的工具

啟動及按下重新整理時，依下列順序尋找；均未找到者，不顯示卡片。

1. 使用者指定的路徑
2. 終端機實際執行的版本
3. 常用安裝位置，例如 `~/.local/bin` 與 Homebrew
4. Codex、ChatGPT 或 Gemini 桌面應用程式內附的版本

指定路徑：`defaults write io.github.weichenyeh.QuotaWindow claudePath /完整/路徑/claude`，Codex 與 Antigravity 分別使用 `codexPath` 與 `agyPath`。

## 更新與移除

```bash
git pull && ./install.sh      # 更新，前一版保留於 ~/.quotawindow/backup
./install.sh uninstall        # 移除應用程式、設定與暫存資料
```

## 疑難排解

無法取得額度時，卡片會以處理方式取代數字：

<img src="docs/images/signed-out.png" width="376" alt="尚未登入時，卡片顯示應執行的指令">

| 卡片訊息 | 原因 | 處理方式 |
|---|---|---|
| Run “…” in Terminal | 該工具尚未登入 | 於終端機執行所示指令並登入，再重新整理 |
| No current limit data | 尚無進行中的額度，或以 API 金鑰登入 | 使用該工具一次，或改以訂閱帳號登入 |
| … did not answer | 查詢逾時 | 檢查網路連線，再重新整理 |
| 未顯示卡片 | 找不到該工具，或卡片已隱藏 | 於卡片設定確認；標示 Not installed 者，執行 `./install.sh --check` |

### 仍無法解決

於 `quota-window` 資料夾執行下列指令，並將結果貼至 [Issue](https://github.com/weichenyeh/quota-window/issues/new/choose)：

```bash
./install.sh --report
```

內容包含版本、各工具的位置，以及額度能否讀取；無法讀取時，另附該工具的回應。
家目錄與電子郵件已自動替換，且不會傳送至任何地方。張貼前請先看過一次。

## 關於本專案

- **來源**：以 Dan Butuc 的 [Claude Usage Monitor](https://github.com/theDanButuc/Claude-Usage-Monitor) 於 2026 年 4 月的版本為基礎，並保留其提交紀錄。2026 年 12 月起加入 Codex、Antigravity 與預熱；自 0.1.0 起，額度一律由官方工具查詢。
- **驗證方式**：每次修改皆於 GitHub 執行測試；發行之前，另於全新的 macOS 虛擬機完成安裝、更新與移除。詳見[發行流程](RELEASING.md)（英文）。
- **維護情況**：由一人維護並每日使用，於空閒時間修正。[提交紀錄](https://github.com/weichenyeh/quota-window/commits/main)可查看進行中的工作，[更新紀錄](CHANGELOG.md)列出各版本的變更。
- **後續規劃**：驗證 macOS 13 至 15。進入 1.0 的條件見[版號的意義](RELEASING.md#what-a-number-promises)（英文）。

### 支持本專案

QuotaWindow 免費提供，所有功能皆可使用。若它讓您少等了一輪額度，歡迎：

- **[於 Ko-fi 請作者喝杯咖啡](https://ko-fi.com/weichenyeh)**
- **為本專案加上星號**，讓更多人找得到
- **[回報在哪一步停住](https://github.com/weichenyeh/quota-window/issues/new/choose)**，這是目前最有幫助的事

## 相關文件

| | 文件 | 內容 |
|:-:|---|---|
| ![](docs/icons/server.svg) | [以兩台 Mac 預熱](docs/two-macs.zh-TW.md) | 由另一台常開的 Mac 準時預熱 |
| ![](docs/icons/file.svg) | [更新紀錄](CHANGELOG.md) | 各版本的變更（英文） |
| ![](docs/icons/shield.svg) | [安全說明](SECURITY.md) | 憑證處理與問題通報（英文） |
| ![](docs/icons/reset.svg) | [發行流程](RELEASING.md) | 測試與發行步驟（英文） |
| ![](docs/icons/send.svg) | [參與方式](CONTRIBUTING.md) | 回報問題與提交修改（英文） |

## 授權

採用 [MIT 授權](LICENSE)，與 Claude Usage Monitor 相同；
服務標誌取自 [CodexBar](https://github.com/steipete/CodexBar)（MIT，© 2026 Peter Steinberger），圖示取自 [Lucide](https://lucide.dev)（ISC）。與 Anthropic、OpenAI 及 Google 無關。
