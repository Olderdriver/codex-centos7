# Codex CLI v{{CODEX_VERSION}} — CentOS 7.9 ({{ARCH}}) 解压即用整合包

本整合包面向 **CentOS 7.9 / RHEL 7.9（`glibc 2.17`、Linux 内核 `3.10`、无 root、离线/受限环境）** 自动构建，所有可执行文件均为 **`{{ARCH}}-unknown-linux-musl` 纯静态 PIE 二进制**，不依赖宿主机 `glibc` 或 Node.js。

## 包含组件

- `package/bin/codex`：OpenAI Codex CLI `v{{CODEX_VERSION}}`（静态 musl）
- `package/bin/codex-code-mode-host` & `codex-exec-server`：官方伴生静态组件（避免缺失 code-mode host 报错）
- `package/codex-path/rg`：`{{RG_VERSION}}`（静态 musl，与 `bin/rg` 共用）
- `package/codex-resources/bwrap`：静态 musl `bwrap`
- `certs/cacert.pem`：最新 Mozilla CA 根证书（避免老旧 CentOS 7.9 系统 CA 过期导致 TLS 失败）
- `bin/codex` / `./codex`：启动包装脚本（自动注入内置 `rg`、CA 证书，并在首次运行时为 CentOS 7.9 自动生成安全的默认配置）
- `install.sh` / `env.sh` / `check.sh` / `config.toml.example`：安装、环境变量、自检与配置模板

> 说明：官方包中的 `codex-resources/voice` 桌面语音组件动态链接了高版本 `GLIBC`，无法在 CentOS 7.9 运行，已在构建阶段自动剔除，且构建流程对剩余所有 ELF 执行了零动态依赖强制审计。

---

## 快速开始（解压即用，无需 root）

```bash
sha256sum -c {{BUNDLE_NAME}}.tar.gz.sha256
tar -xzf {{BUNDLE_NAME}}.tar.gz
cd {{BUNDLE_NAME}}

# 1. 运行落地自检（校验静态链接与版本）
./check.sh

# 2. 方式 A：直接运行（首次运行若无 ~/.codex/config.toml 会自动初始化 CentOS 7.9 兼容配置）
export OPENAI_API_KEY="sk-..."
printenv OPENAI_API_KEY | ./codex login --with-api-key
./codex

# 2. 方式 B：当前终端临时加入 PATH
source ./env.sh
codex

# 2. 方式 C：安装软链到 ~/.local/bin（推荐日常使用）
./install.sh
```

---

## 认证与自定义模型网关

### 1. 官方 API Key 或账号登录
- API Key 写入本地凭据（推荐，交互与 `exec` 模式通用）：
  ```bash
  export OPENAI_API_KEY="sk-..."
  printenv OPENAI_API_KEY | codex login --with-api-key
  ```
- 非交互 `codex exec` 临时传环境变量：
  ```bash
  export CODEX_API_KEY="sk-..."
  codex exec "summarize this repo"
  ```
- 或使用设备码登录（适合无浏览器 SSH 终端）：
  ```bash
  codex login --device-auth
  ```

### 2. 对接自建 / 第三方 OpenAI Responses API 网关
参考 `config.toml.example` 编辑 `~/.codex/config.toml`（注意 `v{{CODEX_VERSION}}` 使用 `wire_api = "responses"`）：

```toml
sandbox_mode = "danger-full-access"
approval_policy = "on-request"
check_for_update_on_startup = false

model_provider = "custom"
model = "gpt-5.4"

[model_providers.custom]
name = "Custom OpenAI-Compatible"
base_url = "https://your-gateway.example.com/v1"
env_key = "OPENAI_API_KEY"
wire_api = "responses"
```

---

## CentOS 7.9 常见问题与开关

1. **为什么默认 `sandbox_mode = "danger-full-access"`？**
   CentOS 7.9 内核为 `3.10`，不支持 Landlock 及新版 Linux 命名空间沙箱特性。关闭内置沙箱并保留 `approval_policy = "on-request"`，既能正常执行命令又可在执行前人工确认。若用于无人值守自动化脚本，可改用 `codex exec --dangerously-bypass-approvals-and-sandbox "..."`。
2. **公司内网自签/代理根证书（MITM CA）**
   包装脚本默认启用包内 `certs/cacert.pem`。如果内网 HTTPS 代理使用公司自签根证书并已写入宿主机系统证书库，请设置：
   ```bash
   export CODEX_USE_SYSTEM_CA=1
   # 或者直接指定公司 CA 证书文件：
   export SSL_CERT_FILE=/path/to/company-ca.pem
   ```
3. **代理环境变量**
   直接按标准方式设置 `HTTPS_PROXY` / `HTTP_PROXY` / `NO_PROXY` 即可。
4. **`$HOME` 挂载在 NFS 上时 SQLite 卡顿或锁冲突**
   企业/HPC 集群常见 `$HOME` 在 NFS 上。建议把状态目录指到**非 `/tmp` 的本地盘目录**（Codex 会跳过系统临时目录 `/tmp` 下的 helper 初始化）：
   ```bash
   export CODEX_HOME="/var/tmp/$USER/codex"   # 或本地盘如 /scratch/$USER/codex
   ```
   或使用 Codex 自带的 `codex migrate-nfs-db`（实验性）。
5. **终端颜色异常 / 乱码**
   确保终端设置了 256 色和 UTF-8 locale，例如：
   ```bash
   export TERM=xterm-256color
   export LANG=en_US.UTF-8
   ```
6. **关闭包装脚本的首次自动初始化配置**
   设置 `export CODEX_NO_AUTO_CONFIG=1`。
