# codex-centos7

面向 **CentOS 7.9 / RHEL 7.9（`glibc 2.17`、Linux 内核 `3.10`、无 root、离线/受限环境）** 的 OpenAI Codex CLI 静态整合包自动构建仓库。

## 特性

- **零 `glibc` 依赖**：基于 `openai/codex` 官方 `codex-package-<arch>-unknown-linux-musl.tar.gz`，自动剔除依赖高版本 glibc 的桌面语音运行时（`codex-resources/voice`），并对包内全部 ELF 二进制执行 `readelf` 强审计（架构匹配、无 `PT_INTERP`、无 `NEEDED` 动态库）。
- **内置静态 `ripgrep`**：优先复用官方包内静态 `musl` 版 `rg`，若缺失或变动态则自动回退拉取 `BurntSushi/ripgrep` 静态 `musl` 构建。
- **内置最新 Mozilla CA 根证书**：通过 `SSL_CERT_FILE` 默认启用包内 `certs/cacert.pem`，避免老旧 CentOS 7.9 系统 CA 过期导致 HTTPS 失败（支持 `CODEX_USE_SYSTEM_CA=1` 或自定义 `SSL_CERT_FILE` 覆盖）。
- **CentOS 7.9 3.10 内核开箱适配**：首次运行时自动初始化不覆盖已有文件的安全默认配置（`sandbox_mode = "danger-full-access"`、`approval_policy = "on-request"`、`check_for_update_on_startup = false`），附带 `check.sh`、`install.sh`、`env.sh` 与经 `--strict-config` 校验的 `config.toml.example`。
- **真 CentOS 7.9 容器验证**：GitHub Actions 每日定时追踪 `openai/codex` 新版，并在 `centos:7.9.2009` 容器内完成解压、校验清单、自检、安装与配置解析全流程冒烟测试后自动发布 GitHub Release。

## 在 CentOS 7.9 上使用（免 root）

从本仓库的 **Releases** 页面下载对应版本的 `.tar.gz` 与 `.tar.gz.sha256`：

```bash
sha256sum -c codex-centos7-x86_64-v<VERSION>.tar.gz.sha256
tar -xzf codex-centos7-x86_64-v<VERSION>.tar.gz
cd codex-centos7-x86_64-v<VERSION>

# 1. 运行落地自检
./check.sh

# 2. 直接使用或免 root 安装软链到 ~/.local/bin
./install.sh   # 或直接 ./codex / source ./env.sh
```

更多认证方式（API Key、设备码登录、自建 OpenAI Responses API 网关、代理与 NFS 目录说明）见整合包内的 `README.md`。

## 触发自动构建与本地构建

- **GitHub Actions 自动构建**：
  - 每天 UTC `02:00` 自动检测 `openai/codex` 最新版，如本仓库尚未发布对应 Release 则自动构建并发布。
  - 也可在 **Actions → Build Codex CLI CentOS 7.9 Bundle → Run workflow** 手动指定 `codex_tag`（如 `latest` 或 `rust-v0.179.0`）、`arch`（`x86_64` / `aarch64` / `both`）、`publish_release`、`force_rebuild`。
- **本地构建与端到端验证**：
  ```bash
  ./scripts/codex-centos7/build.sh --tag latest --arch x86_64 --verify
  ```

## 目录结构

```text
.github/workflows/build-codex-centos7.yml   # 自动构建、CentOS 7.9 容器冒烟测试与 Release 发布
scripts/codex-centos7/
├── build.sh                                # 独立构建、静态 ELF 审计、打包与端到端验证脚本
└── assets/                                 # 整合包模板（包装脚本、自检、安装、配置模板与文档）
```
