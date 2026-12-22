#!/bin/sh
# wechatwangye — one-click installer for ninehills/weixin-runtime
# Repository: https://github.com/imthnio/wechatwangye
# Usage:
#   curl -fsSL https://github.com/imthnio/wechatwangye/raw/refs/heads/main/install.sh | sh
#   sh install.sh [--check|--dry-run|--update|--status|--logs|--uninstall|--purge|--force|--help]

set -eu

REPO_URL="https://github.com/imthnio/wechatwangye"
UPSTREAM_REPO="ninehills/weixin-runtime"
IMAGE="${WEIXIN_IMAGE:-ghcr.io/ninehills/weixin-runtime:latest}"
CONTAINER_NAME="${CONTAINER_NAME:-weixin-runtime}"
DATA_DIR="${WEIXIN_RUNTIME_DIR:-${HOME:-/root}/.config/weixin-runtime}"
TITLE="${TITLE:-WeChat-Runtime}"
TZ="${TZ:-Asia/Shanghai}"
SHM_SIZE="${SHM_SIZE:-1g}"
AUTO_START_WECHAT="${AUTO_START_WECHAT:-true}"
ENABLE_WECHAT_AUTO_LOGIN="${ENABLE_WECHAT_AUTO_LOGIN:-true}"
AUTO_LOGIN_DELAY="${AUTO_LOGIN_DELAY:-3}"
ENABLE_WECHAT_NIGHTLY_RESTART="${ENABLE_WECHAT_NIGHTLY_RESTART:-false}"
ENABLE_GPU="${ENABLE_GPU:-0}"
MIN_RAM_MB="${MIN_RAM_MB:-1800}"
MIN_DISK_MB="${MIN_DISK_MB:-5120}"
WAIT_SECONDS="${WAIT_SECONDS:-240}"
PUBLIC_IP="${PUBLIC_IP:-}"
FORCE="${FORCE:-0}"
NO_COLOR="${NO_COLOR:-}"

ENV_HTTP_PORT="${HTTP_PORT:-}"
ENV_HTTPS_PORT="${HTTPS_PORT:-}"
HTTP_PORT="${HTTP_PORT:-3000}"
HTTPS_PORT="${HTTPS_PORT:-3001}"

MODE="install"
PURGE=0

if [ -t 1 ] && [ -z "$NO_COLOR" ] && [ "${TERM:-dumb}" != "dumb" ]; then
    C_RESET=$(printf '\033[0m')
    C_BOLD=$(printf '\033[1m')
    C_RED=$(printf '\033[31m')
    C_GREEN=$(printf '\033[32m')
    C_YELLOW=$(printf '\033[33m')
    C_CYAN=$(printf '\033[36m')
else
    C_RESET=""
    C_BOLD=""
    C_RED=""
    C_GREEN=""
    C_YELLOW=""
    C_CYAN=""
fi

