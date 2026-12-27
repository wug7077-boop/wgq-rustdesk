# wgq-rustdesk 解耦分层开发环境

将不同技术栈拆分为独立层级，按需构建，宿主机零污染、共享持久化缓存卷：

| 层级 | 镜像 / 入口 | 职责 | 关键依赖 |
|---|---|---|---|
| **L0 插件层** | 宿主机 Node | `dsh-plugin/` 开发与测试 | 本机 `node`（无需 Docker） |
| **L1 核心层** | `dev/Dockerfile.rust-core` | `hbb_common`、`rustdesk` Rust 核心、`rustdesk-server` | Ubuntu 24.04 + Rust + `linux-pkg-config` 系统 dev 库 |
| **L2 Linux 客户端层** | `dev/Dockerfile.linux-flutter` | Linux 桌面端构建与 `.deb` 打包 | L1 + Flutter `3.24.5` + 打包工具 |
| **L3 Android 打包层** | `dev/Dockerfile.android` | Android `arm64-v8a` APK 打包 | L2 + JDK 17 + Android SDK 36 + NDK `r28c` + `cargo-ndk` |
| **L4 Windows 打包层** | `.github/workflows/build-windows.yml` | Windows `x64` 构建发布 | GitHub Actions（零本地依赖） |

## 常用命令

```bash
# 按需构建镜像（可只建 core）
./dev/run.sh build core
./dev/run.sh build linux
./dev/run.sh build android

# 快速运行各层测试
./dev/run.sh test-plugin
./dev/run.sh test-hbb -- bypass_tun --nocapture
./dev/run.sh test-core --lib punch_udp -- --nocapture
./dev/run.sh test-server

# 生成 FFI 桥接与打包客户端（Linux .deb / Android arm64 APK）
./dev/run.sh gen-bridge
./dev/run.sh build-linux-lib
./dev/run.sh build-linux-deb
./dev/run.sh build-android-apk

# 实机网络能力测试（开启 NET_RAW/NET_ADMIN + 关闭代理转发，直测 TUN 绕过）
DEV_NET_CAPS=1 DEV_NO_PROXY=1 ./dev/run.sh test-hbb -- bypass_tun --nocapture

# 进入交互式容器终端
./dev/run.sh shell core
./dev/run.sh exec core -- cargo check --manifest-path rustdesk/Cargo.toml --features linux-pkg-config
```

## 缓存卷说明

构建缓存持久化在 Docker 命名卷中（按宿主机当前 UID/GID 自动授权，不会在工作区生成 root 文件）：

- `wgq-rd-cargo-cache`（`/cache/cargo`）
- `wgq-rd-pub-cache`（`/cache/pub-cache`）
- `wgq-rd-gradle-cache`（`/cache/gradle`）
