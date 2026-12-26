# `@wgq/dsh-rustdesk` — DeepSeek Harness 跨平台远程桌面插件

兼容 **Linux** 与 **Windows** 的 DeepSeek Harness (DSH) Web 客户端插件，为 `wgq-rustdesk`（纯账号零 Key 远程桌面）提供统一 Web 配置工作台与三端下载入口。

## 核心特性

1. **零启动拖累**：
   - 不额外拉起 sidecar HTTP 进程，直接挂载在 DSH 原生 `ctx.webServer` 的 `/rustdesk/api` 前缀下（接入官方 `ctx.connection.admit()` 会话准入闸门）。
   - `apply(ctx)` 启动阶段**零同步 I/O、零子进程、零网络探测**（注册耗时 `< 1ms`）；所有状态采集与 CLI 查询均在打开 Web 面板时惰性执行。
   - 浏览器端 `client.js` 零第三方依赖，仅在打开面板时按需注入 `@wgq/workbench-ui` 样式（自动桥接 DSH `--dsw-alias-*` 明暗主题变量）。
2. **与 DSH 生命周期彻底解耦**：
   - Linux 通过 `systemd` (`rustdesk.service`) / 独立 detached 进程 + `~/.config/autostart/wgq-rustdesk-tray.desktop` 运行后台服务与系统托盘；
   - Windows 通过 Windows Service (`RustDesk`) / 独立 detached 进程 + 启动文件夹 `wgq-rustdesk-tray.vbs` 运行后台服务与托盘；
   - DSH 启动、重载或关闭**绝不会**停止后台 RustDesk 服务、系统托盘或已建立的远控会话。
3. **DSH Web 全功能配置入口**：
   - 账号登录/切换/退出（全程零 Key，密码仅经 stdin 传递）
   - 客户端网络/穿透开关（绕过 TUN、UDP/TCP/IPv6 打洞、WebRTC、局域网发现、WebSocket、硬编解码）直接读写本机 `RustDesk_local.toml`
   - 同账号设备管理（一键拉起桌面 / 文件传输 / 终端 / 无头远程命令 / 解绑）
   - SSH 远程检测/部署服务端与注册账号
   - 管理员运维（服务端概览、脱敏日志终端、一键重启、设备踢下线）
4. **三端客户端下载中心**：
   - 内置 **Android (`arm64-v8a` APK)**、**Linux (`x86_64 .deb`)**、**Windows (`x64`)** 下载卡片，默认指向 GitHub Releases 公开直链，同时支持本机构建包局域网直下与自定义镜像覆盖。

## 安装到 DeepSeek Harness

```bash
# 方式一：本地开发链接（Linux / Windows 均支持）
dsh plugin --profile web add link:/path/to/wgq-rustdesk/dsh-plugin

# 方式二：直接从 GitHub 安装（或 clone 后链接 dsh-plugin 目录）
git clone https://github.com/wug7077-boop/wgq-rustdesk.git
dsh plugin --profile web add link:./wgq-rustdesk/dsh-plugin
```

并在 `~/.dsh/profiles/web/package.json` 的 `dsh.profile.bundles` 中确保包含 `"@wgq/dsh-rustdesk"`，随后重启 `dsh --profile web`。

## 测试

```bash
cd dsh-plugin
npm test
```