info() { printf '%s[信息]%s %s\n' "$C_CYAN" "$C_RESET" "$*"; }
ok() { printf '%s[完成]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '%s[警告]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
die() { printf '%s[失败]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; exit 1; }
section() { printf '\n%s== %s ==%s\n' "$C_BOLD" "$*" "$C_RESET"; }

have() { command -v "$1" >/dev/null 2>&1; }

usage() {
    cat <<'EOF'
wechatwangye — weixin-runtime 一键部署脚本

用法:
  curl -fsSL https://github.com/imthnio/wechatwangye/raw/refs/heads/main/install.sh | sh
  sh install.sh [选项]

选项:
  --check        只检测环境并判断是否满足运行要求，不安装、不修改系统
  --dry-run      检测环境并打印将要执行的 Docker 命令，不实际安装
  --update       拉取最新镜像并重建容器（保留数据目录）
  --status       查看容器状态、端口和访问密码
  --logs         持续查看容器日志
  --uninstall    删除容器（默认保留数据目录）
  --purge        与 --uninstall 一起使用，同时删除数据目录
  --force        忽略内存/磁盘预检不满足的提示，继续安装（可能失败）
  -h, --help     显示本帮助

常用环境变量:
  HTTP_PORT=3000              对外 HTTP 端口（被占用时自动顺延）
  HTTPS_PORT=3001             对外 HTTPS 端口（被占用时自动顺延）
  WEIXIN_RUNTIME_DIR=...      数据目录，默认 $HOME/.config/weixin-runtime
  WEIXIN_IMAGE=...            镜像，默认 ghcr.io/ninehills/weixin-runtime:latest
  CONTAINER_NAME=...          容器名，默认 weixin-runtime
  PUID=1000 PGID=1000         容器内运行用户 UID/GID（root 执行时默认 1000）
  SHM_SIZE=1g                 共享内存大小
  ENABLE_WECHAT_AUTO_LOGIN=true  微信登录后下次自动登录
  AUTO_START_WECHAT=true      容器启动后自动拉起微信
  TZ=Asia/Shanghai            时区
  WAIT_SECONDS=240            等待服务就绪的秒数
  PUBLIC_IP=...               覆盖自动探测的公网 IP
  FORCE=1                     等价于 --force

最低要求:
  Linux amd64/arm64，至少 1 核 CPU、1800 MiB 内存、5120 MiB 可用磁盘；
  推荐 2 核 / 4 GB 内存 / 20 GB 磁盘。需要 root 或 sudo，能访问 GitHub/GHCR。
EOF
}

# ---------------------------------------------------------------------------
# Environment detection
# ---------------------------------------------------------------------------

detect_os() {
    OS_ID="unknown"
    OS_VERSION="unknown"
    OS_NAME="unknown"
    if [ -r /etc/os-release ]; then
        os_info=$(
            set +u
            # shellcheck disable=SC1091
            . /etc/os-release 2>/dev/null || true
            printf '%s\n%s\n%s\n' "${ID:-unknown}" "${VERSION_ID:-unknown}" "${PRETTY_NAME:-unknown}"
        )
        OS_ID=$(printf '%s\n' "$os_info" | sed -n '1p')
        OS_VERSION=$(printf '%s\n' "$os_info" | sed -n '2p')
        OS_NAME=$(printf '%s\n' "$os_info" | sed -n '3p')
    fi
    [ -n "$OS_ID" ] || OS_ID="unknown"
    [ -n "$OS_VERSION" ] || OS_VERSION="unknown"
    [ -n "$OS_NAME" ] || OS_NAME=$(uname -s 2>/dev/null || printf 'unknown')
}

detect_pkg_mgr() {
    if have apt-get; then
        PKG_MGR="apt"
    elif have dnf; then
        PKG_MGR="dnf"
    elif have yum; then
        PKG_MGR="yum"
    elif have apk; then
        PKG_MGR="apk"
    elif have pacman; then
        PKG_MGR="pacman"
    elif have zypper; then
        PKG_MGR="zypper"
    else
        PKG_MGR="none"
    fi
}

detect_init() {
    if have systemctl && [ -d /run/systemd/system ]; then
        INIT_SYSTEM="systemd"
    elif have rc-service; then
        INIT_SYSTEM="openrc"
    elif have service; then
        INIT_SYSTEM="sysv"
    else
        INIT_SYSTEM="direct"
    fi
}

detect_container() {
    IS_CONTAINER=0
    VIRT=""
    if have systemd-detect-virt; then
        v=$(systemd-detect-virt --container 2>/dev/null || true)
        case "$v" in
            ""|none) ;;
            *) IS_CONTAINER=1; VIRT="$v" ;;
        esac
    fi
    if [ "$IS_CONTAINER" -eq 0 ]; then
        if [ -f /.dockerenv ]; then
            IS_CONTAINER=1; VIRT="docker"
        elif [ -f /run/.containerenv ]; then
            IS_CONTAINER=1; VIRT="podman"
        elif [ -e /dev/lxd ]; then
            IS_CONTAINER=1; VIRT="lxc"
        elif [ -n "${container:-}" ]; then
            IS_CONTAINER=1; VIRT="$container"
        elif grep -qE '(docker|containerd|lxc|kubepods|podman)' /proc/1/cgroup 2>/dev/null; then
            IS_CONTAINER=1; VIRT="container"
        fi
    fi
}

detect_arch() {
    RAW_ARCH=$(uname -m 2>/dev/null || printf 'unknown')
    case "$RAW_ARCH" in
        x86_64|amd64) ARCH="amd64" ;;
        aarch64|arm64) ARCH="arm64" ;;
        *) ARCH="$RAW_ARCH" ;;
    esac
}

detect_cpu() {
    if have nproc; then
        CPU_CORES=$(nproc 2>/dev/null || printf '1')
    elif have getconf; then
        CPU_CORES=$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '1')
    else
        CPU_CORES=$(grep -c '^processor' /proc/cpuinfo 2>/dev/null || printf '1')
    fi
    case "$CPU_CORES" in
        ''|*[!0-9]*) CPU_CORES=1 ;;
    esac
}

detect_memory() {
    MEM_MB=0
    if [ -r /proc/meminfo ]; then
        MEM_MB=$(awk '/^MemTotal:/ {print int($2/1024); exit}' /proc/meminfo 2>/dev/null || printf '0')
    fi
    for f in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do
        [ -r "$f" ] || continue
        v=$(cat "$f" 2>/dev/null || true)
        case "$v" in
            ''|*[!0-9]*) continue ;;
        esac
        lim=$((v / 1048576))
        if [ "$lim" -gt 0 ]; then
            if [ "$MEM_MB" -eq 0 ] || [ "$lim" -lt "$MEM_MB" ]; then
                MEM_MB=$lim
            fi
        fi
    done
    case "$MEM_MB" in
        ''|*[!0-9]*) MEM_MB=0 ;;
    esac
}

probe_existing() {
    p=$1
    while [ ! -e "$p" ]; do
        np=$(dirname "$p" 2>/dev/null || printf '/')
        if [ "$np" = "$p" ]; then
            break
        fi
        p=$np
    done
    printf '%s' "$p"
}

