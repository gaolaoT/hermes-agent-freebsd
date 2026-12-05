# 在 serv00.net（FreeBSD）上运行 Hermes Agent

> 📋 **要直接上手？看 [SERV00-DEPLOY.md](SERV00-DEPLOY.md) —— 从注册到 Telegram 对话的逐步操作手册。**

本指南介绍如何将 Hermes Agent 安装到 [serv00.net](https://serv00.com) 的免费 FreeBSD 主机上，并以 Telegram 网关模式长期运行。

> serv00 提供：FreeBSD 13、512MB 内存、3GB 磁盘、最多 20 个进程、无 root 权限。
> 移植版使用纯 Python 依赖策略，**不需要 Rust 工具链**，也不需要 root。

## 为什么需要移植

Hermes Agent 的标准安装器在 FreeBSD 上会遇到三个问题：

| 问题 | 原因 | 移植方案 |
|---|---|---|
| 安装器依赖 `uv` | uv 不发布 FreeBSD 二进制 | `scripts/install-serv00.sh` 直接用 stdlib venv + pip |
| `pydantic 2.x` / `cryptography` / `jiter` 是 Rust 扩展 | PyPI 无 FreeBSD wheel，serv00 无 cargo | pydantic 降级到纯 Python 的 1.10.x；`jiter` 用纯 Python 垫片（`packaging/freebsd/jiter_shim`） |
| `hermes gateway install` 只支持 systemd/launchd | FreeBSD 无 systemd | 新增 FreeBSD 分支：nohup 后台启动 + cron 每 5 分钟保活 |

## 准备工作

1. **注册 serv00 账号**（[serv00.com](https://serv00.com)，需每 90 天至少登录一次保活）。
2. 登录 DevilWEB 面板（`https://panelX.serv00.com`），在 **Additional services → Run your own applications** 点击 **Enable**；或者在 SSH 里执行：
   ```sh
   devil binexec on
   ```
   然后重新登录 SSH 使其生效。
3. SSH 登录服务器：`ssh 用户名@sX.serv00.com`。

## 安装

一条命令完成（约 3–10 分钟）：

```sh
git clone https://github.com/gaolaoT/hermes-agent-freebsd.git ~/hermes-agent
bash ~/hermes-agent/scripts/install-serv00.sh
```

脚本会：
- 用系统 `python3.11` 创建 venv（不用 uv）
- 安装纯 Python 的 `jiter` 垫片（`packaging/freebsd/jiter_shim`）
- 以 `--no-deps` 方式安装 `openai` / `anthropic` SDK，再显式安装它们的纯 Python 依赖（pydantic 1.10.x 替代 2.x）
- 安装 hermes-agent 本体与 cron / cli / pty extras
- 链接 `hermes` 到 `~/.local/bin`

如果 GitHub 访问慢，可以先设置镜像：

```sh
export HERMES_REPO_URL=https://gh-proxy.com/https://github.com/gaolaoT/hermes-agent-freebsd.git
```

安装完成后重新登录 SSH（或 `source ~/.bashrc`），即可使用 `hermes` 命令。

## 配置

```sh
hermes setup        # 交互式向导：选模型、填 API key
# 或者直接编辑 ~/.hermes/.env
```

serv00 上推荐使用 OpenRouter / z.ai / Kimi 等提供 OpenAI 兼容端点的服务商。

## 运行 Telegram 网关（推荐用法）

serv00 没有 systemd，移植版提供了替代方案——**nohup 后台进程 + cron 保活**：

```sh
hermes gateway setup     # 配置 Telegram Bot Token 等
hermes gateway install   # 后台启动 + 安装 cron 保活（每 5 分钟检查）
hermes gateway status    # 查看运行状态
hermes gateway stop      # 停止
```

`hermes gateway install` 做了什么：
1. 用 `nohup` 在后台启动 `hermes gateway run --replace`，日志写入 `~/.hermes/logs/gateway.log`
2. 向 crontab 添加一行：`*/5 * * * * .../hermes gateway ensure-running`
3. serv00 周期性清理长驻进程时，cron 会在 5 分钟内把网关拉起来

> **进程数限制**：serv00 免费版最多 20 个进程。Hermes 网关 + Python 本身大约占 3–5 个，注意不要同时开太多别的服务。

## 已知限制（FreeBSD/serv00）

| 功能 | 状态 | 说明 |
|---|---|---|
| CLI 对话（`hermes`） | ✅ 可用 | |
| Telegram 网关 | ✅ 可用 | 推荐的远程使用方式 |
| 本地语音转写（voice extra） | ❌ 不可用 | ctranslate2/onnxruntime 无 FreeBSD wheel；可用云端转写（groq/openai）替代 |
| Web UI（`hermes web`） | ❌ 默认不装 | fastapi/uvicorn[standard] 里的 uvloop/watchfiles 无 wheel |
| WhatsApp 桥 | ❌ 默认不装 | 依赖 Node 常驻进程，且需要扫码配对，不适合 serv00 |
| 浏览器工具（Playwright） | ❌ 不可用 | 无 Chromium for FreeBSD |
| `hermes update` | ⚠️ 部分可用 | 会尝试装 `.[all]`；FreeBSD 上建议手动 `git pull` 后重跑安装脚本 |
| pydantic | ⚠️ 1.x | 部分 skill 若依赖 pydantic 2 API 会失败 |
| MCP / honcho | ❌ 默认不装 | mcp、honcho-ai 硬依赖 pydantic>=2；代码有 ImportError 保护，可安全跳过 |

### FTS5 说明

Hermes 的会话搜索依赖 SQLite FTS5。FreeBSD 系统自带的 Python 3.11 通常链接的是启用 FTS5 的 SQLite；如果 `hermes` 报 `no such module: fts5`，说明系统 SQLite 编译时未带 FTS5，此功能不可用（其余功能不受影响）。

## 卸载

```sh
crontab -l | grep -v 'gateway ensure-running' | crontab -   # 移除保活
~/hermes-agent/venv/bin/hermes gateway stop                 # 停止网关
rm -rf ~/hermes-agent ~/.hermes ~/.local/bin/hermes         # 删除文件
```

## 故障排查

- **`python3.11: command not found`** → 未开启 "Run your own applications"，见准备工作第 2 步。
- **网关反复被杀** → 确认 cron 保活已安装：`crontab -l | grep hermes`；没有的话重跑 `hermes gateway install`。
- **pip 安装某包卡在 "Building wheel for ..."** → 说明该包是 C 扩展且无纯 wheel。核心安装路径不应出现此情况；如出现请检查是否误装了 `[all]`。
- **内存不足（512MB）** → 避免 `hermes web`；单一网关进程通常占用 150–250MB。
- **90 天账号回收** → 用 cron-job.org / UptimeRobot 之类服务定期访问，或在别的机器上定期 SSH 登录。

## 移植补丁清单（相对上游）

给上游提 PR 时，改动集中在这几个文件：

| 文件 | 改动 |
|---|---|
| `hermes_constants.py` | 新增 `is_freebsd()` |
| `gateway/status.py` | `/proc` 不可用时回退 `ps`（lstart/cmdline/state） |
| `hermes_cli/gateway.py` | FreeBSD 的 install/start/uninstall/status（nohup + cron）；`ps eww` 平台适配；新增 `ensure-running` 子命令 |
| `hermes_cli/main.py` | 注册 `gateway ensure-running` 子命令 |
| `tools/mcp_tool.py` | 子进程快照回退 FreeBSD `sysctl` |
| `gateway/platforms/whatsapp.py` | `fuser` 回退 `sockstat` |
| `hermes_cli/memory_setup.py` | 无 uv 时回退 pip |
| `tools/web_tools.py` | `firecrawl` 可选导入 |
| `scripts/install.sh` | `detect_os` 识别 FreeBSD；uv 空缺时走 pip 路径 |
| `scripts/install-serv00.sh` | 新增：serv00 专用安装器 |
| `pyproject.toml` | 新增 `freebsd` extra |
| `constraints-freebsd.txt` | 新增：FreeBSD 依赖约束 |
| `packaging/freebsd/jiter_shim/` | 新增：纯 Python jiter 替代 |
