# AstraCodexGlass · 群星龙王 · Codex Desktop 昼夜动态毛玻璃皮肤

`[中文](#中文) · [English](#english)`

> 给 **Microsoft Store / MSIX 版 OpenAI Codex Desktop** 用的无侵入式 60fps 动态背景皮肤。
> 不改 `WindowsApps`、不改 `app.asar`、不改 `--user-data-dir`、不开任何 TCP 端口 —— 登录态、历史聊天、MCP、项目列表全都原样保留。

![白龙王 · 昼（默认 whisper 双段羽化）](docs/previews/day_whisper.png)

| 白龙王 · 昼（whisper） | 白龙王 · 昼（gallery） | 黑龙王 · 夜（沉浸） | 设置页（原生可读） |
|---|---|---|---|
| ![](docs/previews/day_whisper.png) | ![](docs/previews/day_gallery.png) | ![](docs/previews/night_immersive.png) | ![](docs/previews/settings_clean.png) |

---

## 中文

### 这是什么

一个 PowerShell 脚本宿主 + 一小段注入渲染进程的 JS：把 Codex 右侧工作区的背景换成**昼夜双形态、60fps 无缝循环**的动态壁纸（内置《群星龙王》：黑龙王 · 夜 / 白龙王 · 昼），其余界面一律保持 Codex 原生。

### 卖点

1. **100% 微软签名 `powershell.exe` 驱动，零第三方未签名 `.exe`** —— 不打包任何 unsigned 可执行文件。
2. **零文件篡改、零 Profile 冲突、零本地端口** —— 通过 `Invoke-CommandInDesktopPackage` 进入包上下文，再用 Win32 匿名管道（`CreatePipe` + `STARTUPINFOEX` 句柄继承）喂 `--remote-debugging-pipe`，不监听任何端口。
3. **界面 100% 原生** —— 顶栏、`— □ ×`、左侧栏、输入框、弹窗与右键菜单都不动，只铺右侧工作区。
4. **昼夜各自成体系，托盘实时可调（免重启）** —— 夜间全画布向外羽化（向左 88px 融入侧栏、向上 44px 融入顶栏，不向内发灰）；白天 4 档羽化：`whisper`（默认，右清左隐）/ `gallery` / `soft` / `minimal`。
5. **生产级性能** —— 只向主可见窗口推流，内存 Blob 缓存实现昼夜 < 16ms 瞬切；等 React 主工作区渲染完成才挂载；进「设置」页自动淡出并 `video.pause()`。

### 环境要求

- Windows 10 / 11（x64）
- Microsoft Store 版 **OpenAI Codex Desktop**（已验证 `v26.1123.13983.0`，包族名 `OpenAI.Codex_2p2nqsd0c76g0`）
- 无需管理员权限，无需安装 Node / Python / .NET SDK（宿主在内存里编译 C#）

### 安装

1. 下载本仓库（`Code → Download ZIP`）并解压到任意目录。
2. 双击 **`install.cmd`**：复制到 `%LOCALAPPDATA%\AstraCodexGlass`、对 `.ps1` 执行 `Unblock-File`（不改系统 ExecutionPolicy）、首次安装生成 `config.json`。
3. 双击桌面「Launch Astra Codex Glass」，或运行 `launchers\启动_群星龙王Codex.cmd`。

想开机自动生效：运行一次 `launchers\开启_官方图标自动接管.cmd`，之后点官方 Codex 图标就是带皮肤的。

### 托盘菜单

右下角托盘图标右键即可：昼夜切换 / 白天 4 档羽化 / 画廊亮度 / 主画布柔光 / 背景柔焦（默认 0px 最省）/ 暂停 / 还原 / 官方图标守护开关。

### 换成你自己的壁纸

覆盖这两个文件后重启即可（无需重装）：

```
%LOCALAPPDATA%\AstraCodexGlass\media\day.mp4     白龙王 · 昼
%LOCALAPPDATA%\AstraCodexGlass\media\night.mp4   黑龙王 · 夜
```

建议 **1080p / 60fps / H.264 / 单条 < 10 MB**：字节走内存管道推流，体积越小切换越快；循环请自己保证首尾帧接得上。

### 配置

`%LOCALAPPDATA%\AstraCodexGlass\config.json`（首次安装从 `src/config.default.json` 生成，热重载，改完约 300ms 生效）：