disk_free_mb() {
    df -Pk "$1" 2>/dev/null | awk 'NR==2 {print int($4/1024)}' || printf '0'
}

detect_disk() {
    DISK_MB=0
    data_probe=$(probe_existing "$DATA_DIR")
    lib_probe=$(probe_existing /var/lib)
    for p in "$data_probe" "$lib_probe"; do
        d=$(disk_free_mb "$p")
        case "$d" in
            ''|*[!0-9]*) continue ;;
        esac
        if [ "$DISK_MB" -eq 0 ] || [ "$d" -lt "$DISK_MB" ]; then
            DISK_MB=$d
        fi
    done
}

detect_all() {
    detect_os
    detect_pkg_mgr
    detect_init
    detect_container
    detect_arch
    detect_cpu
    detect_memory
    detect_disk
    case "$MIN_RAM_MB" in ''|*[!0-9]*) MIN_RAM_MB=1800 ;; esac
    case "$MIN_DISK_MB" in ''|*[!0-9]*) MIN_DISK_MB=5120 ;; esac
    case "$WAIT_SECONDS" in ''|*[!0-9]*) WAIT_SECONDS=240 ;; esac
    if [ "$(id -u)" -eq 0 ]; then
        SUDO=""
    elif have sudo; then
        SUDO="sudo"
    else
        SUDO=""
    fi
}

print_report() {
    section "环境检测"
    printf '  操作系统 : %s (%s %s)\n' "$OS_NAME" "$OS_ID" "$OS_VERSION"
    printf '  CPU 架构 : %s (%s)  内核 %s\n' "$ARCH" "$RAW_ARCH" "$(uname -r 2>/dev/null || printf 'unknown')"
    printf '  CPU 核心 : %s\n' "$CPU_CORES"
    printf '  内存     : %s MiB（要求 >= %s MiB）\n' "$MEM_MB" "$MIN_RAM_MB"
    printf '  可用磁盘 : %s MiB（要求 >= %s MiB）\n' "$DISK_MB" "$MIN_DISK_MB"
    if [ "$IS_CONTAINER" -eq 1 ]; then
        printf '  运行环境 : 容器 (%s)\n' "${VIRT:-container}"
    else
        printf '  运行环境 : 物理机/虚拟机\n'
    fi
    printf '  初始化   : %s\n' "$INIT_SYSTEM"
    printf '  包管理器 : %s\n' "$PKG_MGR"
    if have docker; then
        dv=$(docker --version 2>/dev/null | head -n 1 || true)
        printf '  Docker   : %s\n' "${dv:-已安装}"
    else
        printf '  Docker   : 未安装（将自动安装）\n'
    fi
    printf '  数据目录 : %s\n' "$DATA_DIR"
}

preflight() {
    case "$ARCH" in
        amd64|arm64) ;;
        *)
            if [ "$MODE" = "check" ]; then
                warn "不支持的 CPU 架构: $RAW_ARCH（上游镜像仅提供 linux/amd64 与 linux/arm64）"
                exit 2
            fi
            die "不支持的 CPU 架构: $RAW_ARCH（上游镜像仅提供 linux/amd64 与 linux/arm64）"
            ;;
    esac

    PROBLEMS=""
    if [ "$MEM_MB" -lt "$MIN_RAM_MB" ]; then
        PROBLEMS="${PROBLEMS}内存 ${MEM_MB} MiB < ${MIN_RAM_MB} MiB；"
    fi
    if [ "$DISK_MB" -lt "$MIN_DISK_MB" ]; then
        PROBLEMS="${PROBLEMS}可用磁盘 ${DISK_MB} MiB < ${MIN_DISK_MB} MiB；"
    fi

    if [ -n "$PROBLEMS" ]; then
        warn "检测到资源不足：$PROBLEMS"
        if [ "$MODE" = "check" ]; then
            printf '  结论：不满足 weixin-runtime 运行要求。\n' >&2
            printf '  建议：升级到至少 2 核 / 4 GB 内存 / 20 GB 磁盘的服务器后重试。\n' >&2
            exit 2
        fi
        if [ "$FORCE" -eq 1 ]; then
            warn "已指定 --force，忽略资源预检继续执行（可能失败）。"
        else
            printf '  未对系统做任何修改。请升级服务器配置后重试，或使用 --force 跳过检查。\n' >&2
            printf '  推荐配置：2 核 CPU / 4 GB 内存 / 20 GB 可用磁盘。\n' >&2
            exit 2
        fi
    fi
}

# ---------------------------------------------------------------------------
# Docker helpers
# ---------------------------------------------------------------------------

docker_ok() {
    if have docker && $SUDO docker info >/dev/null 2>&1; then
        return 0
    fi
    return 1
}

ensure_privileges() {
    if [ "$(id -u)" -ne 0 ] && [ -z "$SUDO" ]; then
        die "需要 root 权限：请用 root 运行，或安装 sudo 后重试。"
    fi
}

