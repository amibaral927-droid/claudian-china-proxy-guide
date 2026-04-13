# Claudian (及其他 Claude Code GUI 集成) 在国内代理环境下的 403 修复

> **English TL;DR** — On macOS, GUI tools that embed the Claude Code CLI
> (Obsidian/Claudian, VS Code extensions, Cursor, etc.) often fail with
> `Error: authentication_failed ... 403 "Request not allowed"` when the user
> is behind a local proxy (typical setup in mainland China). Root cause is
> **not** OAuth or subscription — it's that macOS GUI apps don't inherit
> `HTTPS_PROXY` from `~/.zshrc`, and Node.js ignores the macOS system proxy
> setting. This repo ships a tiny wrapper script that injects the proxy env
> and hands off to the real `claude` binary. Point your GUI tool's "Claude
> CLI path" at the script and you're done.

---

## 这个仓库解决什么问题

你装好了 [Claudian](https://github.com/YishenTu/claudian)（或任何其他把 Claude Code CLI 嵌进 GUI 的工具），在终端里 `claude` 用得好好的，一到插件侧边栏发消息就报：

```
Error: authentication_failed
Failed to authenticate. API Error: 403
{"error":{"type":"forbidden","message":"Request not allowed"}}
```

重新 `/login`、卸载重装、换账号都没用。

## 为什么会这样

这个 403 **不是**账号问题，也**不是** OAuth token 过期。真正的原因藏在 macOS + Node.js + 本地代理三者的交互里：

1. **macOS GUI 应用不 source `~/.zshrc`**
   你在 `.zshrc` 里写的 `export HTTPS_PROXY="http://127.0.0.1:xxxx"` 只在交互式终端生效。Obsidian / Cursor / VS Code 这些从 Dock 或 Launchpad 启动的应用走 launchd，env 里根本没有 `HTTPS_PROXY`。

2. **Node.js 不读 macOS 系统代理**
   你在 "系统设置 → 网络 → 代理" 里配的 `127.0.0.1:xxxx`——`curl`、Safari、Chrome 都会自动走，但 **Node.js 只认 `HTTP_PROXY` / `HTTPS_PROXY` 环境变量**。Claude Code CLI 是 Node 写的。

3. **于是** GUI 调起 `claude` → Node 没有代理 env → 裸连 `api.anthropic.com` → 国内直连被 Cloudflare / Anthropic 边缘策略拒绝 → 403 Request not allowed。

4. **附带坑**：如果你 `.zshrc` 里还残留了一个无效的 `ANTHROPIC_API_KEY`（常见于早期配过中转服务但忘了清理），它会覆盖 OAuth 账号登录，导致即使代理走通了也会失败。

终端里 `claude` 能工作，纯粹是因为 `.zshrc` 同时把代理 env 和 key 都导进了你的交互 shell，假象而已。

## 解决方案

用一个 shell wrapper 脚本，在真正启动 `claude` 之前：

1. `unset` 所有 `ANTHROPIC_*` env，让 CLI 回退到 OAuth 账号模式
2. 主动 `export HTTPS_PROXY` 指向你的本地代理
3. 补齐 `PATH`，确保 GUI 子进程能找到 `node` 和 `claude`
4. `exec` 真正的 `claude` 二进制，把所有参数透传过去

然后把 GUI 工具里的 "Claude CLI path" 设置成这个 wrapper 脚本的路径。就这么简单。

## 安装

### 前置条件

- macOS（脚本默认路径按 Apple Silicon Homebrew 写）
- 已安装 Claude Code CLI 并完成 `claude /login`（账号或 API 均可）
- 本地有一个能访问 Anthropic 的代理（Clash / Surge / Mihomo / V2RayX…）
- 用 Obsidian Claudian / Cursor / VS Code 等 GUI 工具集成 Claude Code 时出现 403

### 步骤

```bash
# 1. 把脚本放到 ~/.claude/bin/
mkdir -p ~/.claude/bin
curl -fsSL https://raw.githubusercontent.com/<YOUR_GITHUB_USERNAME>/claudian-china-proxy-guide/main/claude-launcher.sh \
  -o ~/.claude/bin/claude-launcher.sh

# 2. 编辑脚本顶部的 PROXY_URL，改成你自己的代理地址
#    常见默认:
#      Clash / Mihomo:     http://127.0.0.1:7890
#      ShadowsocksX-NG:    http://127.0.0.1:1087
#      Surge / V2RayX:     http://127.0.0.1:6152
open -e ~/.claude/bin/claude-launcher.sh

# 3. 加执行权限
chmod +x ~/.claude/bin/claude-launcher.sh

# 4. 终端里先测一遍（应该正常返回对话）
~/.claude/bin/claude-launcher.sh -p "说一句话验证我能跑"
```

### 在 Claudian 里启用

1. Obsidian → Settings → Community plugins → Claudian → Settings
2. 找到 **Advanced** → **Claude CLI path**
3. 填入完整路径：`/Users/你的用户名/.claude/bin/claude-launcher.sh`
4. 关掉设置页，**重启 Claudian 侧边栏**（或 `Cmd+R` reload vault）
5. 发一条消息测试

### 在其他 GUI 工具里启用

原理相同——任何支持 "Claude CLI path" / "Claude binary path" / "Command to run claude" 类设置的工具都适用。把路径指向 wrapper 即可。已知适用：

- [Claudian](https://github.com/YishenTu/claudian)（Obsidian 插件）
- Cursor 的 Claude Code 集成
- VS Code 的 Claude Code 相关扩展
- 任何 Electron/Node-based GUI 调用 `claude` 子进程的场景

## 验证脚本工作正常

```bash
# 模拟 GUI 应用的最小环境（什么 env 都没有）
env -i HOME="$HOME" ~/.claude/bin/claude-launcher.sh -p "reply with one word: ALIVE" --model haiku
```

预期输出类似 `ALIVE` 或一句话回复。如果仍然 403，查看 `~/.claude/claude-launcher.log` 看看实际被调用时的参数，然后：

1. **检查代理真的在跑**
   ```bash
   curl -x http://127.0.0.1:7890 -s https://api.anthropic.com/v1/messages \
     -o /dev/null -w "%{http_code}\n"
   ```
   预期 `401`（代理通了，只是没 key）。如果是 `000` 或超时说明代理地址错了。

2. **检查 `claude` 二进制路径**
   ```bash
   which claude
   ```
   结果粘贴到脚本里 `CLAUDE_BIN=` 那一行。

3. **检查 OAuth 是否有效**
   ```bash
   claude -p "hi" --model haiku
   ```
   终端里能用就说明 OAuth 没问题。终端里都不行，先 `claude /logout` 然后 `claude /login`。

4. **检查 node 可达**
   ```bash
   env -i PATH=/opt/homebrew/bin:/usr/bin:/bin which node
   ```
   找不到的话在脚本里把 node 所在目录补进 `EXTRA_PATH`。

## 为什么不直接在 `.zshrc` 之外的地方设代理 env

macOS 上给 launchd 设全局 env 的唯一官方方式是 `launchctl setenv HTTPS_PROXY http://...`，但这个设置**重启就丢**，而且会影响所有 GUI 应用（包括你可能不想走代理的那些）。写成 `LaunchAgents` plist 又麻烦、不透明。

wrapper 脚本的好处：

- 只影响被这个脚本启动的 `claude` 子进程，其他 GUI 应用毫无感知
- 路径明确、可读、可版本化
- 出问题时能看日志，能改配置，能临时禁用
- 跨工具可复用——今天修 Claudian，明天修 Cursor，同一个脚本

## License

MIT — 随便用，改完不用反馈给我。

## 致谢

这个问题是在给 Obsidian + Claudian 配置时一步步排障定位出来的。希望能帮到同样卡在 403 的你。

如果对你有用，给个 ⭐ 让更多人能搜到；遇到新的 GUI 工具适配问题也欢迎开 issue。