| 字段 | 取值 | 说明 |
|---|---|---|
| `theme` | `day` / `night` | 当前主题 |
| `enabled` | `true` / `false` | 关掉皮肤并还原原生主题 |
| `dayFeatherStyle` | `whisper` / `gallery` / `soft` / `minimal` | 白天羽化档位 |
| `dayBrightness` | `0.72`–`1.15` | 白天画廊亮度 |
| `surfaceAlpha` | `0.04`–`0.40` | 主画布柔光遮罩浓度 |
| `glassBlurPx` | `0`–`8` | 背景柔焦，`0` 最省 |
| `videoOpacity` | `0`–`1` | 视频不透明度 |

### 卸载

双击 **`uninstall.cmd`**：停止托盘与守护 → 还原 Codex 原生主题 → 删除 `%LOCALAPPDATA%\AstraCodexGlass` 与桌面快捷方式。加 `-KeepConfig` 可保留配置。**Codex 本体、登录态、聊天记录不受影响。**

### 安全与隐私

- 不读、不上传任何聊天内容；不联网（除了 Codex 自己）。
- 不写 `WindowsApps`，不动 `app.asar`，不改 `--user-data-dir`。
- 不开放 TCP 端口：CDP 走匿名管道。
- 关闭 Codex 时先 `CloseMainWindow()` 等待最多 6 秒优雅退出，避免 SQLite 留下 `.journal` 只读锁。

### 已知边界

- 只支持 **Store/MSIX** 版 Codex；绿色版、便携版、旧版（`< v26.1123`）的 DOM 结构不同，可能不生效。
- Codex 大版本升级后，右侧不透明垫层节点可能改名，届时需要更新 `src/astra-bootstrap.js` 的探测规则。
- 白天浅色主题下羽化是审美取舍，默认 `whisper` 最稳；觉得挡字就换 `gallery`。

### 架构一句话

`astra_pipe_host.ps1`（签名 PowerShell + 内存编译 C#）负责进包上下文、开匿名管道、把 MP4 分片推给渲染进程；`astra-bootstrap.js` 在渲染进程里等 React hydration、找右侧垫层、挂 `<video>`、识别设置页并暂停；`astra-glass.css` 只做分层与羽化（`#root { isolation: isolate }` + `#astra-main-bg { z-index: -1 }`，绝不给 `#root > *` 全局 z-index）；`sync_codex_theme.ps1` 同步 `config.toml` 的 `[desktop] appearanceTheme`，让标题栏按钮跟着变亮/变暗。

### 致谢

- 无端口、无文件篡改的思路参考了 Chromium `--remote-debugging-pipe` 与 `Invoke-CommandInDesktopPackage` 的公开资料。
- 架构理念向 `Adsadfaf/codex-frontier-ui` 致敬；本项目为**纯签名 PowerShell + C# 零 exe** 重写，并新增 60fps 管道视频流、昼夜双态 UI 同步与双段羽化引擎。

### 许可

代码 MIT（见 `LICENSE`）。内置壁纸素材（`media/day.mp4`、`media/night.mp4`、`docs/previews/*.png`）为作者自绘，**CC BY-NC 4.0：可自由使用、修改、非商业分享，需署名且不得商用**。

---

## English

### What it is

A **non-invasive 60fps animated background skin** for the Microsoft Store / MSIX build of **OpenAI Codex Desktop**. It swaps the right-hand workspace backdrop for a seamless day/night loop (bundled: *Dual Sovereign of the Stars* — Black Sovereign by night, White Sovereign by day) and leaves every native control untouched.

### Highlights

1. **100% Microsoft-signed `powershell.exe`, zero unsigned `.exe`** — no unsigned binary is shipped.
2. **No file tampering, no profile conflicts, no local ports** — enters the package context with `Invoke-CommandInDesktopPackage`, then feeds `--remote-debugging-pipe` through an anonymous Win32 pipe (`CreatePipe` + `STARTUPINFOEX` handle inheritance).
3. **Native UI preserved** — title bar, `— □ ×`, sidebar, composer, dialogs and context menus stay exactly as shipped; only the workspace backdrop is painted.
4. **Day and night are separate designs, live-tunable from the tray** — night feathers outward (88px into the sidebar, 44px into the title bar, never grey haze inward); day ships four presets: `whisper` (default, crisp right / subtle left), `gallery`, `soft`, `minimal`.
5. **Production-grade cost** — streams only to the primary visible window, keeps MP4 bytes in a Blob for `< 16ms` day/night switches, waits for React hydration, and fades out + `video.pause()` on the Settings page.