ensure_downloader() {
    if have curl || have wget; then
        return 0
    fi
    case "$PKG_MGR" in
        apt)
            $SUDO apt-get update -y
            $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y ca-certificates curl
            ;;
        dnf|yum)
            $SUDO "$PKG_MGR" install -y curl ca-certificates
            ;;
        apk)
            $SUDO apk add --no-cache ca-certificates curl
            ;;
        pacman)
            $SUDO pacman -Sy --noconfirm --needed ca-certificates curl
            ;;
        zypper)
            $SUDO zypper --non-interactive install ca-certificates curl
            ;;
        *)
            return 1
            ;;
    esac
}

fetch_url() {
    url=$1
    out=$2
    if have curl; then
        curl -fsSL --connect-timeout 15 --max-time 180 -o "$out" "$url"
    elif have wget; then
        wget -q -T 30 -O "$out" "$url"
    else
        return 127
    fi
}

install_docker() {
    if have docker; then
        return 0
    fi
    info "未检测到 Docker，开始自动安装..."
    ensure_downloader || true
    case "$PKG_MGR" in
        apt)
            info "使用 apt 安装 Docker..."
            $SUDO apt-get update -y
            $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y ca-certificates curl gnupg
            gd=$(mktemp /tmp/get-docker.XXXXXX 2>/dev/null || printf '/tmp/get-docker.sh')
            if fetch_url https://get.docker.com "$gd"; then
                if ! $SUDO sh "$gd"; then
                    warn "官方安装脚本失败，尝试发行版 docker.io 包。"
                fi
                rm -f "$gd"
            fi
            if ! have docker; then
                $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io
            fi
            ;;
        dnf|yum)
            info "使用 $PKG_MGR 安装 Docker..."
            $SUDO "$PKG_MGR" install -y curl ca-certificates
            gd=$(mktemp /tmp/get-docker.XXXXXX 2>/dev/null || printf '/tmp/get-docker.sh')
            if fetch_url https://get.docker.com "$gd"; then
                if ! $SUDO sh "$gd"; then
                    warn "官方安装脚本失败，尝试发行版 docker 包。"
                fi
                rm -f "$gd"
            fi
            if ! have docker; then
                $SUDO "$PKG_MGR" install -y docker
            fi
            ;;
        apk)
            info "使用 apk 安装 Docker..."
            $SUDO apk add --no-cache ca-certificates curl docker docker-cli-buildx
            ;;
        pacman)
            info "使用 pacman 安装 Docker..."
            $SUDO pacman -Sy --noconfirm --needed docker
            ;;
        zypper)
            info "使用 zypper 安装 Docker..."
            $SUDO zypper --non-interactive install docker
            ;;
        *)
            die "未识别的包管理器，无法自动安装 Docker；请先手动安装 Docker 后重试。"
            ;;
    esac
    hash -r 2>/dev/null || true
    if ! have docker; then
        die "Docker 自动安装失败，请检查上方日志。"
    fi
    ok "Docker 安装完成：$(docker --version 2>/dev/null || true)"
}

start_docker() {
    if docker_ok; then
        return 0
    fi
    info "启动 Docker 服务..."
    case "$INIT_SYSTEM" in
        systemd)
            $SUDO systemctl enable docker >/dev/null 2>&1 || true
            $SUDO systemctl start docker >/dev/null 2>&1 || true
            ;;
        openrc)
            $SUDO rc-update add docker default >/dev/null 2>&1 || true
            $SUDO rc-service docker start >/dev/null 2>&1 || true
            ;;
        sysv)
            if have update-rc.d; then
                $SUDO update-rc.d docker defaults >/dev/null 2>&1 || true
            elif have chkconfig; then
                $SUDO chkconfig docker on >/dev/null 2>&1 || true
            fi
            $SUDO service docker start >/dev/null 2>&1 || true
            ;;
        *)
            ;;
    esac
    i=0
    while [ "$i" -lt 20 ]; do
        if docker_ok; then
            ok "Docker 服务已启动"
            return 0
        fi
        sleep 1
        i=$((i + 1))
    done

    if have dockerd; then
        warn "服务管理器未能启动 Docker，尝试直接启动 dockerd..."
        if [ "$(id -u)" -eq 0 ]; then
            nohup dockerd >/var/log/dockerd.log 2>&1 </dev/null &
        else
            $SUDO sh -c 'nohup dockerd >/var/log/dockerd.log 2>&1 </dev/null &'
        fi
        i=0
        while [ "$i" -lt 30 ]; do
            if docker_ok; then
                ok "Docker 守护进程已启动"
                return 0
            fi
            sleep 1
            i=$((i + 1))
        done
    fi

    warn "Docker 服务启动失败。"
    if [ -r /var/log/dockerd.log ]; then
        tail -n 25 /var/log/dockerd.log >&2 || true
    fi
    return 1
}

# ---------------------------------------------------------------------------
# Ports / container / image
# ---------------------------------------------------------------------------

