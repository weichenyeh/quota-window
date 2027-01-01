# QuotaWindow

[English](README.md) · 繁體中文

**在 Mac 的選單列，查看 Claude Code、Codex 與 Antigravity 各剩多少額度。**
每一種訂閱都有五小時與每週兩種上限。QuotaWindow 把它們並排顯示，讓你知道現在該用哪一個，其他的何時恢復。

![選單列上各工具已使用的比例](docs/images/menu-bar.png)

- **不必另外登入。** 它詢問你已經登入的命令列工具，不會接觸密碼或登入憑證。
- **查看不消耗額度。** 讀取時不會送出訊息給模型，也不會讓五小時開始計算。
- **一台 Mac 就能使用。** 如果另有一台保持開機的 Mac，還可以[定時開始計算額度](docs/two-macs.zh-TW.md)。

> 目前是預覽版。已在 Apple 晶片與 macOS 26 測試。程式以 macOS 13 以上為目標，較舊的系統與 Intel 機型尚未測試。

## 安裝

需要 macOS 13 以上，並至少安裝且登入下列一種工具：[Claude Code](https://code.claude.com/docs/en/setup)、
[Codex 命令列工具](https://developers.openai.com/codex/cli/)或 Antigravity 命令列工具。

```bash
xcode-select --install        # Apple 免費的編譯工具，已安裝可略過
git clone https://github.com/weichenyeh/quota-window.git
cd quota-window
./install.sh
```

程式會在你的 Mac 上編譯，放進「應用程式」並開啟。想先知道它會做什麼，可以執行 `./install.sh --check`，這個指令不會改動任何東西。

**只想先看看？** 下面的指令顯示範例數字，不需要帳號：

```bash
./app/scripts/build.sh --no-dmg
open -n app/build/QuotaWindow.app --args --demo
```

## 畫面說明

點選選單列的圖示就會開啟面板。每一份額度有一張卡片，沒有安裝的工具不會出現。介面文字為英文。

<img src="docs/images/panel.png" width="376" alt="面板上有四張卡片，編號對應下方說明">

1. **Session** 是五小時的額度，旁邊寫著多久後重置。Not started 表示還沒開始計算，下一次使用才開始。
2. **圓點**旁的時間，是這五小時開始計算的時刻。
3. **Week** 是每週的額度，旁邊寫著重置的日子與時間。
4. **箭頭**可以展開卡片。Claude 與 Antigravity 會多顯示最近七天每次送出的份量。
5. **重新整理**會再讀取一次。平時每兩分鐘自動更新。
6. **卡片設定**可以調整順序與隱藏卡片。

橫條未滿 50% 為綠色，50% 起為橘色，80% 起為紅色。

<img src="docs/images/cards.png" width="376" alt="卡片設定：拖曳調整順序，以開關隱藏">

在選單列圖示上按右鍵，可以調整更新間隔，或以 **Launch at Login** 設定登入時自動開啟。

**Antigravity 有兩張卡片**，因為其中的 Gemini 模型與 Claude 模型分開計算額度。「Antigravity › Claude」不是你的 Claude 訂閱。

## 運作方式

```mermaid
flowchart LR
  subgraph mac["你的 Mac"]
    app["QuotaWindow"]
    claude["Claude Code"]
    codex["Codex 命令列工具"]
    agy["Antigravity 命令列工具"]
  end
  subgraph cloud["服務商"]
    anthropic["Anthropic"]
    openai["OpenAI"]
    google["Google"]
  end
  app -->|查詢額度| claude
  app -->|查詢額度| codex
  app -->|查詢額度| agy
  claude -->|使用自己的登入| anthropic
  codex -->|使用自己的登入| openai
  agy -->|使用自己的登入| google
```

QuotaWindow 本身不連線到網路。各工具使用自己的登入查詢，只回覆已使用的比例與重置時間。

| 程式 | 讀取 | 寫入 | 連線對象 |
|---|---|---|---|
| QuotaWindow | 各工具的回覆 | 自己的設定，以及 `~/.cache/quotawindow/usage.json`，內容為比例與重置時間 | 無 |
| 最近七天的統計 | 這台 Mac 上 Claude Code 與 Antigravity 的對話紀錄 | `~/.cache/quotawindow/habits.json`，內容為用量、專案名稱與部分對話開頭的幾個字 | 無 |
| Claude Code、Codex、Antigravity | 各自的登入與設定 | 各自的檔案 | 各自的服務商 |

不需要管理員密碼、完整磁碟取用權限或輔助使用權限，也不會加入背景工作。Claude 的五小時額度第一次超過 75% 時，macOS 會詢問是否允許通知。

## 更新與移除

```bash
git pull && ./install.sh      # 更新；前一版保留在 ~/.quotawindow/backup
./install.sh uninstall        # 移除程式、設定與暫存資料
```

## 卡片沒有數字時

| 卡片顯示 | 處理方式 |
|---|---|
| 提到在 Terminal 執行 `claude`、`codex login` 或 `agy` | 在終端機登入該工具，再按重新整理 |
| No current limit data | 工具沒有回報進行中的額度。使用一次後再重新整理；以 API 金鑰登入沒有訂閱額度 |
| did not answer | 檢查網路，再按重新整理 |
| 缺少某張卡片 | 執行 `./install.sh --check`，查看找到了哪些工具 |

仍然無法解決時，請[回報問題](https://github.com/weichenyeh/quota-window/issues)，並附上卡片設定頁下方的版本。請勿附上電子郵件、登入憑證或對話紀錄。

## 其他文件

- [兩台 Mac：定時開始計算額度](docs/two-macs.zh-TW.md)
- [更新紀錄](CHANGELOG.md)、[安全說明](SECURITY.md)、[發行步驟](RELEASING.md)（英文）

QuotaWindow 由 Dan Butuc 的 [Claude Usage Monitor](https://github.com/theDanButuc/Claude-Usage-Monitor)（MIT）修改而來。
各服務的標誌取自 [CodexBar](https://github.com/steipete/CodexBar)（MIT，© 2026 Peter Steinberger）。
本專案與 Anthropic、OpenAI、Google 沒有關聯。採用 [MIT 授權](LICENSE)。