### Requirements

- Windows 10 / 11 (x64)
- Microsoft Store **OpenAI Codex Desktop** (verified `v26.1123.13983.0`, family `OpenAI.Codex_2p2nqsd0c76g0`)
- No admin rights, no Node / Python / .NET SDK needed (C# is compiled in memory)

### Install

1. `Code → Download ZIP` and extract anywhere.
2. Run **`install.cmd`** — copies into `%LOCALAPPDATA%\AstraCodexGlass`, runs `Unblock-File` on the `.ps1` files (it does **not** change your ExecutionPolicy), and creates `config.json` on first install.
3. Launch the desktop shortcut, or run `launchers\启动_群星龙王Codex.cmd`.

Want it on the official icon? Run `launchers\开启_官方图标自动接管.cmd` once, fully quit Codex from the tray, then click the Codex icon normally.

### Tray

Right-click the tray icon: day/night, four day presets, gallery brightness, canvas veil, background blur (0px by default), pause, restore, native-icon watcher.

### Bring your own wallpaper

Overwrite and restart — no reinstall:

```
%LOCALAPPDATA%\AstraCodexGlass\media\day.mp4
%LOCALAPPDATA%\AstraCodexGlass\media\night.mp4
```

Recommended: **1080p / 60fps / H.264 / under 10 MB per clip** (bytes are piped through memory). Make your loop seamless yourself.

### Config

`%LOCALAPPDATA%\AstraCodexGlass\config.json` (generated from `src/config.default.json`, hot-reloaded ~300ms):

| Field | Values | Meaning |
|---|---|---|
| `theme` | `day` / `night` | active theme |
| `enabled` | `true` / `false` | turn the skin off and restore the native theme |
| `dayFeatherStyle` | `whisper` / `gallery` / `soft` / `minimal` | day feather preset |
| `dayBrightness` | `0.72`–`1.15` | day gallery brightness |
| `surfaceAlpha` | `0.04`–`0.40` | canvas veil strength |
| `glassBlurPx` | `0`–`8` | background blur, `0` is cheapest |
| `videoOpacity` | `0`–`1` | video opacity |

### Uninstall

Run **`uninstall.cmd`**: stops tray + watcher, restores the native theme, deletes `%LOCALAPPDATA%\AstraCodexGlass` and the shortcut. Add `-KeepConfig` to keep settings. **Codex itself, your sign-in and chat history are untouched.**

### Safety

- Reads no chat content, uploads nothing, makes no network calls of its own.
- Never writes `WindowsApps`, never touches `app.asar`, never overrides `--user-data-dir`.
- No TCP listener: CDP runs over an anonymous pipe.
- Closing Codex uses `CloseMainWindow()` and waits up to 6s to avoid a stale SQLite `.journal` lock.

### Known limits

- Store/MSIX build only; portable or older builds have a different DOM.
- After a major Codex update the opaque backdrop node may be renamed — update the probes in `src/astra-bootstrap.js`.
- Day presets are a taste call; `whisper` is the safest default, `gallery` if text legibility matters most.

### Architecture in one line

`astra_pipe_host.ps1` (signed PowerShell + in-memory C#) enters the package context, opens the anonymous pipe and streams the MP4 in chunks; `astra-bootstrap.js` waits for hydration, finds the right-hand backdrop node, mounts a `<video>`, detects the Settings page and pauses; `astra-glass.css` only handles layering and feathering (`#root { isolation: isolate }` + `#astra-main-bg { z-index: -1 }`, never a global z-index on `#root > *`); `sync_codex_theme.ps1` mirrors `config.toml`'s `[desktop] appearanceTheme` so Win32 caption buttons flip light/dark with the theme.

### Credits

- Port-free, no-tamper approach informed by public material on Chromium `--remote-debugging-pipe` and `Invoke-CommandInDesktopPackage`.
- Architecture respects `Adsadfaf/codex-frontier-ui`; this project is a from-scratch **signed-PowerShell + C# zero-exe** implementation adding a 60fps piped video stream, day/night UI sync and a two-segment feather engine.

### License

Code: MIT (`LICENSE`). Bundled wallpaper media (`media/*.mp4`, `docs/previews/*.png`): author-made, **CC BY-NC 4.0 — free to use, modify and share non-commercially, with attribution; no commercial use**.
