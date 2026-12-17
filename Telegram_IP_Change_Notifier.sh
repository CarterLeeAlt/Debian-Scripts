#!/usr/bin/env bash
# shellcheck shell=bash

export LANG=C.UTF-8
export LC_ALL=C.UTF-8

# ==========================================================
#  VPS IP Change - Telegram Notifier
#  所有需要修改的参数都集中在这里
# ==========================================================

# ---------- 节点 / 展示信息 ----------
NODE_NAME="ByteVirt"          # 节点名称 / 线路名称
NODE_TAG="HiNet"                   # 节点编号，可留空
PROJECT_NAME="VPS IP Change Notifier" # 消息底部签名
MESSAGE_TITLE="公网 IP 变更警报"       # Telegram 消息标题

# ---------- Telegram 配置 ----------
BOT_TOKEN="YOUR_BOT_TOKEN"           # Bot Token
CHAT_ID="YOUR_CHAT_ID"               # Telegram Chat ID
TELEGRAM_API_BASE="https://api.telegram.org"

# ---------- 运行配置 ----------
TZ_NAME="Asia/Shanghai"              # 显示时间使用的时区
ENABLE_SET_TIMEZONE="false"          # 是否强制修改系统时区：true / false
IP_FILE="/var/tmp/last_public_ip.txt" # 上次 IP 保存位置
NOTIFY_ON_NO_CHANGE="false"          # IP 未变化时是否也推送：true / false
EXIT_SILENT_ON_IP_FAIL="true"        # 获取 IP 失败时是否静默退出：true / false

# ---------- 检测超时配置 ----------
TOTAL_TIMEOUT=10                      # 所有接口总超时秒数
CONNECT_TIMEOUT=3                     # 单接口连接超时秒数
RETRY_SLEEP="0.5"                    # 接口失败后的短暂停顿

# ---------- 公网 IP 检测接口 ----------
API_ENDPOINTS=(
    "https://one.one.one.one/cdn-cgi/trace"
    "https://cloudflare.com/cdn-cgi/trace"
    "https://api-ipv4.ip.sb/geoip"
    "https://api.ipapi.is"
    "https://myip.ipip.net/json"
    "https://ifconfig.co/json"
    "https://ipapi.co/json"
)

# ==========================================================
#  内部逻辑：一般无需修改
# ==========================================================

set_timezone() {
    [[ "$ENABLE_SET_TIMEZONE" == "true" ]] || return 0

    local tz_file="/usr/share/zoneinfo/${TZ_NAME}"
    if command -v timedatectl >/dev/null 2>&1; then
        timedatectl set-timezone "$TZ_NAME" >/dev/null 2>&1 || true
    elif [[ -f "$tz_file" ]]; then
        ln -sf "$tz_file" /etc/localtime >/dev/null 2>&1 || true
        echo "$TZ_NAME" > /etc/timezone 2>/dev/null || true
    fi
}

