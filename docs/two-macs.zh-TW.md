# 以兩台 Mac 預熱

[English](two-macs.md) · 繁體中文 · [返回說明](../README.zh-TW.md)

**由常開的 Mac 於指定時間送出訊息，使額度在工作期間重置。** 工作用的 Mac 可保持闔上。
只有一台 Mac 時無須閱讀本頁：執行 `./install.sh prewarm`，再於 App 設定時間。

## 架構

![工作用的 Mac 經 SSH 設定時間，常開的 Mac 依排程送出訊息](images/two-macs.zh-TW.svg)

| | 電腦 | 職責 | 安裝指令 |
|:-:|---|---|---|
| ![](icons/laptop.svg) | **工作用的 Mac** | 顯示額度、設定排程 | `QW_SERVER=<主機名稱> ./install.sh app` |
| ![](icons/server.svg) | **常開的 Mac** | 執行排程、送出訊息、回報結果 | `./install.sh server` |

Claude 與 Antigravity 的額度由工作用的 Mac 查詢；Codex 的額度由常開的 Mac 查詢，經 SSH 傳回。

## 事前準備

| | 條件 | 說明 |
|:-:|---|---|
| ![](icons/moon.svg) | 保持開機並登入桌面 | 排程僅於桌面登入期間執行 |
| ![](icons/lock.svg) | SSH 金鑰連線 | 工作用的 Mac 可免密碼連線至常開的 Mac |
| ![](icons/key.svg) | 於常開的 Mac 登入工具 | 須在該電腦的畫面操作。登入資料存於鑰匙圈，經 SSH 登入無效 |

預熱訊息由官方工具送出，QuotaWindow 不保存登入憑證。

## 安裝

**步驟一：常開的 Mac**

```bash
git clone https://github.com/weichenyeh/quota-window.git && cd quota-window
./install.sh server
```

僅設定已安裝的工具，完成後列出尚缺的條件。請留意：

- Claude 的每日預熱於安裝後即啟用，預設時間為 08:00。
- 已安裝 Claude Code 時，可能要求管理員密碼，用於設定停電後自動開機。

**步驟二：工作用的 Mac**

```bash
git clone https://github.com/weichenyeh/quota-window.git && cd quota-window
QW_SERVER=my-mac-mini ./install.sh app
```

`my-mac-mini` 請替換為 SSH 連線使用的主機名稱。

## 操作

<img src="images/schedule.png" width="376" alt="具有預熱控制的卡片，編號對應下表">

| 編號 | 項目 | 功能 |
|:-:|---|---|
| 1 | 每日預熱 | 啟用或停用，並顯示下次送出的時間 |
| 2 | Weekdays、Weekends | 平日與週末的時間；按 Return 儲存並同時啟用 |
| 3 | Prewarm now | 立即送出一次 |
| 4 | On reset | 每週額度重置後送出一次，啟動新的一週（僅 Antigravity） |

- **起始時間標記**：▲ 為預熱啟動，● 為其他使用啟動。
- **隱藏卡片**：不影響排程。
- **每週額度用盡**：暫停送出，重置後自動恢復。
- **終端機**：`prewarm` 指令提供相同功能，訊息目前為中文。

## 維護

| | 情況 | 處理方式 |
|:-:|---|---|
| ![](icons/battery.svg) | 重新開機或停電 | 登入桌面後排程始恢復。啟用自動登入可免人工操作，但須停用 FileVault，磁碟內容將失去加密保護 |
| ![](icons/signin.svg) | Claude 登入約 30 天到期 | 到期前三天卡片顯示鑰匙圖示；於常開的 Mac 重新登入 |
| ![](icons/clock.svg) | 修改時間 | 使用 App 或 `prewarm`。`sync.sh` 與 `toggle.sh on` 會還原為每日單一時間 |

## 移除

於常開的 Mac 執行：

```bash
for name in com.autowake.ping com.autowake.caffeinate com.yeh.codex-autowake com.yeh.agy-autowake com.yeh.agy-autowake.watch com.yeh.agy-autowake.watch-at com.yeh.prewarm.check; do
  launchctl bootout "gui/$(id -u)/$name" 2>/dev/null
  rm -f ~/Library/LaunchAgents/$name.plist
done
./install.sh uninstall
```

紀錄與設定保留於 `~/.claude-autowake`、`~/.codex-autowake` 及 `~/.agy-autowake`，可自行刪除。自動開機時間以 `pmset -g sched` 查看，以 `sudo pmset repeat cancel` 取消。