validate_port() {
    case "$1" in
        ''|*[!0-9]*) return 1 ;;
    esac
    if [ "$1" -ge 1 ] && [ "$1" -le 65535 ]; then
        return 0
    fi
    return 1
}

port_in_use() {
    p=$1
    if have ss; then
        if ss -ltn 2>/dev/null | awk 'NR>1 {print $4}' | grep -Eq "[:.]${p}\$"; then
            return 0
        fi
    fi
    if have netstat; then
        if netstat -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "[:.]${p}\$"; then
            return 0
        fi
    fi
    return 1
}

pick_port() {
    base=$1
    avoid=${2:-0}
    p=$base
    end=$((base + 200))
    if [ "$end" -gt 65535 ]; then
        end=65535
    fi
    while [ "$p" -le "$end" ]; do
        if [ "$p" -ne "$avoid" ]; then
            if ! port_in_use "$p"; then
                printf '%s' "$p"
                return 0
            fi
        fi
        p=$((p + 1))
    done
    return 1
}

select_ports() {
    validate_port "$HTTP_PORT" || die "无效的 HTTP_PORT: $HTTP_PORT"
    validate_port "$HTTPS_PORT" || die "无效的 HTTPS_PORT: $HTTPS_PORT"
    if [ -n "$ENV_HTTP_PORT" ]; then
        if port_in_use "$HTTP_PORT"; then
            die "指定的 HTTP 端口 $HTTP_PORT 已被占用。"
        fi
    else
        if [ -n "$ENV_HTTPS_PORT" ]; then
            avoid_http="$HTTPS_PORT"
        else
            avoid_http=0
        fi
        new_http=$(pick_port "$HTTP_PORT" "$avoid_http") || die "找不到空闲的 HTTP 端口。"
        if [ "$new_http" != "$HTTP_PORT" ]; then
            info "端口 $HTTP_PORT 已被占用，HTTP 自动改用 $new_http"
        fi
        HTTP_PORT="$new_http"
    fi
    if [ -n "$ENV_HTTPS_PORT" ]; then
        if [ "$HTTPS_PORT" = "$HTTP_PORT" ]; then
            die "HTTP 与 HTTPS 端口不能相同：$HTTPS_PORT"
        fi
        if port_in_use "$HTTPS_PORT"; then
            die "指定的 HTTPS 端口 $HTTPS_PORT 已被占用。"
        fi
    else
        new_https=$(pick_port "$HTTPS_PORT" "$HTTP_PORT") || die "找不到空闲的 HTTPS 端口。"
        if [ "$new_https" != "$HTTPS_PORT" ]; then
            info "端口 $HTTPS_PORT 已被占用，HTTPS 自动改用 $new_https"
        fi
        HTTPS_PORT="$new_https"
    fi
}

container_exists() {
    $SUDO docker container inspect "$CONTAINER_NAME" >/dev/null 2>&1
}

container_running() {
    st=$($SUDO docker inspect --format '{{.State.Running}}' "$CONTAINER_NAME" 2>/dev/null || true)
    if [ "$st" = "true" ]; then
        return 0
    fi
    return 1
}

get_container_port() {
    hp=$($SUDO docker port "$CONTAINER_NAME" "$1/tcp" 2>/dev/null | head -n 1 | sed 's/.*://' | tr -d '\r' || true)
    case "$hp" in
        ''|*[!0-9]*) return 1 ;;
    esac
    printf '%s' "$hp"
}

ADOPTED=0
adopt_existing_ports() {
    hp=$(get_container_port 3000 || true)
    sp=$(get_container_port 3001 || true)
    if [ -n "$hp" ]; then
        HTTP_PORT="$hp"
    fi
    if [ -n "$sp" ]; then
        HTTPS_PORT="$sp"
    fi
    if [ -n "$hp" ] && [ -n "$sp" ]; then
        ADOPTED=1
    fi
}

pull_image() {
    info "拉取镜像 $IMAGE（首次较慢，上游镜像压缩层约 1 GB）..."
    if ! $SUDO docker pull "$IMAGE"; then
        warn "镜像拉取失败。"
        warn "请检查服务器到 ghcr.io 的网络；如遇限流，可先执行 docker login ghcr.io。"
        return 1
    fi
    ok "镜像拉取完成"
}