html_escape() {
    local s="$1"
    s=${s//&/&amp;}
    s=${s//</&lt;}
    s=${s//>/&gt;}
    s=${s//\"/&quot;}
    printf '%s' "$s"
}

is_ipv4() {
    local ip="$1"
    [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1

    local IFS='.' octet
    read -r -a octet <<< "$ip"
    for n in "${octet[@]}"; do
        (( n >= 0 && n <= 255 )) || return 1
    done
    return 0
}

extract_ip() {
    local response="$1"
    local extracted_ip=""

    if grep -q '^ip=' <<< "$response"; then
        extracted_ip=$(grep '^ip=' <<< "$response" | head -n1 | cut -d= -f2)
    elif command -v jq >/dev/null 2>&1; then
        extracted_ip=$(jq -r '.ip // .query // .address // .ip_address // empty' <<< "$response" 2>/dev/null)
    fi

    if [[ -z "$extracted_ip" || "$extracted_ip" == "null" ]]; then
        extracted_ip=$(grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' <<< "$response" | head -n1)
    fi

    if is_ipv4 "$extracted_ip"; then
        printf '%s' "$extracted_ip"
        return 0
    fi
    return 1
}

get_public_ip() {
    local start_ts now_ts elapsed remaining ct api response extracted_ip
    start_ts=$(date +%s)

    for api in "${API_ENDPOINTS[@]}"; do
        now_ts=$(date +%s)
        elapsed=$((now_ts - start_ts))
        remaining=$((TOTAL_TIMEOUT - elapsed))
        (( remaining > 0 )) || break

        ct=$CONNECT_TIMEOUT
        (( remaining < ct )) && ct=$remaining

        response=$(curl -4 -fsSL \
            --connect-timeout "$ct" \
            --max-time "$remaining" \
            "$api" 2>/dev/null || true)

        if [[ -n "$response" ]] && extracted_ip=$(extract_ip "$response"); then
            DETECT_SOURCE="$api"
            printf '%s' "$extracted_ip"
            return 0
        fi

        now_ts=$(date +%s)
        elapsed=$((now_ts - start_ts))
        remaining=$((TOTAL_TIMEOUT - elapsed))
        (( remaining > 0 )) || break
        sleep "$RETRY_SLEEP"
    done

    return 1
}

send_telegram() {
    local text="$1"

    curl -fsSL -X POST "${TELEGRAM_API_BASE}/bot${BOT_TOKEN}/sendMessage" \
        --data-urlencode "chat_id=${CHAT_ID}" \
        --data-urlencode "text=${text}" \
        --data-urlencode "parse_mode=HTML" \
        --data-urlencode "disable_web_page_preview=true" \
        >/dev/null
}

build_message() {
    local status_emoji="$1"
    local status_text="$2"
    local old_ip="$3"
    local new_ip="$4"
    local now_time="$5"
    local source_api="$6"

    local safe_title safe_node safe_tag safe_old safe_new safe_time safe_source safe_project
    safe_title=$(html_escape "$MESSAGE_TITLE")
    safe_node=$(html_escape "$NODE_NAME")
    safe_tag=$(html_escape "$NODE_TAG")
    safe_old=$(html_escape "${old_ip:-无}")
    safe_new=$(html_escape "$new_ip")
    safe_time=$(html_escape "$now_time")
    safe_source=$(html_escape "$source_api")
    safe_project=$(html_escape "$PROJECT_NAME")

    cat <<MSG
✅ <b>${safe_title}</b>
-------------------------------------------------------
📌 <b>节点信息</b>
├ 名称：<code>${safe_node}</code>
├ 编号：<code>${safe_tag:-未设置}</code>
└ 时区：<code>${TZ_NAME}</code>

🌐 <b>IP 信息</b>
├ 旧 IP：<code>${safe_old}</code>
└ 新 IP：<code>${safe_new}</code>

⚙️ <b>运行状态</b>
├ 状态：${status_emoji} <b>${status_text}</b>
└ 时间：<code>${safe_time}</code>
-------------------------------------------------------
🤖 <i>${safe_project}</i>
MSG
}

main() {
    set_timezone

    local current_ip last_ip now_time message status_emoji status_text
    DETECT_SOURCE=""

    if ! current_ip=$(get_public_ip); then
        if [[ "$EXIT_SILENT_ON_IP_FAIL" == "true" ]]; then
            exit 0
        fi

        now_time=$(TZ="$TZ_NAME" date '+%Y-%m-%d %H:%M:%S')
        message=$(build_message "🔴" "公网 IP 检测失败" "" "获取失败" "$now_time" "全部检测接口超时或异常")
        send_telegram "$message" || echo "Telegram send failed" >&2
        exit 1
    fi

    if [[ -f "$IP_FILE" ]]; then
        last_ip=$(tr -d '\r\n' < "$IP_FILE")
    else
        last_ip=""
    fi

    if [[ "$current_ip" != "$last_ip" ]]; then
        mkdir -p "$(dirname "$IP_FILE")"
        printf '%s\n' "$current_ip" > "$IP_FILE"

        status_emoji="🟢"
        status_text="IP 变更记录已更新"
    else
        [[ "$NOTIFY_ON_NO_CHANGE" == "true" ]] || exit 0
        status_emoji="✅"
        status_text="IP 未变化，状态正常"
    fi

    now_time=$(TZ="$TZ_NAME" date '+%Y-%m-%d %H:%M:%S')
    message=$(build_message "$status_emoji" "$status_text" "$last_ip" "$current_ip" "$now_time" "$DETECT_SOURCE")
    send_telegram "$message" || echo "Telegram send failed" >&2
}

main "$@"
