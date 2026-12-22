# wechatwangye

`weixin-runtime`（[ninehills/weixin-runtime](https://github.com/ninehills/weixin-runtime)）的一键部署脚本：把「Linux 微信 Web 桌面（Selkies + Pelorus）+ 本地聊天记录 CLI / MCP（wx-cli）」自动装到一台 Linux 服务器上，并打印可直接访问的地址和自动生成的强密码。

**在满足配置的服务器上，脚本要求服务器至少有 1800 MiB 内存、5120 MiB 可用磁盘，推荐 2 核 / 4 GB 内存 / 20 GB 磁盘。**

## 一键运行

在目标服务器上以 `root` 执行（普通用户需具备 `sudo`）：

```bash
curl -fsSL https://github.com/imthnio/wechatwangye/raw/refs/heads/main/install.sh | sh
```

或者先下载再运行：

```bash
curl -fsSL https://github.com/imthnio/wechatwangye/raw/refs/heads/main/install.sh -o install.sh
sh install.sh
```

脚本会自动完成以下步骤，无需手工编辑 `.env`、`docker-compose.yml` 或 `TOKEN`：

1. **自动识别环境**：操作系统、CPU 架构（`amd64` / `arm64`）、包管理器（apt / dnf / yum / apk / pacman / zypper）、init 系统（systemd / OpenRC / sysv）、是否运行在 LXC/Docker 等容器内。
2. **资源预检**：检测内存与可用磁盘，不满足最低要求时明确报告缺少多少资源并停止，不修改系统。
3. **自动安装 Docker**：未安装时按发行版自动安装（Debian/Ubuntu/Fedora/RHEL 系优先官方脚本并带发行版包回退，Alpine 使用 `apk`，Arch 使用 `pacman`，openSUSE 使用 `zypper`）；已安装则直接复用。
4. **自动启动 Docker 服务**：依次尝试 `systemctl`、`rc-service`、`service`，容器内无服务管理器时回退为直接启动 `dockerd`。
5. **自动选择端口**：默认 `3000`（HTTP）与 `3001`（HTTPS）；被占用时自动顺延到下一个空闲端口，并打印实际使用的端口。
6. **拉取并启动容器**：使用上游多架构镜像 `ghcr.io/ninehills/weixin-runtime:latest`，配置 `--restart unless-stopped`、`--shm-size`、持久化数据目录，默认开启 `AUTO_START_WECHAT=true` 与 `ENABLE_WECHAT_AUTO_LOGIN=true`（首次扫码登录后，后续重启可自动进入微信）。
7. **等待健康检查**：轮询 `GET /skill`，确认返回 200；再确认 `/mcp` 未带 Token 时返回 401。失败时自动打印容器最近日志。
8. **打印访问信息**：公网 IP、桌面 HTTPS/HTTP 地址、MCP 地址、Skill 地址、自动生成的访问密码与常用命令。

脚本幂等：重复运行不会重复创建容器，也不会覆盖已有微信数据。

## 服务器要求

| 项目 | 最低要求 | 推荐 |
| --- | --- | --- |
| 系统 | Linux，`amd64` 或 `arm64` | Ubuntu 22.04+ / Debian 12+ |
| CPU | 1 核 | 2 核及以上 |
| 内存 | 1800 MiB | 4 GB 及以上 |
| 可用磁盘 | 5120 MiB | 20 GB 及以上（镜像压缩层约 1 GB，解压后占用更大） |
| 权限 | root 或 sudo | root |
| 网络 | 可访问 GitHub 与 `ghcr.io` | 同上 |
| 端口 | 可绑定 `3000`、`3001`（或自动顺延后的端口） | 安全组/防火墙放行对应 TCP 端口 |

> 不支持在内存/磁盘明显不足的小型容器里运行完整微信桌面；脚本会在安装前检测并给出明确提示。

## 部署完成后怎么用

脚本结尾会输出类似信息：

```text
桌面 HTTPS : https://<服务器IP>:3001/   （自签证书，浏览器首次需点“继续访问”）
桌面 HTTP  : http://<服务器IP>:3000/    （远程浏览器请用 HTTPS；本机/反代/Agent 可用 HTTP）
MCP 接口   : http://<服务器IP>:3000/mcp  （Header: Authorization: Bearer <TOKEN>）
Skill 文档 : http://<服务器IP>:3000/skill （无需鉴权）
访问密码   : <43 位随机 TOKEN>
```

1. 浏览器打开 `https://<服务器IP>:3001/`，证书提示选择「继续访问」（自签证书正常现象）。
2. 登录框用户名任意填写（可留空），密码填脚本输出的访问密码（也可在服务器上执行 `cat ~/.config/weixin-runtime/token` 查看）。
3. 进入 Web 桌面后打开微信，扫码登录。数据保存在 `~/.config/weixin-runtime`，重启/更新容器不会丢失。
4. 若需接入 AI Agent，在 MCP 客户端配置：

```json
{
  "mcpServers": {
    "weixin": {
      "url": "http://<服务器IP>:3000/mcp",
      "headers": {
        "Authorization": "Bearer <TOKEN>"
      }
    }
  }
}
```

5. 获取无需鉴权的 Skill 文档：

```bash
curl -fsS http://127.0.0.1:3000/skill | head
```

6. 容器内直接使用 `wx` CLI：

```bash
docker exec -it weixin-runtime wx init
docker exec -it weixin-runtime wx doctor
docker exec -it weixin-runtime wx sessions
docker exec -it weixin-runtime wx history "文件传输助手" -n 20
```

## 常用命令

```bash
sh install.sh --check       # 只检测环境并判断是否满足要求，不修改系统
sh install.sh --dry-run     # 打印将执行的 Docker 命令，不实际安装
sh install.sh               # 一键安装并启动（可重复执行）
sh install.sh --status      # 查看容器状态、端口、访问密码
sh install.sh --logs        # 跟踪容器日志
sh install.sh --update      # 拉取最新镜像并重建容器，保留数据
sh install.sh --uninstall   # 删除容器，保留数据目录
sh install.sh --uninstall --purge   # 删除容器并删除数据目录
```

## 可配置环境变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `HTTP_PORT` | `3000` | 对外 HTTP 端口（未显式指定且被占用时自动顺延） |
| `HTTPS_PORT` | `3001` | 对外 HTTPS 端口（未显式指定且被占用时自动顺延） |
| `WEIXIN_RUNTIME_DIR` | `$HOME/.config/weixin-runtime` | 宿主机数据目录，挂载到容器 `/config` |
| `WEIXIN_IMAGE` | `ghcr.io/ninehills/weixin-runtime:latest` | 上游镜像地址 |
| `CONTAINER_NAME` | `weixin-runtime` | Docker 容器名 |
| `PUID` / `PGID` | root 运行时为 `1000` / `1000` | 容器内运行用户 UID/GID |
| `SHM_SIZE` | `1g` | 容器共享内存大小 |
| `TZ` | `Asia/Shanghai` | 时区 |
| `AUTO_START_WECHAT` | `true` | 容器启动后自动拉起微信 |
| `ENABLE_WECHAT_AUTO_LOGIN` | `true` | 首次扫码登录后启用自动登录 |
| `AUTO_LOGIN_DELAY` | `3` | 自动登录延迟秒数 |
| `WAIT_SECONDS` | `240` | 等待 `/skill` 就绪的最长秒数 |
| `PUBLIC_IP` | 自动探测 | 覆盖打印的公网 IP |
| `MIN_RAM_MB` / `MIN_DISK_MB` | `1800` / `5120` | 资源预检阈值（MiB） |
| `FORCE` | `0` | 设为 `1` 等价于 `--force`，忽略资源预检继续安装 |
| `NO_COLOR` | 空 | 设为任意非空值关闭彩色输出 |

示例：自定义端口与数据目录

```bash
HTTP_PORT=13000 HTTPS_PORT=13001 WEIXIN_RUNTIME_DIR=/opt/weixin-data sh install.sh
```

## 数据与安全

- 数据目录默认 `~/.config/weixin-runtime`，包含微信数据、`wx-cli` 密钥缓存、自动生成的 `token`（权限 `0600`）以及互传文件目录 `files/`。
- 不要提交 `token`、`files/` 或微信数据库到任何仓库；`.gitignore` 已排除常见本地数据目录。
- 远程浏览器访问请使用 `https://<IP>:3001/`（WebCodecs/剪贴板需要安全上下文，且避免明文传输密码）；HTTP `3000` 适合本机、反向代理后或 MCP 客户端。
- 上游 `/mcp` 仅接受 `Authorization: Bearer <TOKEN>`；桌面页面使用 HTTP Basic（用户名任意，密码为 `TOKEN`）。

## 测试记录

测试时间：2026-12-23。测试机：Alpine Linux 3.20.8（LXC 容器，x86_64，1 vCPU，488 MiB 内存，896 MiB 可用磁盘）。

- `--check`：正确识别 Alpine 3.20.8 / x86_64 / LXC / OpenRC / apk，报告内存 488 MiB、可用磁盘 896 MiB 低于最低要求，退出码 `2`，未修改系统。
- 默认安装：同样在预检阶段停止（退出码 `2`），未安装任何软件。
- `--dry-run`（配 `FORCE=1`）：正确输出将执行的 Docker 安装、拉取、运行与健康检查命令，退出码 `0`。
- 强制安装链路测试（`FORCE=1 WEIXIN_IMAGE=hello-world:latest`）：脚本通过 `apk` 自动安装 Docker 26.1.5，通过 OpenRC 启动 Docker 服务，并成功拉取镜像；但该测试机是 1 GB 磁盘 / 512 MB 内存的 LXC 小容器，`docker run` 被 LXC 内核 keyring 配额拦截，且可用磁盘远小于上游镜像压缩层（约 995 MB）及解压后所需空间。测试后已卸载 Docker 并清理容器、镜像与数据目录，测试机恢复原状。
- 结论：环境识别、资源预检、Docker 自动安装、服务启动与镜像拉取均已在真实 Linux 环境验证；完整微信桌面容器的运行需要满足上表要求的服务器。

## 上游与许可

- 上游项目：[ninehills/weixin-runtime](https://github.com/ninehills/weixin-runtime)（MIT License）。
- 本仓库仅包含自动部署脚本与说明，不分发或修改上游镜像。
