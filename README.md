# wgq-rustdesk

基于 RustDesk 深度改造的 **纯账号密码零 Key 远程桌面套件**，包含三端客户端（Linux / Windows / Android）、自托管账号与信令服务端，以及 **跨 Linux / Windows 的 DeepSeek Harness (DSH) Web 插件**。

## 目录结构

| 目录 | 说明 |
|---|---|
| `rustdesk/` | Linux / Windows / Android 统一客户端（Workbench UI 风格、全视图连接模式标识、绕过 TUN + LAN/UDP/TCP/IPv6/WebRTC 打洞、`rustdesk-cli` 命令行与 SSH 远程部署） |
| `rustdesk-server/` | 改造版 `hbbs` / `hbbr`（内置 SQLite 账号体系、JWT/Argon2 认证、同账号设备隔离、动态多端口与中继策略热更新、完整 P2P/IPv6/WebRTC 信令） |
| `dsh-plugin/` | `@wgq/dsh-rustdesk` — DeepSeek Harness (DSH) 跨平台 Web 插件（零启动拖累、与后台客户端与托盘生命周期彻底解耦、全配置入口与三端下载中心） |
| `.github/workflows/` | Windows `x64` 客户端自动构建并回传 Release 工作流 |

## 核心特性

- **纯账号零 Key 隔离**：服务端密钥由登录会话静默同步，全程不暴露给客户端与界面；同账号下设备免密直连，跨账号与陌生 ID 强制隔离。
- **Workbench UI 三端统一**：完整移植 `@wgq/workbench-ui` 明暗双主题令牌、4 格运行总览条、分段胶囊导航、呼吸在线绿点、深色终端日志框与 PC 居中弹窗 / 手机底部抽屉。
- **全视图连接模式标识**：实时显示 `内网直连` / `打洞 TCP` / `打洞 UDP` / `IPv6` / `WebRTC P2P` / `中继` + `已绕过TUN`，覆盖远程桌面画布左上角常驻浮层（支持全屏与点击收起）、摄像头、终端、文件传输与被控端窗口。
- **绕过 TUN 与全链路 P2P**：自动识别并绕过代理/VPN TUN 虚拟网卡，支持局域网直连、UDP (KCP) / TCP / IPv6 打洞与 WebRTC ICE 协商。
- **DeepSeek Harness (DSH) 插件**：
  - 兼容 Linux 与 Windows，**不启动额外 sidecar 进程**，零同步 I/O 与零启动拖累（`apply()` `< 1ms`）；
  - DSH 启停/重启**不影响**独立后台服务与系统托盘；
  - 客户端登录、网络/绕过 TUN 配置、设备管理、SSH 部署、运维日志与三端下载全部收口于 DSH Web。

## 三端客户端下载

前往 [GitHub Releases](https://github.com/wug7077-boop/wgq-rustdesk/releases/latest)：

- **Android (`arm64-v8a` APK · RemoteOps)**：`remoteops-1.5.5-android-arm64.apk`
- **Linux (`x86_64 .deb`)**：`rustdesk-1.5.5-linux-amd64.deb`
- **Windows (`x64 .zip`)**：`rustdesk-1.5.5-windows-x64.zip`（由 GitHub Actions `build-windows.yml` 自动构建发布）

## 安装 DSH Web 插件

```bash
git clone https://github.com/wug7077-boop/wgq-rustdesk.git
dsh plugin --profile web add link:./wgq-rustdesk/dsh-plugin
```

重启 `dsh --profile web` 后，在左侧边栏点击 **「远程桌面」** 即可使用全部配置与下载功能。