run_container() {
    info "创建并启动容器 $CONTAINER_NAME ..."
    if ! mkdir -p "$DATA_DIR/files"; then
        warn "无法创建数据目录：$DATA_DIR/files（请检查权限）。"
        return 1
    fi
    gpu_args=""
    if [ "$ENABLE_GPU" = "1" ] && [ -d /dev/dri ]; then
        gpu_args="--device /dev/dri:/dev/dri"
    fi
    if ! cid=$($SUDO docker run -d \
        --name "$CONTAINER_NAME" \
        --restart unless-stopped \
        -p "${HTTP_PORT}:3000" \
        -p "${HTTPS_PORT}:3001" \
        -e PUID="$PUID" \
        -e PGID="$PGID" \
        -e TZ="$TZ" \
        -e TITLE="$TITLE" \
        -e AUTO_START_WECHAT="$AUTO_START_WECHAT" \
        -e ENABLE_WECHAT_AUTO_LOGIN="$ENABLE_WECHAT_AUTO_LOGIN" \
        -e AUTO_LOGIN_DELAY="$AUTO_LOGIN_DELAY" \
        -e ENABLE_WECHAT_NIGHTLY_RESTART="$ENABLE_WECHAT_NIGHTLY_RESTART" \
        -e SHM_SIZE="$SHM_SIZE" \
        -v "$DATA_DIR:/config" \
        -v "$DATA_DIR/files:/config/files" \
        --shm-size="$SHM_SIZE" \
        $gpu_args \
        "$IMAGE"); then
        warn "容器启动失败，最近日志："
        $SUDO docker logs --tail 60 "$CONTAINER_NAME" 2>&1 || true
        return 1
    fi
    ok "容器已创建：$(printf '%s' "$cid" | cut -c1-12)"
}

# ---------------------------------------------------------------------------
# Health / status / summary
# ---------------------------------------------------------------------------

http_ok() {
    url=$1
    if have curl; then
        curl -kfsS -m 5 -o /dev/null "$url" >/dev/null 2>&1
    elif have wget; then
        wget -q --no-check-certificate -T 5 -O /dev/null "$url" >/dev/null 2>&1
    else
        return 1
    fi
}

http_code() {
    url=$1
    if have curl; then
        curl -ksS -m 5 -o /dev/null -w '%{http_code}' "$url" 2>/dev/null || true
    else
        printf '000'
    fi
}

wait_ready() {
    info "等待服务就绪（最多 ${WAIT_SECONDS}s，首次启动需 1-3 分钟）..."
    waited=0
    ready=0
    while [ "$waited" -lt "$WAIT_SECONDS" ]; do
        if http_ok "http://127.0.0.1:${HTTP_PORT}/skill"; then
            ready=1
            break
        fi
        if ! container_running; then
            warn "容器已退出，启动失败。"
            break
        fi
        sleep 2
        waited=$((waited + 2))
        if [ $((waited % 20)) -eq 0 ]; then
            printf '  ... 已等待 %ss\n' "$waited"
        fi
    done
    if [ "$ready" -ne 1 ]; then
        warn "服务未在 ${WAIT_SECONDS}s 内就绪。"
        $SUDO docker ps -a --filter "name=${CONTAINER_NAME}" 2>/dev/null || true
        printf '%s\n' "---- 容器最近日志 ----" >&2
        $SUDO docker logs --tail 60 "$CONTAINER_NAME" 2>&1 | tail -n 60 >&2 || true
        return 1
    fi
    ok "服务健康检查通过（/skill 返回 200）"
    code=$(http_code "http://127.0.0.1:${HTTP_PORT}/mcp")
    if [ "$code" = "401" ]; then
        ok "MCP 鉴权检查通过（未带 Token 返回 401）"
    elif [ "$code" = "000" ]; then
        :
    else
        warn "MCP 未鉴权请求返回 $code（预期 401）"
    fi
    return 0
}

detect_public_ip() {
    if [ -n "$PUBLIC_IP" ]; then
        printf '%s' "$PUBLIC_IP"
        return 0
    fi
    ip=""
    if have curl; then
        for u in https://api.ipify.org https://ipv4.icanhazip.com https://ifconfig.me/ip; do
            ip=$(curl -fsS -m 5 "$u" 2>/dev/null | tr -d ' \r\n' || true)
            case "$ip" in
                ''|*[!0-9a-fA-F.:]*) ip="" ;;
                *) break ;;
            esac
        done
    elif have wget; then
        ip=$(wget -q -T 5 -O - https://api.ipify.org 2>/dev/null | tr -d ' \r\n' || true)
    fi
    if [ -z "$ip" ]; then
        ip=$(hostname -I 2>/dev/null | awk '{print $1}' || true)
    fi
    printf '%s' "${ip:-<服务器IP>}"
}

print_summary() {
    token=""
    if [ -r "$DATA_DIR/token" ]; then
        token=$(tr -d '\r\n' < "$DATA_DIR/token" 2>/dev/null || true)
    fi
    pub=$(detect_public_ip)
    section "部署完成"
    printf '  容器名称 : %s\n' "$CONTAINER_NAME"
    printf '  镜像     : %s\n' "$IMAGE"
    printf '  数据目录 : %s\n' "$DATA_DIR"
    printf '  访问密码 : %s\n' "${token:-（尚未生成，请稍候查看 $DATA_DIR/token 或 docker logs）}"
    printf '\n'
    printf '  桌面 HTTPS : https://%s:%s/   （自签证书，浏览器首次需点“继续访问”）\n' "$pub" "$HTTPS_PORT"
    printf '  桌面 HTTP  : http://%s:%s/    （远程浏览器请用 HTTPS；本机/反代/Agent 可用 HTTP）\n' "$pub" "$HTTP_PORT"
    printf '  MCP 接口   : http://%s:%s/mcp  （Header: Authorization: Bearer <TOKEN>）\n' "$pub" "$HTTP_PORT"
    printf '  Skill 文档 : http://%s:%s/skill （无需鉴权）\n' "$pub" "$HTTP_PORT"
    printf '  本机检查   : curl -fsS http://127.0.0.1:%s/skill | head\n' "$HTTP_PORT"
    printf '\n'
    printf '  下一步：打开桌面 HTTPS 链接 → 用户名任意、密码填上面的访问密码 → 扫码登录微信。\n'
    printf '  常用命令：sh install.sh --status | --logs | --update | --uninstall\n'
    printf '  提示：云服务器安全组/防火墙需放行 TCP %s 和 %s。\n' "$HTTP_PORT" "$HTTPS_PORT"
}

