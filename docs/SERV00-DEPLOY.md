# serv00.net 实际部署手册（step by step）

> 本文是可照抄的操作手册：从注册 serv00 到在 Telegram 上和你的 AI 对话。
> 全程约 30–40 分钟（其中安装约 5–10 分钟）。
> 前置知识：会用 SSH、会注册 Telegram Bot。

## 部署架构

```
你的手机 Telegram  ←→  Telegram 服务器  ←→  (长轮询, 出站 HTTPS)
                                            serv00 FreeBSD 主机
                                            └─ hermes gateway 进程
                                               ├─ nohup 后台运行
                                               └─ cron 每 5 分钟保活
```

serv00 无需开放任何端口 —— Telegram 适配器默认用**长轮询**（出站连接），只需主机能访问外网。

## 第 0 步：准备材料

| 材料 | 用途 | 获取方式 |
|---|---|---|
| serv00 账号 | 运行环境 | [serv00.com](https://serv00.com) 注册（邮件可能在垃圾箱；激活后记下 `用户名`、`密码`、`服务器编号`，如 s5） |
| LLM API Key | 大脑 | OpenRouter（推荐，聚合 200+ 模型）/ z.ai / Kimi 等任一 OpenAI 兼容服务商 |
| Telegram Bot Token | 网关 | Telegram 里找 @BotFather，发 `/newbot`，按提示创建，得到 `123456:ABC-xxx` 格式的 token |
| 你的 Telegram 用户 ID | 鉴权白名单 | Telegram 里找 @userinfobot，发任意消息，它会回复你的数字 ID |

## 第 1 步：开通"运行自己的程序"权限

SSH 登录（Windows 用系统自带 ssh 即可）：

```
ssh 你的用户名@s5.serv00.com
```

（s5 换成你邮件里的服务器编号；密码输入时屏幕不显示，正常。）

登录后执行：

```sh
devil binexec on
```

看到成功提示后**退出 SSH 并重新登录**（权限刷新后才生效）：

```sh
exit
ssh 你的用户名@s5.serv00.com
```

验证：

```sh
python3.11 --version && git --version
```

两个都有版本号输出即 OK。若 `python3.11: command not found`，说明 binexec 没生效或没重登。

> 也可以在面板开通：`https://panelX.serv00.com` → Additional services → Run your own applications → Enable。效果等同。

## 第 2 步：克隆仓库并运行安装脚本

```sh
git clone https://github.com/gaolaoT/hermes-agent-freebsd.git ~/hermes-agent
bash ~/hermes-agent/scripts/install-serv00.sh
```

脚本自动完成：创建 venv → 安装 jiter 垫片和纯 Python 依赖 → 安装 hermes-agent → 写好 `~/.hermes/` 配置目录 → 链接 `hermes` 命令。

**如果 GitHub 克隆很慢或失败**，先设镜像再重试：

```sh
rm -rf ~/hermes-agent
export HERMES_REPO_URL=https://gh-proxy.com/https://github.com/gaolaoT/hermes-agent-freebsd.git
git clone "$HERMES_REPO_URL" ~/hermes-agent
bash ~/hermes-agent/scripts/install-serv00.sh
```

看到 `✓ Installation Complete!` 即成功。末尾的 smoke test 若显示警告不致命，继续往下走，后面有验证步骤。

## 第 3 步：写入 API Key（三种方式任选）

### 方式 A：直接编辑 .env（最直接）

```sh
vi ~/.hermes/.env
```

找到对应行，去掉 `#` 注释并填入（这里以 OpenRouter 为例）：

```
OPENROUTER_API_KEY=sk-or-v1-你的key
```

保存退出（vi 中 `:wq`）。

### 方式 B：用配置向导（交互式，会引导选模型）

```sh
~/hermes-agent/venv/bin/hermes setup
```

### 方式 C：不进 vi，直接追加一行

```sh
echo 'OPENROUTER_API_KEY=sk-or-v1-你的key' >> ~/.hermes/.env
```

**国内用户提示**：serv00 在欧盟，直连 API 无墙的问题；OpenRouter 也支持 Kimi/GLM 等国产模型。

## 第 4 步：配置 Telegram 网关

### 4a. 把 Bot Token 和白名单写进 .env

```sh
cat >> ~/.hermes/.env << 'EOF'
TELEGRAM_BOT_TOKEN=123456789:AAxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx
TELEGRAM_ALLOWED_USERS=你的数字ID
TELEGRAM_HOME_CHANNEL=你的数字ID
EOF
```

三行含义：Bot Token（@BotFather 给的）、允许哪些用户跟 bot 对话（防止陌生人消耗你的 API 额度）、cron 定时任务结果投递到哪个会话。

### 4b. 指定默认模型（编辑 config.yaml）

```sh
vi ~/.hermes/config.yaml
```

修改 `model:` 段（OpenRouter 示例）：

```yaml
model:
  default: "anthropic/claude-sonnet-4.6"   # 或任何 openrouter.ai/models 上的模型
  provider: "openrouter"
```

其它服务商对应关系：

| 服务商 | .env 里的 Key | config.yaml 里 |
|---|---|---|
| OpenRouter | `OPENROUTER_API_KEY` | `provider: "openrouter"`，model 填 `厂商/模型名` |
| z.ai / 智谱 | `GLM_API_KEY` | `provider: "zai"` |
| Kimi | `KIMI_API_KEY` | `provider: "kimi-coding"` |
| Anthropic 直连 | `ANTHROPIC_API_KEY` | `provider: "anthropic"` |

### 4c. 首次前台试运行（验证配置，看得到日志）

```sh
~/hermes-agent/venv/bin/hermes gateway run
```

正常输出应显示 Telegram adapter 连接成功。**保持它运行，打开 Telegram 给你的 bot 发一条消息**。它能回复，说明整条链路通了。

按 `Ctrl+C` 停止，进入下一步部署成后台常驻。

> 若报错：`Invalid token` → token 抄错；`Conflict: terminated by other getUpdates` → 别处（如另一台机器）也跑着同一个 bot，先关掉。

## 第 5 步：部署成常驻服务（nohup + cron 保活）

```sh
~/hermes-agent/venv/bin/hermes gateway install
```

输出：

```
✓ Gateway started in background (PID xxxxx)
  Logs: ~/.hermes/logs/gateway.log
✓ Cron keepalive installed (checks every 5 minutes)
```

这一条命令做了两件事：
1. `nohup` 后台启动网关，日志写入 `~/.hermes/logs/gateway.log`
2. 向系统 crontab 注册每 5 分钟一次的检查——serv00 会不定期清理长驻进程，被杀后 5 分钟内自动拉起

验证：

```sh
~/hermes-agent/venv/bin/hermes gateway status     # 应显示 ✓ Gateway is running
crontab -l | grep hermes                          # 应看到 ensure-running 那一行
tail -f ~/.hermes/logs/gateway.log                # 实时日志，Ctrl+C 退出
```

再用 Telegram 发条消息，确认后台实例也正常回复。

## 第 6 步：收尾验证清单

逐项执行：

```sh
~/hermes-agent/venv/bin/hermes --version          # 1. 版本正常输出
~/hermes-agent/venv/bin/hermes gateway status     # 2. 网关运行中
crontab -l                                        # 3. 保活任务存在
~/hermes-agent/venv/bin/hermes doctor             # 4. 诊断全绿
```

第 4 项 `doctor` 的输出中，uv / ripgrep 相关的警告在 FreeBSD 上可忽略（此移植不需要它们）。

## 日常运维命令速查

| 操作 | 命令 |
|---|---|
| 查看状态 | `~/hermes-agent/venv/bin/hermes gateway status` |
| 看实时日志 | `tail -f ~/.hermes/logs/gateway.log` |
| 重启网关 | `~/hermes-agent/venv/bin/hermes gateway stop && ~/hermes-agent/venv/bin/hermes gateway start` |
| 完全卸载 | `hermes gateway uninstall`（停进程+删保活），再 `rm -rf ~/hermes-agent ~/.hermes` |
| 升级版本 | `cd ~/hermes-agent && git pull && bash scripts/install-serv00.sh`（重跑安装脚本是幂等的，会复用 venv） |
| 添加定时任务 | 直接在 Telegram 对话里说"每天早上 8 点给我发一条新闻摘要"——内置 cron 调度器会自动创建；或用 `hermes cron create` |

## 长期保活（90 天账号回收规则）

serv00 规定：**90 天内至少登录一次**（SSH 或面板），否则账号和数据被回收。两种方案：

1. **日历提醒**：手机上设一个每月 1 号的提醒，SSH 登录一下就下线
2. **外部监控**（推荐，顺便监控网关存活）：注册 [UptimeRobot](https://uptimerobot.com)（免费），但注意 serv00 没开放入站 HTTP 的话无法探活网关——网关用的是出站长轮询。所以 UptimeRobot 不可用时，改用 [cron-job.org](https://cron-job.org) 定时触发一个"SSH 登录"动作不可行（它只能 HTTP）。
   **最简可靠方案还是方案 1**：每月手动 SSH 登一次。你在 Telegram 上和 bot 的日常对话不会维持账号活跃——这是 serv00 面板侧的账号级检查。

## 故障排查速查表

| 症状 | 原因与解法 |
|---|---|
| `python3.11: command not found` | binexec 未开启或没重新登录 → 重做第 1 步 |
| 安装脚本中途卡在 `Building wheel for xxx` | 不应发生；若出现，`Ctrl+C` 后 `export HERMES_RECREATE_VENV=1` 重跑脚本 |
| 网关没起来 | `tail -50 ~/.hermes/logs/gateway.log` 看最后报错；常见是 .env 里 key 格式错（多了引号/空格/换行） |
| Telegram 不回复 | ① `gateway status` 是否 running；② 日志里搜 `Conflict`（同一 token 被别处占用）；③ `TELEGRAM_ALLOWED_USERS` 填错 ID 会静默丢弃消息 |
| 5 分钟后进程消失又自动出现 | 正常现象——这就是 cron 保活在补被 serv00 杀掉的进程 |
| 内存不足（512MB 上限） | 不要再跑 `hermes web`；只跑网关通常 150–250MB。`sockstat -4 | grep python` 查进程 |
| FTS5 报错 `no such module` | serv00 系统 SQLite 若未编译 FTS5，会话搜索不可用，不影响其它功能 |
| 想换模型 | Telegram 里直接发 `/model openrouter/google/gemini-2.5-pro` 之类的斜杠命令即可 |

## 升级上游

本仓库是 `gaolaoT/hermes-agent-freebsd`。想同步上游 NousResearch 的最新代码：

```sh
cd ~/hermes-agent
git remote add upstream https://gh-proxy.com/https://github.com/NousResearch/hermes-agent.git 2>/dev/null
git fetch upstream main
git merge upstream/main   # FreeBSD 补丁集中，冲突概率低；有冲突时优先保留双方
bash scripts/install-serv00.sh   # 重装依赖（幂等）
```
