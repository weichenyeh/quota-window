# 兩台 Mac：定時開始計算額度

[English](two-macs.md) · 繁體中文

**由保持開機的 Mac 在你開始工作前送出一句話，讓五小時的額度在工作途中重置。**
假設你 16:00 開始工作：額度若從 12:00 算起，17:00 就會重置；若從 16:00 算起，要等到 21:00。在那之前，筆電可以一直闔著。

這個做法稱為預熱（prewarm）。它會送出真正的訊息，消耗少量額度，不會增加額度。

## 需要準備

- 另一台保持開機、已登入桌面的 Mac，並能以 SSH 金鑰連線。
- **在那台 Mac 上**安裝並登入 Claude Code、Codex 或 Antigravity 的命令列工具。請在它自己的畫面開啟終端機登入。
  透過 SSH 登入沒有作用，因為登入資料存放在登入鑰匙圈，SSH 無法開啟。

QuotaWindow 不會保存這些登入資料。每一次定時訊息都由該工具自己送出。

```mermaid
flowchart LR
  subgraph work["工作用的 Mac"]
    app["QuotaWindow"]
    cli["Claude Code、Antigravity"]
  end
  subgraph always["保持開機的 Mac"]
    prewarm["預熱排程"]
    tools["Claude Code、Codex、Antigravity"]
  end
  app -->|讀取額度| cli
  app -->|經 SSH 修改時間、讀取狀態與 Codex 額度| prewarm
  prewarm -->|時間到時送出一句話| tools
```

## 安裝

在保持開機的 Mac 上：

```bash
git clone https://github.com/weichenyeh/quota-window.git && cd quota-window
./install.sh server
```

只會設定找得到的工具，最後以 `prewarm doctor` 列出還缺什麼。Claude 的排程安裝後即為**開啟**，時間是 08:00。
如果安裝了 Claude Code，可能會要求輸入密碼，用來設定停電後自動開機。

在工作用的 Mac 上，填入你使用 `ssh` 連線時的名稱：

```bash
QW_SERVER=my-mac-mini ./install.sh app
```

## 使用

<img src="images/schedule.png" width="376" alt="有預熱按鈕的卡片，編號對應下方說明">

1. **時鐘**開啟或關閉每日預熱，並顯示下一次送出的時間。
2. **Weekdays 與 Weekends** 是平日與週末的時間。輸入後按 Return 儲存，同時會開啟每日預熱。
3. **Prewarm now** 立刻送出一次。
4. **On reset**（Antigravity）在每週額度重置後送出一次，讓新的一週立即開始計算。

開始時間旁的 ▲ 表示由預熱開始，● 表示由其他使用開始。

隱藏卡片不會停止排程。每週額度用完時，重置之前不會送出。在終端機輸入 `prewarm` 也能做同樣的事，目前訊息為中文。

## 保持運作

- **重新開機後要登入。** 排程只在有人登入桌面時執行。自動登入能在停電後自行恢復，但必須關閉 FileVault，拿到電腦的人就能讀取磁碟。
  若保持 FileVault 開啟，每次重新開機後請手動登入。
- **Claude 大約每 30 天要重新登入。** 到期前三天，卡片會顯示鑰匙與剩餘天數。
- **請用 `prewarm` 或 App 修改時間。** `server/claude/sync.sh` 與 `toggle.sh on` 會改回每天同一個時間。

## 移除保持開機那一台的設定

```bash
for name in com.autowake.ping com.autowake.caffeinate com.yeh.codex-autowake com.yeh.agy-autowake com.yeh.agy-autowake.watch com.yeh.agy-autowake.watch-at com.yeh.prewarm.check; do
  launchctl bootout "gui/$(id -u)/$name" 2>/dev/null
  rm -f ~/Library/LaunchAgents/$name.plist
done
./install.sh uninstall
```

紀錄與設定仍留在 `~/.claude-autowake`、`~/.codex-autowake` 與 `~/.agy-autowake`，可自行刪除。
`pmset -g sched` 會列出自動開機的時間，`sudo pmset repeat cancel` 可以取消。