show_status() {
    if ! have docker; then
        warn "Docker 未安装。"
        exit 1
    fi
    if ! docker_ok; then
        warn "Docker 服务未运行。"
        exit 1
    fi
    if ! container_exists; then
        warn "容器 $CONTAINER_NAME 不存在。"
        exit 1
    fi
    status=$($SUDO docker inspect --format '{{.State.Status}}' "$CONTAINER_NAME" 2>/dev/null || printf 'unknown')
    health=$($SUDO docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$CONTAINER_NAME" 2>/dev/null || printf 'unknown')
    image=$($SUDO docker inspect --format '{{.Config.Image}}' "$CONTAINER_NAME" 2>/dev/null || printf 'unknown')
    started=$($SUDO docker inspect --format '{{.State.StartedAt}}' "$CONTAINER_NAME" 2>/dev/null || printf 'unknown')
    hp=$(get_container_port 3000 || true)
    sp=$(get_container_port 3001 || true)
    printf '容器名称 : %s\n' "$CONTAINER_NAME"
    printf '状态     : %s  健康: %s\n' "$status" "$health"
    printf '镜像     : %s\n' "$image"
    printf '启动时间 : %s\n' "$started"
    printf 'HTTP端口 : %s\n' "${hp:-未知}"
    printf 'HTTPS端口: %s\n' "${sp:-未知}"
    printf '数据目录 : %s\n' "$DATA_DIR"
    if [ -r "$DATA_DIR/token" ]; then
        printf '访问密码 : %s\n' "$(tr -d '\r\n' < "$DATA_DIR/token")"
    else
        printf '访问密码 : 未生成\n'
    fi
    pub=$(detect_public_ip)
    if [ -n "$hp" ]; then
        printf '桌面 HTTP  : http://%s:%s/\n' "$pub" "$hp"
        printf 'MCP 接口   : http://%s:%s/mcp\n' "$pub" "$hp"
        printf 'Skill 文档 : http://%s:%s/skill\n' "$pub" "$hp"
    fi
    if [ -n "$sp" ]; then
        printf '桌面 HTTPS : https://%s:%s/\n' "$pub" "$sp"
    fi
}

do_uninstall() {
    ensure_privileges
    if have docker && docker_ok; then
        if container_exists; then
            info "停止并删除容器 $CONTAINER_NAME ..."
            if $SUDO docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1; then
                ok "容器已删除"
            else
                warn "删除容器失败，请手动检查。"
            fi
        else
            info "容器 $CONTAINER_NAME 不存在。"
        fi
    else
        info "Docker 未安装或未运行，跳过容器清理。"
    fi
    if [ "$PURGE" -eq 1 ]; then
        case "$DATA_DIR" in
            ""|"/"|"/root"|"/home"|"/opt"|"/var"|"/usr"|"/etc")
                die "拒绝删除可疑的数据目录：$DATA_DIR"
                ;;
        esac
        if [ -e "$DATA_DIR" ]; then
            $SUDO rm -rf "$DATA_DIR"
            ok "已删除数据目录 $DATA_DIR"
        fi
    else
        info "保留数据目录 $DATA_DIR（如需一并删除请加 --purge）。"
    fi
}

