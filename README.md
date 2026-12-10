# rclone-gdrive-menubar

轻量级原生 macOS 状态栏应用（Swift / AppKit）+ 本地实时 Web 监控面板，用于监控 `rclone mount` 挂载 Google Drive 时的实时上传进度、速率、VFS 排队队列与缓存占用。

## 功能特性

- **原生零依赖**：仅使用 macOS 自带 Swift 与 AppKit 编译，产物约 235 KB，不占 Dock（`LSUIElement`）。
- **状态栏实时指示**：
  - 全部已同步：显示云朵对勾图标（SF Symbols，自动适配浅色/深色菜单栏）
  - 等待上传：显示 `待上传(N)`
  - 正在传输：实时显示 `百分比 · 速率`（如 `42% · 3.2 MB/s`）或 `N个 · 速率`
  - 断开连接：显示 `未连接`
- **下拉菜单详情**：展示当前活跃传输进度、VFS 等待队列、最近 5 条完成记录、本地缓存占用，以及快捷操作（在 Finder 打开 `~/GoogleDrive`、打开 Web 面板、重新挂载）。
- **内置 Web 监控页**：`webgui/index.html` 可直接通过 rclone 的 `--rc-files` 参数托管在 `http://127.0.0.1:5572/`。

## 前置要求

- macOS 14+（Apple Silicon 或 Intel）与 Xcode Command Line Tools（提供 `swiftc`）
- `rclone mount` 启动时开启本地 RC 接口：

```bash
rclone mount gdrive: ~/GoogleDrive \
  --volname GoogleDrive \
  --vfs-cache-mode full \
  --vfs-cache-max-size 10G \
  --vfs-cache-max-age 24h \
  --dir-cache-time 72h \
  --poll-interval 1m \
  --noappledouble=false \
  --rc \
  --rc-addr 127.0.0.1:5572 \
  --rc-no-auth \
  --rc-files ~/.config/rclone/webgui
```

## 编译与安装

```bash
chmod +x build.sh

# 仅编译安装到 ~/Applications/GDriveStatus.app（并同步 webgui）
./build.sh

# 编译安装并配置开机自启 LaunchAgent
./build.sh --install-agent
```

## 文件结构

- `main.swift` — macOS 状态栏应用源码（轮询 `http://127.0.0.1:5572` 的 `/core/stats`、`/vfs/stats`、`/vfs/queue`、`/core/transferred`）
- `Info.plist` — 应用包配置（`LSUIElement = true`、允许本地回环 HTTP）
- `webgui/index.html` — 零依赖本地 Web 实时监控面板
- `build.sh` — 一键编译、签名、安装与 LaunchAgent 配置脚本

## License

MIT