print_dry_run() {
    printf '\n%s== 将要执行（--dry-run，不实际执行） ==%s\n' "$C_BOLD" "$C_RESET"
    printf '  Docker 安装: '
    if have docker; then
        printf '已安装，跳过\n'
    else
        printf '未安装，将按包管理器 %s 自动安装\n' "$PKG_MGR"
    fi
    printf '  数据目录: mkdir -p %s/files\n' "$DATA_DIR"
    printf '  拉取镜像: docker pull %s\n' "$IMAGE"
    printf '  启动容器:\n'
    printf '    docker run -d --name %s --restart unless-stopped \\\n' "$CONTAINER_NAME"
    printf '      -p %s:3000 -p %s:3001 \\\n' "$HTTP_PORT" "$HTTPS_PORT"
    printf '      -e PUID=%s -e PGID=%s -e TZ=%s -e TITLE=%s \\\n' "${PUID:-1000}" "${PGID:-1000}" "$TZ" "$TITLE"
    printf '      -e AUTO_START_WECHAT=%s -e ENABLE_WECHAT_AUTO_LOGIN=%s \\\n' "$AUTO_START_WECHAT" "$ENABLE_WECHAT_AUTO_LOGIN"
    printf '      -v %s:/config -v %s/files:/config/files \\\n' "$DATA_DIR" "$DATA_DIR"
    printf '      --shm-size=%s %s\n' "$SHM_SIZE" "$IMAGE"
    printf '  健康检查: curl -fsS http://127.0.0.1:%s/skill\n' "$HTTP_PORT"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

while [ $# -gt 0 ]; do
    case "$1" in
        --check) MODE="check" ;;
        --dry-run) MODE="dry-run" ;;
        --update) MODE="update" ;;
        --status) MODE="status" ;;
        --logs) MODE="logs" ;;
        --uninstall|--remove) MODE="uninstall" ;;
        --purge) PURGE=1 ;;
        --force) FORCE=1 ;;
        -h|--help) MODE="help" ;;
        --version) printf 'wechatwangye installer 1.0.0\n'; exit 0 ;;
        *)
            printf '未知参数：%s\n\n' "$1" >&2
            usage
            exit 2
            ;;
    esac
    shift
done

if [ "$MODE" = "help" ]; then
    usage
    exit 0
fi

detect_all

if [ "$MODE" = "uninstall" ]; then
    do_uninstall
    exit 0
fi

if [ "$MODE" = "status" ]; then
    show_status
    exit 0
fi

if [ "$MODE" = "logs" ]; then
    if ! have docker; then
        die "Docker 未安装。"
    fi
    if ! docker_ok; then
        die "Docker 服务未运行。"
    fi
    if ! container_exists; then
        die "容器 $CONTAINER_NAME 不存在。"
    fi
    exec $SUDO docker logs -f --tail 100 "$CONTAINER_NAME"
fi

print_report
preflight

if [ "$MODE" = "check" ]; then
    ok "环境满足 weixin-runtime 运行要求。"
    exit 0
fi

if [ "$MODE" = "dry-run" ]; then
    if [ "$(id -u)" -eq 0 ]; then
        PUID="${PUID:-1000}"
        PGID="${PGID:-1000}"
    else
        PUID=$(id -u)
        PGID=$(id -g)
    fi
    select_ports
    print_dry_run
    exit 0
fi

ensure_privileges

if ! have docker; then
    install_docker
fi
if ! start_docker; then
    die "Docker 守护进程不可用，请检查上方日志。"
fi

if [ "$(id -u)" -eq 0 ]; then
    PUID="${PUID:-1000}"
    PGID="${PGID:-1000}"
else
    PUID=$(id -u)
    PGID=$(id -g)
fi
case "$PUID" in ''|*[!0-9]*|0) die "无效的 PUID：$PUID" ;; esac
case "$PGID" in ''|*[!0-9]*|0) die "无效的 PGID：$PGID" ;; esac

RUN_STATE="new"
PULLED=0

if container_exists; then
    ex_image=$($SUDO docker inspect --format '{{.Config.Image}}' "$CONTAINER_NAME" 2>/dev/null || true)
    case "$ex_image" in
        *weixin-runtime*) ;;
        *)
            die "容器名 $CONTAINER_NAME 已被其他镜像占用：${ex_image:-unknown}。可设置 CONTAINER_NAME 换名后重试。"
            ;;
    esac
    adopt_existing_ports
    if [ "$MODE" = "update" ]; then
        info "更新模式：先拉取最新镜像，成功后再重建容器..."
        if ! pull_image; then
            die "镜像拉取失败，现有容器未改动。"
        fi
        PULLED=1
        if ! $SUDO docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1; then
            die "无法删除旧容器。"
        fi
        RUN_STATE="new"
    elif container_running; then
        info "容器 $CONTAINER_NAME 已在运行，跳过重复创建。"
        $SUDO docker update --restart unless-stopped "$CONTAINER_NAME" >/dev/null 2>&1 || true
        RUN_STATE="existing"
    else
        info "容器 $CONTAINER_NAME 已存在但未运行，正在启动..."
        if ! $SUDO docker start "$CONTAINER_NAME" >/dev/null; then
            warn "启动旧容器失败，尝试重新创建（数据保留）..."
            $SUDO docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
            ADOPTED=0
            select_ports
            if ! pull_image; then
                die "镜像拉取失败。"
            fi
            PULLED=1
            RUN_STATE="new"
        else
            RUN_STATE="existing"
        fi
    fi
fi

if [ "$RUN_STATE" = "new" ]; then
    if [ "$ADOPTED" -ne 1 ]; then
        select_ports
    fi
    if [ "$PULLED" -ne 1 ]; then
        if ! pull_image; then
            die "镜像拉取失败，未创建容器。"
        fi
    fi
    if ! run_container; then
        die "容器创建失败。"
    fi
fi

if ! wait_ready; then
    die "服务未就绪，请查看上方日志（docker logs $CONTAINER_NAME）。"
fi

print_summary
