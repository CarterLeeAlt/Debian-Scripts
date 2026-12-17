#!/usr/bin/env bash
# Debian Manager 2.0.0 · Debian 11 / 12 / 13
# 从 Source/lib 构建。修改源码后请重新生成。
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then set -Eeuo pipefail; fi

# 模块 00_core
# 核心底座：平台门禁、交互、原子文件替换、互斥锁和事务恢复。

dm_ui_init() {
    DM_UI_TTY=no
    DM_C_RESET= DM_C_BOLD= DM_C_DIM= DM_C_CYAN= DM_C_GREEN= DM_C_YELLOW= DM_C_RED=
    DM_E_RESET= DM_E_BOLD= DM_E_DIM= DM_E_CYAN= DM_E_GREEN= DM_E_YELLOW= DM_E_RED=
    if [[ -t 1 && -z ${NO_COLOR:-} && ${TERM:-dumb} != dumb ]]; then
        DM_UI_TTY=yes
        DM_C_RESET=$'\033[0m'
        DM_C_BOLD=$'\033[1m'
        DM_C_DIM=$'\033[2m'
        DM_C_CYAN=$'\033[36m'
        DM_C_GREEN=$'\033[32m'
        DM_C_YELLOW=$'\033[33m'
        DM_C_RED=$'\033[31m'
    fi
    if [[ -t 2 && -z ${NO_COLOR:-} && ${TERM:-dumb} != dumb ]]; then
        DM_E_RESET=$'\033[0m'
        DM_E_BOLD=$'\033[1m'
        DM_E_DIM=$'\033[2m'
        DM_E_CYAN=$'\033[36m'
        DM_E_GREEN=$'\033[32m'
        DM_E_YELLOW=$'\033[33m'
        DM_E_RED=$'\033[31m'
    fi
}

dm_init_paths() {
    DM_ROOT=${DM_ROOT:-}
    DM_ROOT=${DM_ROOT%/}
    DM_STATE_DIR="${DM_ROOT}/var/lib/debian-manager"
    DM_BACKUP_DIR="$DM_STATE_DIR/backups"
    DM_LOCK_FILE="${DM_ROOT}/run/debian-manager.lock"
    export DEBIAN_FRONTEND=noninteractive
}

dm_net_cache_invalidate() {
    DM_CACHE_PUB_LOADED=no
    DM_CACHE_PUB_V4=
    DM_CACHE_PUB_V6=
    DM_GEO_LOADED=no
    DM_GEO_COUNTRY=
    DM_GEO_TZ=
}

dm_init() {
    DM_VERSION=2.0.0
    dm_init_paths
    dm_net_cache_invalidate
    DM_IN_WIZARD=no
    DM_WIZARD_STEP=
    dm_ui_init
}

dm_log() {
    if [[ ${DM_UI_TTY:-no} == yes ]]; then printf '  %s[信息]%s %s\n' "${DM_E_CYAN:-}" "${DM_E_RESET:-}" "$*" >&2
    else printf '%s[信息]%s %s\n' "${DM_E_CYAN:-}" "${DM_E_RESET:-}" "$*" >&2; fi
}
dm_ok() {
    if [[ ${DM_UI_TTY:-no} == yes ]]; then printf '  %s[完成]%s %s\n' "${DM_E_GREEN:-}" "${DM_E_RESET:-}" "$*" >&2
    else printf '%s[完成]%s %s\n' "${DM_E_GREEN:-}" "${DM_E_RESET:-}" "$*" >&2; fi
}
dm_warn() {
    if [[ ${DM_UI_TTY:-no} == yes ]]; then printf '  %s[注意]%s %s\n' "${DM_E_YELLOW:-}" "${DM_E_RESET:-}" "$*" >&2
    else printf '%s[注意]%s %s\n' "${DM_E_YELLOW:-}" "${DM_E_RESET:-}" "$*" >&2; fi
}
dm_err() {
    if [[ ${DM_UI_TTY:-no} == yes ]]; then printf '  %s[错误]%s %s\n' "${DM_E_RED:-}" "${DM_E_RESET:-}" "$*" >&2
    else printf '%s[错误]%s %s\n' "${DM_E_RED:-}" "${DM_E_RESET:-}" "$*" >&2; fi
}

dm_heading() { dm_ui_section "$@"; }

dm_ui_clear() {
    if [[ ${DM_UI_TTY:-no} == yes ]]; then printf '\033[2J\033[H'; fi
}

dm_ui_rule() {
    printf '%s────────────────────────────────────────────────────────────────────%s\n' "${DM_C_DIM:-}" "${DM_C_RESET:-}"
}

dm_ui_display_width() {
    local LC_ALL=C text=$1 i len byte width=0
    len=${#text}
    for ((i=0; i<len; i++)); do
        printf -v byte '%d' "'${text:i:1}"
        if (( byte < 128 )); then
            width=$((width + 1))
        elif (( byte >= 227 )); then
            width=$((width + 2))
        elif (( byte >= 192 )); then
            width=$((width + 1))
        fi
    done
    printf '%s' "$width"
}

dm_ui_banner() {
    local title=$1 subtitle=${2:-} width right_width pad=2
    if [[ -n ${DM_WIZARD_STEP:-} && ( -z $subtitle || $subtitle == 'Debian Manager' ) ]]; then
        subtitle=$DM_WIZARD_STEP
    fi
    dm_ui_clear
    if [[ ${DM_UI_TTY:-no} == yes ]]; then
        printf '\n'
        if [[ -n $subtitle ]]; then
            width=$(dm_ui_display_width "$title")
            right_width=$(dm_ui_display_width "$subtitle")
            if (( 64 - width - right_width > 2 )); then pad=$((64 - width - right_width)); fi
            printf '  %s%s%s%s%*s%s%s%s\n' \
                "${DM_C_BOLD:-}" "${DM_C_CYAN:-}" "$title" "${DM_C_RESET:-}" \
                "$pad" '' "${DM_C_DIM:-}" "$subtitle" "${DM_C_RESET:-}"
        else
            printf '  %s%s%s%s\n' "${DM_C_BOLD:-}" "${DM_C_CYAN:-}" "$title" "${DM_C_RESET:-}"
        fi
        dm_ui_rule
    else
        printf '\n%s%s\n' "$title" "${subtitle:+  $subtitle}"
    fi
}

dm_ui_item() {
    local key=$1 label=$2 desc=${3:-} width pad=2 sep='  '
    if (( ${#key} >= 2 )); then sep=' '; fi
    if [[ ${DM_UI_TTY:-no} == yes ]]; then
        if [[ -n $desc ]]; then
            width=$(dm_ui_display_width "$label")
            if (( 24 - width > 2 )); then pad=$((24 - width)); fi
            printf '  %s[%s]%s%s%s%*s%s%s%s\n' \
                "${DM_C_CYAN:-}" "$key" "${DM_C_RESET:-}" "$sep" "$label" \
                "$pad" '' "${DM_C_DIM:-}" "$desc" "${DM_C_RESET:-}"
        else
            printf '  %s[%s]%s%s%s\n' "${DM_C_CYAN:-}" "$key" "${DM_C_RESET:-}" "$sep" "$label"
        fi
    else
        printf '%s) %s%s\n' "$key" "$label" "${desc:+  $desc}"
    fi
}

dm_ui_exit_item() {
    local label=${1:-返回}
    if [[ ${DM_UI_TTY:-no} == yes ]]; then
        printf '\n  %s[0]  %s%s\n' "${DM_C_DIM:-}" "$label" "${DM_C_RESET:-}"
    else
        printf '0) %s\n' "$label"
    fi
}

dm_ui_flush_input() {
    local discarded
    if [[ -t 0 ]]; then
        while IFS= read -r -t 0.01 -n 1 discarded 2>/dev/null; do :; done
    fi
}

dm_ui_select() {
    local _dm_picked _dm_default=${3:-0} _dm_hint="[$2，默认 ${3:-0}]"
    while :; do
        dm_ui_flush_input
        if [[ ${DM_UI_TTY:-no} == yes ]]; then
            printf '\n'
            dm_ui_rule
            printf '  %s选择 %s%s\n' "${DM_C_CYAN:-}" "$_dm_hint" "${DM_C_RESET:-}"
            dm_prompt _dm_picked '  > ' || return "$?"
        else
            dm_prompt _dm_picked "请选择 ${_dm_hint}：" || return "$?"
        fi
        _dm_picked=${_dm_picked#"${_dm_picked%%[![:space:]]*}"}
        _dm_picked=${_dm_picked%"${_dm_picked##*[![:space:]]}"}
        _dm_picked=${_dm_picked:-$_dm_default}
        if [[ $_dm_picked == [0-9] ]] && (( _dm_picked <= ${2#0-} )); then
            printf -v "$1" '%s' "$_dm_picked"
            return 0
        fi
        dm_warn '请选择菜单中的编号。'
        dm_pause '按回车重新选择…' || return "$?"
    done
}

dm_ui_section() {
    if [[ ${DM_UI_TTY:-no} == yes ]]; then
        printf '\n  %s%s▸ %s%s\n' "${DM_C_BOLD:-}" "${DM_C_CYAN:-}" "$*" "${DM_C_RESET:-}"
    else
        printf '\n%s\n' "$*"
    fi
}

dm_ui_kv() {
    local label=$1 value=$2 target=${3:-14} width pad=2
    width=$(dm_ui_display_width "$label")
    if (( target - width > 2 )); then pad=$((target - width)); fi
    if [[ ${DM_UI_TTY:-no} == yes ]]; then
        printf '    %s%s%s%*s%s\n' "${DM_C_DIM:-}" "$label" "${DM_C_RESET:-}" "$pad" '' "$value"
    else
        printf '%s%*s%s\n' "$label" "$pad" '' "$value"
    fi
}

dm_ui_status_strip() {
    local text=$1
    if [[ ${DM_UI_TTY:-no} == yes ]]; then
        printf '  %s当前%s  %s\n' "${DM_C_DIM:-}" "${DM_C_RESET:-}" "$text"
        dm_ui_rule
    else
        printf '当前  %s\n' "$text"
    fi
}

dm_ui_page_end() {
    if [[ ${DM_UI_TTY:-no} == yes ]]; then
        printf '\n'
        dm_ui_rule
    fi
}

dm_is_interactive() { [[ -t 0 && -t 2 ]]; }

dm_prompt() {
    local _dm_read_status
    if [[ ${DM_UI_TTY:-no} == yes && $2 != '  '* ]]; then
        printf '  %s?%s %s' "${DM_E_CYAN:-}" "${DM_E_RESET:-}" "$2" >&2
    else
        printf '%s' "$2" >&2
    fi
    if [[ -z ${3:-} ]]; then
        IFS= read -r "$1" && return 0
        _dm_read_status=$?
    else
        IFS= read -r -t "$3" "$1" && return 0
        _dm_read_status=$?
    fi
    if (( _dm_read_status == 1 )) && [[ ${DM_UI_INPUT_CLOSED:-} == no ]]; then
        DM_UI_INPUT_CLOSED=yes
    fi
    return "$_dm_read_status"
}

dm_pause() {
    local ignored message=${1:-按回车返回菜单…}
    if dm_is_interactive; then
        dm_ui_flush_input
        if [[ ${DM_UI_TTY:-no} == yes ]]; then
            printf '\n' >&2
            dm_prompt ignored "  ${DM_E_DIM:-}${message}${DM_E_RESET:-}"
        else
            dm_prompt ignored "$message"
        fi
    fi
}

# 取消只通知当前菜单操作或向导步骤。调用方保留各入口的返回码。
dm_ui_cancel() {
    if [[ ${DM_UI_CANCELLED:-} == no ]]; then DM_UI_CANCELLED=yes; fi
    return "${1:-0}"
}

dm_ui_run() {
    local warning=$1 result=0 DM_UI_CANCELLED=no DM_UI_INPUT_CLOSED=no DM_UI_NEEDS_PAUSE=no
    shift
    "$@" || result=$?
    if (( result == 130 )); then return "$result"; fi
    if [[ $DM_UI_INPUT_CLOSED == yes ]]; then return 1; fi
    if [[ $DM_UI_CANCELLED == yes ]]; then
        if [[ $DM_UI_NEEDS_PAUSE == yes ]]; then dm_pause; fi
        return 0
    fi
    if (( result != 0 )); then dm_warn "$warning"; fi
    dm_pause
}

dm_confirm() {
    local message=$1 code=${2:-} response question
    if [[ -n $code ]]; then
        if [[ ${DM_UI_TTY:-no} == yes ]]; then
            printf '\n  %s?%s %s\n' "${DM_E_YELLOW:-}" "${DM_E_RESET:-}" "$message" >&2
            printf '    %s%s%s%s\n' "${DM_E_BOLD:-}" "${DM_E_YELLOW:-}" "$code" "${DM_E_RESET:-}" >&2
            question="  ${DM_E_DIM:-}输入上方验证码确认（留空取消）：${DM_E_RESET:-}"
        else
            printf '%s\n  %s\n' "$message" "$code" >&2
            question='输入上方验证码确认（留空取消）：'
        fi
    else
        if [[ ${DM_UI_TTY:-no} == yes ]]; then
            printf '\n' >&2
            question="  ${DM_E_CYAN:-}?${DM_E_RESET:-} ${message} ${DM_E_DIM:-}[y/N]${DM_E_RESET:-} "
        else
            question="$message [y/N] "
        fi
    fi
    # 1 是明确拒绝，2 表示未读到完整答复。
    dm_prompt response "$question" "${3:-}" || return 2
    response=${response#"${response%%[![:space:]]*}"}
    response=${response%"${response##*[![:space:]]}"}
    if [[ -n $code ]]; then
        if [[ $response == "$code" ]]; then return 0; fi
        if [[ -n $response ]]; then
            dm_warn '验证码不匹配，操作已取消。'
        else
            dm_log '已取消操作。'
        fi
        if [[ -n ${DM_UI_NEEDS_PAUSE:-} ]]; then
            DM_UI_NEEDS_PAUSE=yes
        else
            dm_pause
        fi
        return 1
    else
        [[ $response == [yY] || $response == [yY][eE][sS] ]]
    fi
}

dm_parse_uint() {
    local digits=${1:-} min=${2:-0} max=${3:-2147483647} value
    [[ $digits =~ ^[0-9]+$ ]] || return 1
    digits=${digits#"${digits%%[!0]*}"}
    digits=${digits:-0}
    [[ ${#digits} -le 10 ]] || return 1
    value=$((10#$digits))
    (( value >= min && value <= max )) || return 1
    printf '%s\n' "$value"
}

dm_detect_os() {
    local file="${DM_ROOT:-}/etc/os-release" key value id= version= codename=
    DM_DEBIAN_VERSION= DM_DEBIAN_CODENAME=
    [[ -r $file ]] || { dm_err "读不到 $file。"; return 1; }
    while IFS='=' read -r key value || [[ -n $key ]]; do
        case $value in
            \"*\") value=${value:1:-1} ;;
            \'*\') value=${value:1:-1} ;;
        esac
        case $key in
            ID) id=$value ;;
            VERSION_ID) version=$value ;;
            VERSION_CODENAME) codename=$value ;;
        esac
    done < "$file"
    case "$id/$version/$codename" in
        debian/11/bullseye|debian/12/bookworm|debian/13/trixie) ;;
        *) dm_err '仅支持 Debian 11 (bullseye)、12 (bookworm) 和 13 (trixie)。'; return 1 ;;
    esac
    DM_DEBIAN_VERSION=$version DM_DEBIAN_CODENAME=$codename
}

dm_require_supported_debian() {
    dm_detect_os || return 1
    if [[ $DM_DEBIAN_VERSION == 11 ]]; then
        dm_warn 'Debian 11 官方 Debian LTS 已于 2026-08-31 结束。'
    fi
}

dm_require_root() {
    (( EUID == 0 )) || { dm_err '此操作需要 root，请以 root 重新运行管理脚本。'; return 1; }
}

dm_has_systemd() {
    [[ -d ${DM_ROOT:-}/run/systemd/system ]] && command -v systemctl >/dev/null
}

dm_service_active() { dm_has_systemd && dm_exec_close_lock_fd systemctl is-active --quiet "$1"; }

dm_sysctl_effective_files() {
    local directory file name resolved names index legacy="${DM_ROOT:-}/etc/sysctl.conf"
    local -A selected=() seen=()
    local -a ordered=() effective=()
    for directory in /etc /run /usr/local/lib /usr/lib /lib; do
        for file in "${DM_ROOT:-}$directory/sysctl.d/"*.conf; do
            [[ -f $file || -L $file ]] || continue
            name=${file##*/}
            [[ ${selected[$name]+yes} ]] || selected[$name]=$file
        done
    done
    if (( ${#selected[@]} )); then
        names=$(printf '%s\n' "${!selected[@]}" | LC_ALL=C sort) || return 1
        while IFS= read -r name; do ordered+=("${selected[$name]}"); done <<< "$names"
    fi
    if [[ ${DM_DEBIAN_VERSION:-} == 11 || ${DM_DEBIAN_VERSION:-} == 12 || ${1:-} == --scan-legacy ]]; then
        if [[ ! ${selected[99-sysctl.conf]+yes} && -f $legacy ]]; then ordered+=("$legacy"); fi
    fi
    # 同一目标有多个别名时保留最后一次加载的位置。
    for ((index=${#ordered[@]}-1; index>=0; index--)); do
        file=${ordered[index]}
        if [[ -L $file && $(readlink -- "$file") == /dev/null ]]; then continue; fi
        [[ -f $file ]] || continue
        resolved=$(realpath -e -- "$file") || return 1
        [[ $resolved == /dev/null ]] && continue
        if [[ $resolved != "${DM_ROOT:-}/"* || ! -r $resolved || $file == *[$'\t\r\n']* || $resolved == *[$'\t\r\n']* ]]; then
            dm_err "无法在管理根目录内读取 sysctl 配置：$file"
            return 1
        fi
        if [[ -s $resolved && ! ${seen[$resolved]+yes} ]]; then
            effective+=("$file")
            seen[$resolved]=yes
        fi
    done
    for ((index=${#effective[@]}-1; index>=0; index--)); do printf '%s\n' "${effective[index]}"; done
}

dm_private_dir() {
    local dir=$1
    [[ ! -L $dir ]] || { dm_err "拒绝使用软链接作为事务目录：$dir"; return 1; }
    if [[ ! -d $dir ]]; then (umask 077; mkdir -p -- "$dir") || return 1; fi
    [[ -d $dir && -O $dir && ! -L $dir && $(stat -c '%a' -- "$dir") == 700 ]] ||
        { dm_err "事务目录须归当前用户所有且权限为 700：$dir"; return 1; }
}

# 原子替换目录项。调用方决定何时替换软链接、何时写入其目标文件。
dm_atomic_write() {
    local target=$1 input=${2:--} mode=${3:-} unlock=${4:-no} temporary
    [[ ! -e $target || -f $target || -L $target ]] ||
        { dm_err "无法替换非常规文件：$target"; return 1; }
    temporary=$(mktemp -- "${target%/*}/.debian-manager.XXXXXXXX") || return 1
    if [[ $input == - ]]; then
        cat > "$temporary" || { rm -f -- "$temporary"; return 1; }
    else
        cat -- "$input" > "$temporary" || { rm -f -- "$temporary"; return 1; }
    fi
    if [[ -f $target && ! -L $target ]]; then
        if ! chown --reference="$target" -- "$temporary" ||
            ! chmod --reference="$target" -- "$temporary"; then
            rm -f -- "$temporary"
            return 1
        fi
    else
        mode=${mode:-0644}
    fi
    if [[ -n $mode ]] && ! chmod -- "$mode" "$temporary"; then
        rm -f -- "$temporary"
        return 1
    fi
    if [[ $unlock == yes ]] && ! dm_safe_chattr_unlock "$target"; then
        rm -f -- "$temporary"
        return 1
    fi
    if ! mv -fT -- "$temporary" "$target"; then
        if [[ $unlock == yes && -f $target ]] && ! dm_safe_chattr_lock "$target"; then
            dm_err "无法恢复现有文件的不可变属性：$target"
        fi
        rm -f -- "$temporary"
        return 1
    fi
}

dm_file_immutable() {
    local attributes
    [[ -f $1 && ! -L $1 ]] && command -v lsattr >/dev/null || return 1
    attributes=$(lsattr -d -- "$1" 2>/dev/null) || return 1
    [[ ${attributes%% *} == *i* ]]
}

dm_safe_chattr_unlock() {
    [[ -f $1 && ! -L $1 ]] || return 1
    if dm_file_immutable "$1"; then chattr -i -- "$1"; fi
}

dm_safe_chattr_lock() {
    [[ -f $1 && ! -L $1 ]] || return 1
    chattr +i -- "$1"
}

dm_acquire_lock() {
    [[ -z ${DM_LOCK_FD:-} ]] || return 0
    dm_init_paths || return 1
    command -v flock >/dev/null || { dm_err '缺少 flock，无法独占配置操作。'; return 1; }
    [[ ! -L $DM_LOCK_FILE && ( ! -e $DM_LOCK_FILE || ( -f $DM_LOCK_FILE && -O $DM_LOCK_FILE ) ) ]] || return 1
    mkdir -p -- "${DM_LOCK_FILE%/*}" || return 1
    exec {DM_LOCK_FD}>>"$DM_LOCK_FILE" || return 1
    if ! flock -x -w "${1:-0}" "$DM_LOCK_FD"; then
        dm_release_lock
        dm_err '另一管理进程正在修改配置。'
        return 1
    fi
}

dm_release_lock() {
    if [[ -n ${DM_LOCK_FD:-} ]]; then
        exec {DM_LOCK_FD}>&-
        unset DM_LOCK_FD
    fi
}

dm_exec_close_lock_fd() (
    if [[ -n ${DM_LOCK_FD:-} ]]; then
        [[ $DM_LOCK_FD =~ ^[0-9]+$ ]] && eval "exec ${DM_LOCK_FD}>&-" || exit 1
    fi
    exec "$@"
)

dm_run_quiet() {
    local output result=0
    # 末尾标记保留原输出的换行，便于原样回放失败诊断。
    output=$({
        "$@"
        result=$?
        printf '\001'
        exit "$result"
    } 2>&1) || result=$?
    if (( result != 0 )); then printf '%s' "${output%$'\001'}" >&2; fi
    return "$result"
}

dm_with_lock() {
    local result=0
    if [[ -n ${DM_LOCK_FD:-} ]]; then "$@"; return; fi
    dm_acquire_lock || return 1
    "$@" || result=$?
    dm_release_lock
    return "$result"
}

dm_tx_dir() {
    [[ ${1:-} =~ ^[0-9]{8}T[0-9]{6}Z-[A-Za-z0-9]{8}$ ]] || return 1
    printf '%s/var/lib/debian-manager/backups/%s\n' "${DM_ROOT:-}" "$1"
}

dm_tx_no_pending() {
    local status state
    for status in "${DM_ROOT:-}"/var/lib/debian-manager/backups/*/status; do
        [[ -f $status ]] || continue
        if [[ ${status%/status} == "${1:-}" ]]; then continue; fi
        state=$(<"$status")
        case $state in
            pending|rollback-failed) dm_err "事务 ${status%/status} 尚待确认或恢复。"; return 1 ;;
        esac
    done
}

# 事务写入在同一把锁内完成。DM_TX_ID / DM_TX_DIR 供调用方登记运行态快照。
dm_tx_begin() {
    local name=$1 stamp file
    shift
    [[ -n ${DM_LOCK_FD:-} && -n $name && $name != *[$'\t\r\n']* ]] || return 1
    dm_tx_no_pending || return 1
    dm_private_dir "$DM_STATE_DIR" && dm_private_dir "$DM_BACKUP_DIR" || return 1
    stamp=$(date -u +%Y%m%dT%H%M%SZ) || return 1
    DM_TX_DIR=$(mktemp -d -- "$DM_BACKUP_DIR/$stamp-XXXXXXXX") || return 1
    DM_TX_ID=${DM_TX_DIR##*/}
    DM_TX_CALLBACK_COUNT=0
    mkdir -m 700 -- "$DM_TX_DIR/files" "$DM_TX_DIR/callbacks" || return 1
    printf '%s\n' "$name" > "$DM_TX_DIR/name" && : > "$DM_TX_DIR/manifest.tsv" || return 1
    for file in "$@"; do dm_tx_add_file "$file" || return 1; done
    printf 'pending\n' | dm_atomic_write "$DM_TX_DIR/status" - 0600
}

dm_tx_add_file() {
    local path=$1 kind=missing link=- mode=- owner=- immutable=no copy=- index saved
    [[ -n ${DM_LOCK_FD:-} && -n ${DM_TX_DIR:-} && -f $DM_TX_DIR/manifest.tsv &&
        $path == "${DM_ROOT:-}/"* && $path != *[$'\t\n\r']* && $path != */../* && $path != */.. ]] || return 1
    if [[ -f $DM_TX_DIR/status && $(<"$DM_TX_DIR/status") != pending ]]; then return 1; fi
    while IFS=$'\t' read -r saved _; do
        if [[ $saved == "$path" ]]; then return 0; fi
    done < "$DM_TX_DIR/manifest.tsv"
    if [[ -L $path ]]; then
        kind=link
        IFS= read -r -d '' link < <(readlink -z -- "$path") || return 1
        [[ $link != *[$'\t\n\r']* ]] || { dm_err "软链接目标含无法登记的字符：$path"; return 1; }
    elif [[ -f $path ]]; then
        kind=file
        index=$(wc -l < "$DM_TX_DIR/manifest.tsv") || return 1
        copy="files/$index"
        cp -a -- "$path" "$DM_TX_DIR/$copy" || return 1
        if dm_file_immutable "$path"; then immutable=yes; fi
    elif [[ -e $path ]]; then
        dm_err "事务仅接受常规文件或软链接：$path"
        return 1
    fi
    if [[ $kind != missing ]]; then
        mode=$(stat -c '%a' -- "$path") && owner=$(stat -c '%u:%g' -- "$path") || return 1
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$path" "$kind" "$link" "$mode" "$owner" "$immutable" "$copy" >> "$DM_TX_DIR/manifest.tsv"
}

# 回调按登记顺序执行，参数以 NUL 分隔保存。回调不依赖调用者的局部状态。
dm_tx_add_callback() {
    local callback
    [[ -n ${DM_LOCK_FD:-} && -n ${DM_TX_DIR:-} && $# -gt 0 ]] || return 1
    DM_TX_CALLBACK_COUNT=${DM_TX_CALLBACK_COUNT:-0}
    while :; do
        DM_TX_CALLBACK_COUNT=$((DM_TX_CALLBACK_COUNT + 1))
        printf -v callback '%s/callbacks/%06d' "$DM_TX_DIR" "$DM_TX_CALLBACK_COUNT"
        [[ -e $callback ]] || break
    done
    printf '%s\0' "$@" | dm_atomic_write "$callback" - 0600
}

dm_tx_restore_file() {
    local dir=$1 path=$2 kind=$3 link=$4 mode=$5 owner=$6 immutable=$7 copy=$8 staging result=0 current_immutable=no
    if dm_file_immutable "$path"; then current_immutable=yes; fi
    if [[ $kind == file && -f $path && ! -L $path && $immutable == yes &&
        $(stat -c '%a:%u:%g' -- "$path") == "$mode:$owner" ]] && cmp -s -- "$path" "$dir/$copy"; then
        if [[ $current_immutable == no ]]; then dm_safe_chattr_lock "$path"; fi
        return
    elif [[ $kind == link && -L $path && $(readlink -- "$path") == "$link" &&
        $(stat -c '%u:%g' -- "$path") == "$owner" ]]; then
        return 0
    fi
    if [[ $kind != missing ]]; then
        staging=$(mktemp -d -- "${path%/*}/.debian-manager.XXXXXXXX") || return 1
        case $kind in
            file) cp -aT -- "$dir/$copy" "$staging/file" || result=1 ;;
            link) ln -s -- "$link" "$staging/file" && chown -h -- "$owner" "$staging/file" || result=1 ;;
            *) result=1 ;;
        esac
    fi
    if (( result == 0 )); then
        if [[ $current_immutable == yes ]] && ! dm_safe_chattr_unlock "$path"; then
            result=1
        elif { [[ $kind == missing ]] && rm -f -- "$path"; } ||
             { [[ $kind != missing ]] && mv -fT -- "$staging/file" "$path"; }; then
            if [[ $immutable == yes ]]; then dm_safe_chattr_lock "$path" || result=1; fi
        else
            result=1
            if [[ $current_immutable == yes && -f $path ]] && ! dm_safe_chattr_lock "$path"; then
                dm_err "无法恢复现有文件的不可变属性：$path"
            fi
        fi
    fi
    if [[ -n ${staging:-} ]]; then
        rm -f -- "$staging/file" && rmdir -- "$staging" || result=1
    fi
    return "$result"
}

dm_tx_file_state() {
    local path=$1 kind value metadata immutable=no
    if [[ -L $path ]]; then
        kind=link
        IFS= read -r -d '' value < <(readlink -z -- "$path") && [[ $value != *[$'\t\r\n']* ]] || return 1
    elif [[ -f $path ]]; then
        kind=file
        value=$(sha256sum < "$path") || return 1
        value=${value%% *}
        if dm_file_immutable "$path"; then immutable=yes; fi
    elif [[ ! -e $path ]]; then
        printf 'missing\t-\t-\t-\tno\n'
        return
    else
        return 1
    fi
    metadata=$(stat -c $'%a\t%u:%g' -- "$path") || return 1
    printf '%s\t%s\t%s\t%s\n' "$kind" "$value" "$metadata" "$immutable"
}

dm_tx_record_committed_state() {
    local dir=$1 path fingerprint
    while IFS=$'\t' read -r path _; do
        fingerprint=$(dm_tx_file_state "$path") || { dm_err "无法记录提交时的文件状态：$path"; return 1; }
        printf '%s\t%s\n' "$path" "$fingerprint" || return 1
    done < "$dir/manifest.tsv"
}

dm_tx_check_committed_state() {
    local dir=$1 path fingerprint saved_path saved_state result=0
    local -a recorded=()
    [[ ! -e $dir/no-post-commit-rollback ]] || {
        dm_err '该事务仅支持提交前自动回滚，提交后旧文件已释放，不支持历史还原。'; return 1;
    }
    [[ -f $dir/committed-state.tsv ]] && mapfile -t recorded < "$dir/committed-state.tsv" || {
        dm_err '缺少提交时的文件状态，无法安全回滚此历史事务。'; return 1;
    }
    local index=0
    while IFS=$'\t' read -r path _; do
        IFS=$'\t' read -r saved_path saved_state <<< "${recorded[index]:-}"
        if [[ $path != "$saved_path" ]] || ! fingerprint=$(dm_tx_file_state "$path") || [[ $fingerprint != "$saved_state" ]]; then
            dm_err "提交后文件已变化或无法核对，拒绝历史回滚：$path"
            result=1
        fi
        index=$((index + 1))
    done < "$dir/manifest.tsv"
    (( index == ${#recorded[@]} )) || return 1
    return "$result"
}

dm_tx_check_commit_order() {
    local dir=$1 seq status newer newer_seq path
    local -A targets=()
    if [[ ! -f $dir/commit-seq ]] || ! seq=$(<"$dir/commit-seq") || [[ ! $seq =~ ^[1-9][0-9]{0,17}$ ]]; then
        dm_err '缺少有效提交序号，无法安全回滚此历史事务。'
        return 1
    fi
    while IFS=$'\t' read -r path _; do targets["$path"]=yes; done < "$dir/manifest.tsv"
    for status in "$DM_BACKUP_DIR"/*/status; do
        newer=${status%/status}
        [[ $newer != "$dir" && -f $status && $(<"$status") == committed && -f $newer/commit-seq ]] || continue
        newer_seq=$(<"$newer/commit-seq") || return 1
        [[ $newer_seq =~ ^[1-9][0-9]{0,17}$ ]] || { dm_err "事务 ${newer##*/} 的提交序号无效。"; return 1; }
        (( newer_seq > seq )) || continue
        while IFS=$'\t' read -r path _; do
            if [[ ${targets[$path]+yes} ]]; then
                dm_err "较新事务 ${newer##*/} 也修改了 $path，请先按提交倒序回滚。"
                return 1
            fi
        done < "$newer/manifest.tsv" || return 1
    done
}

dm_tx_rollback_locked() {
    local id=$1 pending_only=${2:-} dir state line callback result=0 i
    local -a entries fields argv
    dir=$(dm_tx_dir "$id") && [[ -f $dir/status && -f $dir/manifest.tsv ]] || return 1
    state=$(<"$dir/status")
    case $state in
        pending|rollback-failed) ;;
        committed)
            if [[ -n $pending_only ]]; then dm_cancel_rollback_timer "$id"; return; fi
            dm_tx_check_commit_order "$dir" && dm_tx_check_committed_state "$dir" || return 1 ;;
        rolled-back|discarded) dm_cancel_rollback_timer "$id"; return ;;
        *) return 1 ;;
    esac
    dm_tx_no_pending "$dir" || return 1
    mapfile -t entries < "$dir/manifest.tsv" || return 1
    for ((i=${#entries[@]} - 1; i>=0; i--)); do
        line=${entries[i]}
        IFS=$'\t' read -r -a fields <<< "$line"
        if ! dm_tx_restore_file "$dir" "${fields[@]}"; then
            dm_err "回滚文件失败：${fields[0]}"
            result=1
        fi
    done
    local DM_TX_DIR=$dir DM_TX_ID=$id
    # 当前开机周期内恢复运行状态；开机恢复只还原持久配置，由各服务正常加载。
    if [[ $pending_only != --boot ]]; then
        for callback in "$dir"/callbacks/*; do
            [[ -f $callback ]] || continue
            if ! mapfile -d '' -t argv < "$callback" || [[ ${#argv[@]} == 0 ]]; then
                dm_err "无法读取回滚回调：$callback"
                result=1
                continue
            fi
            if ! { if declare -F -- "${argv[0]}" >/dev/null; then "${argv[@]}"; else dm_run_quiet dm_exec_close_lock_fd "${argv[@]}"; fi; }; then
                dm_err "回滚回调失败：${argv[0]:-未知}"
                result=1
            fi
        done
    fi
    dm_net_cache_invalidate
    if (( result == 0 )); then
        printf 'rolled-back\n' | dm_atomic_write "$dir/status" - 0600 || return 1
        dm_cancel_rollback_timer "$id" || return 1
        dm_ui_section '事务回滚结果'
        dm_ui_kv '备份事务' "$id"
        dm_ui_kv '事务状态' '已回滚'
        dm_ok "已回滚事务 $id。"
    else
        printf 'rollback-failed\n' | dm_atomic_write "$dir/status" - 0600 || return 1
        dm_err "事务 $id 回滚不完整，快照保留在 $dir。"
    fi
    return "$result"
}

dm_tx_rollback() { dm_with_lock dm_tx_rollback_locked "$@"; }

dm_tx_fail() {
    dm_tx_rollback "$1"
    return 1
}

dm_tx_commit_locked() {
    local dir committed seq=0 counter="$DM_STATE_DIR/commit-seq"
    dir=$(dm_tx_dir "$1") && [[ -f $dir/status && $(<"$dir/status") == pending ]] ||
        { dm_err '事务已结束或回滚，无法确认。'; return 1; }
    if [[ -e $counter ]]; then
        seq=$(<"$counter") || return 1
        if [[ ! $seq =~ ^[1-9][0-9]{0,17}$ || $seq == 999999999999999999 ]]; then
            dm_err "不能从此文件分配新提交序号：$counter"
            return 1
        fi
    fi
    seq=$((seq + 1))
    committed=$(dm_tx_record_committed_state "$dir") || return 1
    printf '%s' "${committed:+$committed$'\n'}" | dm_atomic_write "$dir/committed-state.tsv" - 0600 || return 1
    # 先保留序号，再发布提交状态。中断可以留下空号，但不会重复使用。
    printf '%s\n' "$seq" | dm_atomic_write "$counter" - 0600 &&
        printf '%s\n' "$seq" | dm_atomic_write "$dir/commit-seq" - 0600 || return 1
    printf 'committed\n' | dm_atomic_write "$dir/status" - 0600 || return 1
    if [[ -f $dir/timer ]] && ! sync -f -- "$dir"; then
        dm_warn '无法将已提交状态同步到磁盘，暂保留自动恢复单元。'
        return 0
    fi
    if ! dm_cancel_rollback_timer "$1"; then
        dm_warn '事务已提交。仍在的自动恢复单元会跳过回滚并再次尝试清理。'
    fi
}

dm_tx_commit() { dm_with_lock dm_tx_commit_locked "$@"; }

# 仅在尚未更改系统配置时调用，保留已采集的诊断资料。
dm_tx_discard() {
    local dir
    [[ -n ${DM_LOCK_FD:-} ]] && dir=$(dm_tx_dir "$1") || return 1
    printf 'discarded\n' | dm_atomic_write "$dir/status" - 0600
}

dm_tx_list() {
    local status dir note
    for status in "${DM_ROOT:-}"/var/lib/debian-manager/backups/*/status; do
        [[ -f $status ]] || continue
        dir=${status%/status}
        note=
        if [[ -f $dir/no-post-commit-rollback ]]; then note='（仅支持提交前回滚）'; fi
        printf '%s\t%s\t%s%s\n' "${dir##*/}" "$(<"$status")" "$(<"$dir/name")" "$note"
    done
}

dm_tx_show_table() {
    local id state name label color count=0 w pad
    local -a rows=()
    while IFS= read -r id; do
        [[ -n $id ]] && rows+=("$id")
    done < <(dm_tx_list)
    if (( ${#rows[@]} == 0 )); then
        printf '\n  %s暂无历史事务记录。%s\n' "${DM_C_DIM:-}" "${DM_C_RESET:-}"
        return 0
    fi
    printf '\n  %s事务编号                状态        操作说明%s\n' "${DM_C_DIM:-}" "${DM_C_RESET:-}"
    if [[ ${DM_UI_TTY:-no} == yes ]]; then dm_ui_rule; fi
    for count in "${!rows[@]}"; do
        IFS=$'\t' read -r id state name <<< "${rows[count]}"
        case $state in
            committed) label='已提交'; color=${DM_C_GREEN:-} ;;
            pending) label='待确认'; color=${DM_C_YELLOW:-} ;;
            rolled-back) label='已回滚'; color=${DM_C_DIM:-} ;;
            rollback-failed) label='回滚失败'; color=${DM_C_RED:-} ;;
            discarded) label='已放弃'; color=${DM_C_DIM:-} ;;
            *) label=$state; color=${DM_C_DIM:-} ;;
        esac
        w=$(dm_ui_display_width "$label")
        pad=$((12 - w)); (( pad < 2 )) && pad=2
        printf '  %-22s  %s%s%s%*s%s\n' "$id" "$color" "$label" "${DM_C_RESET:-}" "$pad" '' "$name"
    done
}

dm_arm_rollback_timer() {
    local id=$1 seconds dir runner function_name units unit condition exec_path mount_path runner_path=$PATH
    seconds=$(dm_parse_uint "$2" 1 86400) && dir=$(dm_tx_dir "$id") || return 1
    [[ -n ${DM_LOCK_FD:-} && -f $dir/status && $(<"$dir/status") == pending ]] || return 1
    if ! dm_has_systemd || ! command -v systemd-run >/dev/null; then
        dm_warn '独立自动回滚不可用。请确认已登录带外控制台。'
        return 2
    fi
    if [[ -z ${DM_ROOT:-} ]]; then runner_path=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin; fi
    runner="$dir/rollback.sh"
    units="${DM_ROOT:-}/etc/systemd/system" unit="dm-rollback-boot-$id.service"
    condition=${dir//%/%%}
    exec_path=${runner//%/%%}
    exec_path=${exec_path//\\/\\\\}; exec_path=${exec_path//\"/\\\"}
    mount_path=${exec_path%/*}
    exec_path=${exec_path//\$/\$\$}
    [[ $runner != *[$'\r\n']* ]] || return 1
    {
        printf 'set -o pipefail\nexport PATH=%q DM_ROOT=%q\nunset DM_LOCK_FD\n' "$runner_path" "${DM_ROOT:-}"
        while IFS= read -r function_name; do
            declare -f "$function_name"
        done < <(compgen -A function dm_)
        printf 'dm_acquire_lock 300 && dm_tx_rollback_locked %q "${1:---pending-only}"\n' "$id"
    } | dm_atomic_write "$runner" - 0600 || return 1
    printf 'armed\n' | dm_atomic_write "$dir/timer" - 0600 || return 1
    if ! mkdir -p -- "$units/multi-user.target.wants" || ! {
        printf '# 由 Debian Manager 管理。\n[Unit]\nDefaultDependencies=no\nConditionPathExists=%s/status\n' "$condition"
        printf 'RequiresMountsFor="%s"\nAfter=local-fs.target\n' "$mount_path"
        printf 'Before=network-pre.target ssh.service ssh.socket systemd-sysctl.service ufw.service shutdown.target\nConflicts=shutdown.target\n'
        printf '[Service]\nType=oneshot\nExecStart=/bin/bash --noprofile --norc "%s" --boot\n' "$exec_path"
        printf '[Install]\nWantedBy=multi-user.target\n'
    } | dm_atomic_write "$units/$unit" || ! ln -s -- "../$unit" "$units/multi-user.target.wants/$unit" ||
        ! dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl daemon-reload || ! sync -f -- "$dir" "$units" ||
        ! dm_run_quiet dm_exec_close_lock_fd systemd-run --unit="dm-rollback-$id" --on-active="${seconds}s" --timer-property=AccuracySec=1s \
            --collect /bin/bash --noprofile --norc "${runner//%/%%}"; then
        dm_cancel_rollback_timer "$id"
        return 1
    fi
}

dm_cancel_rollback_timer() {
    local dir unit="dm-rollback-$1.timer" boot="dm-rollback-boot-$1.service" units="${DM_ROOT:-}/etc/systemd/system" result=0
    dir=$(dm_tx_dir "$1") || return 1
    [[ -f $dir/timer || -e $units/$boot || -L $units/multi-user.target.wants/$boot ]] || return 0
    # 已开始执行的服务会再次检查事务状态，无需终止服务进程。
    if dm_service_active "$unit"; then dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl stop "$unit" || result=1; fi
    rm -f -- "$units/multi-user.target.wants/$boot" "$units/$boot" || result=1
    if [[ -z ${DM_ROOT:-} ]] || dm_has_systemd; then dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl daemon-reload || result=1; fi
    if (( result == 0 )); then rm -f -- "$dir/timer" || result=1; fi
    return "$result"
}

# 模块 10_status
# 只读状态：系统、网络、SSH、防火墙、内核参数和外部服务。

dm_iface_valid() { [[ $1 =~ ^[[:alnum:]_][[:alnum:]_.-]{0,14}$ && $1 != all && $1 != default ]]; }

dm_ipv6_ifaces() {
    local entry iface
    for entry in "${DM_ROOT:-}"/proc/sys/net/ipv6/conf/*/disable_ipv6; do
        [[ -f $entry ]] || continue
        iface=${entry%/*}
        iface=${iface##*/}
        case $iface in all|default|lo) continue ;; esac
        printf '%s\n' "$iface"
    done
}

dm_default_ifaces() {
    ip -o "-$1" route show default | awk '$1 == "default" {
        for (i=1; i<NF; i++) if ($i=="dev" && !seen[$(i+1)]++) print $(i+1)
    }'
}

dm_global_addrs() {
    ip -o "-$1" addr show scope global | awk '$2 != "lo" && $0 !~ / (tentative|dadfailed|deprecated)( |$)/ { print $4 }'
}

dm_resolv_conf_servers_lines() {
    local file=${1:-"${DM_ROOT:-}/etc/resolv.conf"}
    [[ -r $file ]] || return 0
    awk '$1=="nameserver" && !seen[$2]++ {print $2}' "$file" 2>/dev/null || :
}

dm_resolv_conf_servers() {
    local limit=${1:-0} file=${2:-"${DM_ROOT:-}/etc/resolv.conf"}
    dm_resolv_conf_servers_lines "$file" | awk -v limit="$limit" 'limit==0 || NR<=limit {printf "%s%s", (NR>1?", ":""), $0}'
}

dm_is_resolved_stub_ip() {
    [[ $1 == 127.0.0.53 || $1 == 127.0.0.54 ]]
}

dm_resolv_has_stub() {
    local ip
    while IFS= read -r ip; do
        [[ -n $ip ]] || continue
        if dm_is_resolved_stub_ip "$ip"; then return 0; fi
    done < <(dm_resolv_conf_servers_lines "${1:-}")
    return 1
}

dm_resolv_is_stub_only() {
    local ip count=0
    while IFS= read -r ip; do
        [[ -n $ip ]] || continue
        count=$((count + 1))
        if ! dm_is_resolved_stub_ip "$ip"; then return 1; fi
    done < <(dm_resolv_conf_servers_lines "${1:-}")
    (( count > 0 ))
}

dm_nss_uses_resolve() {
    local file="${DM_ROOT:-}/etc/nsswitch.conf"
    [[ -r $file ]] || return 1
    awk '
        { sub(/#.*/, "") }
        /^[[:blank:]]*hosts[[:blank:]]*:/ {
            sub(/^[[:blank:]]*hosts[[:blank:]]*:/, "")
            gsub(/\[[^]]*\]/, " ")
            n=split($0, a, /[[:blank:]]+/)
            for (i=1; i<=n; i++) {
                if (a[i]=="resolve") { found=1; exit 0 }
                if (a[i]=="dns") { exit 1 }
            }
            exit 1
        }
        END { exit !found }
    ' "$file"
}

dm_current_dns_summary() {
    local servers= upstream= nss_resolved=no
    servers=$(dm_resolv_conf_servers 4)
    if ! dm_resolv_has_stub && dm_nss_uses_resolve && dm_service_active systemd-resolved.service; then
        nss_resolved=yes
    fi
    if { dm_resolv_has_stub || [[ $nss_resolved == yes ]]; } && [[ -z ${DM_ROOT:-} ]] &&
        command -v resolvectl >/dev/null && dm_service_active systemd-resolved.service; then
        upstream=$(LC_ALL=C timeout 2 resolvectl dns 2>/dev/null | awk '
            { for (i=1; i<=NF; i++) if ($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || $i ~ /^[0-9a-fA-F:]+:[0-9a-fA-F:]+$/) if (!seen[$i]++) a[++n]=$i }
            END { for (i=1; i<=n && i<=4; i++) printf "%s%s", (i>1?", ":""), a[i] }' 2>/dev/null) || upstream=
        if [[ -n $upstream ]]; then
            printf '%s (resolved)\n' "$upstream"
            return 0
        fi
    fi
    if [[ $nss_resolved == yes ]]; then
        printf '未读取到上游 (resolved)\n'
        return 0
    fi
    printf '%s\n' "$servers"
}

# glibc 只识别顶格且后接空格或制表符的 options 指令。
dm_resolv_options_line() { [[ $1 == 'options '* || $1 == $'options\t'* ]]; }

dm_resolv_use_vc_inspect() {
    local options_file content line number=0 token server has_server=no
    local -a fields
    dm_dns_inspect
    DM_DNS_FORCE_TCP=unsupported
    case $DM_DNS_MODE in
        systemd-resolved)
            if [[ -z $DM_DNS_REASON ]]; then
                DM_DNS_REASON='当前 DNS 由 systemd-resolved 管理。它没有强制普通上游走明文 TCP 53 的配置项。'
            fi
            return 0 ;;
        动态|stub-inactive) return 0 ;;
        非法) DM_DNS_FORCE_TCP=invalid; return 0 ;;
    esac
    options_file=$DM_DNS_FILE
    DM_DNS_FORCE_TCP=invalid
    if [[ ! -e $options_file ]]; then
        DM_DNS_REASON="DNS 配置文件不存在：$options_file。请先配置 DNS 服务器。"
        return 0
    fi
    if [[ ! -r $options_file ]] || ! content=$(cat -- "$options_file"); then
        DM_DNS_REASON="无法读取 DNS 配置文件：$options_file。"
        return 0
    fi
    DM_DNS_FORCE_TCP=off
    while IFS= read -r line; do
        number=$((number + 1))
        if dm_resolv_options_line "$line"; then
            IFS=$' \t' read -r -a fields <<< "$line"
            if [[ $line == *['#;']* ]]; then DM_DNS_FORCE_TCP=ambiguous; fi
            for token in "${fields[@]:1}"; do
                case $token in
                    use-vc) if [[ $DM_DNS_FORCE_TCP == off ]]; then DM_DNS_FORCE_TCP=on; fi ;;
                    use-vc*|-use-vc*) DM_DNS_FORCE_TCP=ambiguous ;;
                esac
            done
            if [[ $DM_DNS_FORCE_TCP == ambiguous ]]; then
                DM_DNS_REASON="$options_file:$number 的 options 行有歧义。请将注释放到独立行，或规范 use-vc 选项后重试。"
                return 0
            fi
        elif [[ $has_server == no && ( $line == 'nameserver '* || $line == $'nameserver\t'* ) ]]; then
            IFS=$' \t' read -r -a fields <<< "$line"
            server=${fields[1]:-}
            if ! dm_is_resolved_stub_ip "$server" && dm_address_family "$server" >/dev/null; then has_server=yes; fi
        fi
    done <<< "$content"
    if [[ $has_server == no ]]; then
        DM_DNS_FORCE_TCP=invalid
        DM_DNS_REASON="$options_file 没有可用的 nameserver。请先配置 DNS 服务器。"
    fi
}

dm_dns_force_tcp_label() {
    case $DM_DNS_FORCE_TCP in
        on) printf '开启\n' ;;
        off) printf '默认\n' ;;
        unsupported) printf '不适用\n' ;;
        *) printf '异常\n' ;;
    esac
}

dm_dns_file_lock_status() {
    local marker="$DM_STATE_DIR/dns-lock"
    if [[ $DM_DNS_MODE != 静态 ]]; then printf '不适用\n'
    elif [[ ! -f $DM_DNS_FILE ]]; then printf '无可检查的文件\n'
    elif dm_file_immutable "$DM_DNS_FILE"; then
        if dm_dns_lock_managed "$DM_DNS_FILE"; then printf '已锁定（脚本管理）\n'
        elif [[ ( -d $DM_STATE_DIR && ! -x $DM_STATE_DIR ) || ( -e $marker && ! -r $marker ) ]]; then
            printf '已锁定（归属需 root 核对）\n'
        else printf '已锁定（管理员管理）\n'; fi
    else printf '未锁定\n'; fi
}

dm_dns_status_show() {
    local DM_DNS_MODE DM_DNS_FILE DM_DNS_REASON DM_DNS_FORCE_TCP servers
    dm_resolv_use_vc_inspect
    servers=$(dm_current_dns_summary)
    dm_ui_section 'DNS 状态'
    dm_ui_kv '管理模式' "$DM_DNS_MODE"
    dm_ui_kv '生效服务器' "${servers:-未获取到服务器地址}"
    dm_ui_kv '配置文件' "$DM_DNS_FILE"
    dm_ui_kv '强制 TCP 策略' "$(dm_dns_force_tcp_label)"
    if [[ -n $DM_DNS_REASON ]]; then dm_ui_kv '说明' "$DM_DNS_REASON"; fi
    dm_ui_kv '文件锁定' "$(dm_dns_file_lock_status)"
}

dm_public_ip() {
    local family=$1 url raw ip
    local -a urls=()
    [[ -z ${DM_ROOT:-} ]] || return 1
    case $family in
        4) urls=('https://api-ipv4.ip.sb/ip' 'https://4.ipw.cn' 'https://icanhazip.com') ;;
        6) urls=('https://api-ipv6.ip.sb/ip' 'https://6.ipw.cn' 'https://icanhazip.com') ;;
        *) return 1 ;;
    esac
    for url in "${urls[@]}"; do
        raw=
        if command -v curl >/dev/null; then
            raw=$(timeout 3 curl -q --noproxy '*' "-$family" --connect-timeout 2 --max-time 2 -fsS "$url" 2>/dev/null) || raw=
        elif command -v wget >/dev/null; then
            raw=$(timeout 3 wget -qO- "-$family" --no-proxy --timeout=2 --tries=1 "$url" 2>/dev/null) || raw=
        else
            return 1
        fi
        ip=$(tr -d ' \t\r\n' <<< "$raw")
        if [[ -n $ip ]] && [[ $(dm_address_family "$ip" 2>/dev/null) == "$family" ]]; then
            printf '%s\n' "$ip"
            return 0
        fi
    done
    return 1
}

dm_probe_public_ips() {
    local r4=${1:-} r6=${2:-} tmpdir p4= p6=
    DM_PUBLIC_IPV4= DM_PUBLIC_IPV6=
    [[ -z ${DM_ROOT:-} ]] || return 0
    if [[ -z $r4 ]]; then r4=$(dm_default_ifaces 4 2>/dev/null) || r4=; fi
    if [[ -z $r6 ]]; then r6=$(dm_default_ifaces 6 2>/dev/null) || r6=; fi
    [[ -n $r4 || -n $r6 ]] || return 0
    tmpdir=$(mktemp -d) || return 1
    if [[ -n $r4 ]]; then
        ( dm_public_ip 4 > "$tmpdir/v4" 2>/dev/null || : ) &
        p4=$!
    fi
    if [[ -n $r6 ]]; then
        ( dm_public_ip 6 > "$tmpdir/v6" 2>/dev/null || : ) &
        p6=$!
    fi
    if [[ -n $p4 ]]; then wait "$p4" 2>/dev/null || :; fi
    if [[ -n $p6 ]]; then wait "$p6" 2>/dev/null || :; fi
    if [[ -s $tmpdir/v4 ]]; then DM_PUBLIC_IPV4=$(<"$tmpdir/v4"); fi
    if [[ -s $tmpdir/v6 ]]; then DM_PUBLIC_IPV6=$(<"$tmpdir/v6"); fi
    rm -rf -- "$tmpdir"
}

dm_valid_zoneinfo() {
    local zone=${1:-} actual
    [[ $zone =~ ^[a-zA-Z0-9_+.-]+(/[a-zA-Z0-9_+.-]+)*$ ]] || return 1
    actual=$(realpath -e -- "${DM_ROOT:-}/usr/share/zoneinfo/$zone" 2>/dev/null) || return 1
    [[ $actual == "${DM_ROOT:-}/usr/share/zoneinfo/"* && -f $actual && $(head -c 4 "$actual" 2>/dev/null) == TZif ]]
}

dm_probe_ip_geo() {
    local raw= country= tz= url has_tool=no fallback_country= fallback_tz=
    if [[ -n ${DM_ROOT:-} ]] || [[ -z $(dm_default_ifaces 4 2>/dev/null) ]]; then
        DM_GEO_COUNTRY=
        DM_GEO_TZ=
        DM_GEO_LOADED=no
        return 0
    fi
    if [[ ${DM_GEO_LOADED:-no} == yes ]]; then return 0; fi
    DM_GEO_COUNTRY=
    DM_GEO_TZ=
    if command -v curl >/dev/null || command -v wget >/dev/null; then has_tool=yes; fi
    [[ $has_tool == yes ]] || return 0
    for url in 'https://api.ip.sb/geoip' 'https://ipinfo.io/json' 'https://ipwho.is/'; do
        raw= country= tz=
        if command -v curl >/dev/null; then
            raw=$(timeout 3 curl -q --noproxy '*' -4 -A 'DebianManager/2.0' --connect-timeout 2 --max-time 2 -fsS "$url" 2>/dev/null) || raw=
        elif command -v wget >/dev/null; then
            raw=$(timeout 3 wget -qO- -4 --no-proxy -U 'DebianManager/2.0' --timeout=2 --tries=1 "$url" 2>/dev/null) || raw=
        fi
        [[ -n $raw ]] || continue
        raw=${raw//\\\//\/}
        raw=${raw//$'\n'/ }
        raw=${raw//$'\r'/ }
        if [[ $url == *'ipwho.is'* ]] && grep -Eq '"success"[[:space:]]*:[[:space:]]*false' <<< "$raw"; then
            continue
        fi
        if command -v jq >/dev/null; then
            country=$(jq -r '.country_code // .country // empty' <<< "$raw" 2>/dev/null) || country=
            tz=$(jq -r 'if (.timezone | type) == "object" then (.timezone.id // empty) else (.timezone // empty) end' <<< "$raw" 2>/dev/null) || tz=
        else
            country=$(sed -nE 's/.*"country(_code)?"[[:space:]]*:[[:space:]]*"([A-Za-z]{2})".*/\2/p' <<< "$raw" | head -n 1) || country=
            if [[ $url == *'ipwho.is'* ]]; then
                tz=$(sed -nE 's/.*"timezone"[[:space:]]*:[[:space:]]*\{[^}]*"id"[[:space:]]*:[[:space:]]*"([A-Za-z0-9_+.-]+(\/[A-Za-z0-9_+.-]+)*)".*/\1/p' <<< "$raw" | head -n 1) || tz=
            else
                tz=$(sed -nE 's/.*"timezone"[[:space:]]*:[[:space:]]*"([A-Za-z0-9_+.-]+(\/[A-Za-z0-9_+.-]+)*)".*/\1/p' <<< "$raw" | head -n 1) || tz=
            fi
        fi
        country=${country^^}
        [[ $country =~ ^[A-Z]{2}$ ]] || country=
        if [[ -n $tz ]] && ! dm_valid_zoneinfo "$tz"; then tz=; fi
        if [[ -n $country && -n $tz ]]; then
            DM_GEO_COUNTRY=$country
            DM_GEO_TZ=$tz
            DM_GEO_LOADED=yes
            return 0
        fi
        if [[ -z $fallback_country && -z $fallback_tz && ( -n $country || -n $tz ) ]]; then
            fallback_country=$country
            fallback_tz=$tz
        fi
    done
    if [[ -n $fallback_country || -n $fallback_tz ]]; then
        DM_GEO_COUNTRY=$fallback_country
        DM_GEO_TZ=$fallback_tz
    fi
    DM_GEO_LOADED=yes
    return 0
}

dm_format_ip_display() {
    local pub=$1 local_addrs=$2 route=$3
    local local_flat=${local_addrs//$'\n'/, }
    if [[ -n $pub ]]; then
        if [[ -n $local_flat && ", $local_flat" != *", $pub/"* && ", $local_flat" != *", $pub,"* && $local_flat != "$pub" ]]; then
            printf '%s%s%s %s(内网 %s)%s' "${DM_C_GREEN:-}" "$pub" "${DM_C_RESET:-}" "${DM_C_DIM:-}" "$local_flat" "${DM_C_RESET:-}"
        else
            printf '%s%s%s' "${DM_C_GREEN:-}" "$pub" "${DM_C_RESET:-}"
        fi
    elif [[ -n ${DM_ROOT:-} && -n $local_flat ]]; then
        printf '%s' "$local_flat"
    elif [[ -n $route ]]; then
        if [[ -n $local_flat ]]; then
            printf '%s公网不通%s %s(网卡 %s)%s' "${DM_C_YELLOW:-}" "${DM_C_RESET:-}" "${DM_C_DIM:-}" "$local_flat" "${DM_C_RESET:-}"
        else
            printf '%s公网不通%s' "${DM_C_YELLOW:-}" "${DM_C_RESET:-}"
        fi
    else
        printf '%s无%s' "${DM_C_DIM:-}" "${DM_C_RESET:-}"
    fi
}

# 变量供其他模块使用，输出供状态页使用。
dm_detect_default_ifaces() {
    local entry iface candidates
    DM_IFACES_IPV4=$(dm_default_ifaces 4) && DM_IFACES_IPV6=$(dm_default_ifaces 6) || return 1
    candidates=$(
        printf '%s\n' "$DM_IFACES_IPV4" "$DM_IFACES_IPV6"
        for entry in "${DM_ROOT:-}"/sys/class/net/*; do
            [[ -e $entry/device ]] || continue
            iface=${entry##*/}
            if [[ $iface != lo ]]; then printf '%s\n' "$iface"; fi
        done
    )
    if [[ -z ${candidates//$'\n'/} ]]; then
        candidates=$(ip -o link show up | awk -F ': ' '{ sub(/@.*/, "", $2); if ($2!="lo") print $2 }') || return 1
    fi
    DM_IFACES_PRIMARY=$(awk 'NF && !seen[$0]++' <<< "$candidates")
    local v4=${DM_IFACES_IPV4//$'\n'/, } v6=${DM_IFACES_IPV6//$'\n'/, } pri=${DM_IFACES_PRIMARY//$'\n'/, }
    local sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    local v4_disp v6_disp
    if [[ -n $v4 ]]; then v4_disp="${DM_C_GREEN:-}${v4}${DM_C_RESET:-}"; else v4_disp="${DM_C_DIM:-}无${DM_C_RESET:-}"; fi
    if [[ -n $v6 ]]; then v6_disp="${DM_C_GREEN:-}${v6}${DM_C_RESET:-}"; else v6_disp="${DM_C_DIM:-}无${DM_C_RESET:-}"; fi
    dm_ui_kv '默认路由' "IPv4: ${v4_disp}${sep}IPv6: ${v6_disp}"
    if [[ -n $pri && $pri != "$v4" && $pri != "$v6" ]]; then
        dm_ui_kv '主要网卡' "$pri"
    fi
}

dm_nm_active_profiles() { LC_ALL=C dm_exec_close_lock_fd nmcli -t -e no -f UUID,DEVICE connection show --active; }

dm_networkd_file() {
    local output
    output=$(LC_ALL=C SYSTEMD_COLORS=0 dm_exec_close_lock_fd networkctl --no-pager status "$1" 2>/dev/null) || return 1
    awk '$1=="Network" && $2=="File:" && $3 ~ /^\// { sub(/^[[:space:]]*Network File:[[:space:]]*/, ""); print; exit }' <<< "$output"
}

dm_detect_net_manager() {
    local iface entry manager= matches candidate profiles= ifupdown= dhcpcd_running=no networkd_running=no
    DM_NET_MANAGER=内核 DM_NET_CLOUD_INIT=no
    dm_detect_default_ifaces >/dev/null || return 1
    if dm_service_active NetworkManager.service; then profiles=$(dm_nm_active_profiles) || return 1; fi
    if dm_service_active systemd-networkd.service; then networkd_running=yes; fi
    if command -v ifquery >/dev/null && [[ -r ${DM_ROOT:-}/run/network/ifstate ]]; then
        ifupdown=$(awk -F= 'NF>1 && $1!="lo" {print $1}' "${DM_ROOT:-}/run/network/ifstate") || return 1
    fi
    if dm_service_active dhcpcd.service; then dhcpcd_running=yes; fi
    for entry in "${DM_ROOT:-}"/etc/network/interfaces.d/*cloud-init* "${DM_ROOT:-}"/etc/systemd/network/*cloud-init* \
        "${DM_ROOT:-}"/etc/NetworkManager/system-connections/*cloud-init* "${DM_ROOT:-}"/run/cloud-init/network-config.json; do
        if [[ -f $entry ]]; then DM_NET_CLOUD_INIT=yes; break; fi
    done
    while IFS= read -r iface; do
        [[ -n $iface ]] || continue
        matches=()
        if [[ -n $profiles ]] && awk -F: -v dev="$iface" '$2==dev { found=1 } END { exit !found }' <<< "$profiles"; then
            matches+=(NetworkManager)
        fi
        if [[ $networkd_running == yes && -n $(dm_networkd_file "$iface") ]]; then matches+=(systemd-networkd); fi
        if [[ $'\n'$ifupdown$'\n' == *$'\n'"$iface"$'\n'* ]]; then matches+=(ifupdown); fi
        if [[ $dhcpcd_running == yes ]] && (
            [[ -e ${DM_ROOT:-}/var/lib/dhcpcd/"$iface".lease || -e ${DM_ROOT:-}/run/dhcpcd/"$iface".pid ]] ||
            [[ ${#matches[@]} == 0 ]]
        ); then matches+=(dhcpcd); fi
        for candidate in "${matches[@]}"; do
            if [[ -n $manager && $candidate != "$manager" ]]; then
                DM_NET_MANAGER=多管理器
                dm_ui_kv '网络管理' "${DM_C_YELLOW:-}${DM_NET_MANAGER}（${manager} / ${candidate}）${DM_C_RESET:-}"
                return 0
            fi
            manager=$candidate
        done
    done <<< "$DM_IFACES_PRIMARY"
    DM_NET_MANAGER=${manager:-内核}
    local nm_disp=$DM_NET_MANAGER
    if [[ $DM_NET_CLOUD_INIT == yes ]]; then nm_disp+="  ${DM_C_YELLOW:-}(含 cloud-init 网络配置)${DM_C_RESET:-}"; fi
    dm_ui_kv '网络管理' "$nm_disp"
}

dm_apt_force_ipv4_state() {
    local config
    config=$(apt-config -o "Dir::Etc=${DM_ROOT:-}/etc/apt" shell force Acquire::ForceIPv4/b) || return 1
    case $config in
        "force='1'"|"force='true'") printf '开启\n' ;;
        ''|"force='0'"|"force='false'") printf '关闭\n' ;;
        *) return 1 ;;
    esac
}

dm_detect_apt_state() {
    local apt_dir="${DM_ROOT:-}/etc/apt" file count=0 latest= stamp
    for file in "$apt_dir/sources.list" "$apt_dir"/sources.list.d/*.list "$apt_dir"/sources.list.d/*.sources; do
        [[ -f $file ]] || continue
        if grep -Eq '^[[:blank:]]*(deb(-src)?[[:blank:]]|Types:)' "$file"; then count=$((count+1)); fi
    done
    for file in "${DM_ROOT:-}"/var/lib/apt/lists/*_InRelease "${DM_ROOT:-}"/var/lib/apt/lists/*_Release; do
        [[ -f $file ]] || continue
        stamp=$(stat -c '%y' -- "$file") || return 1
        if [[ $stamp > $latest ]]; then latest=$stamp; fi
    done
    if [[ -n $latest ]]; then latest=${latest%%.*}; latest=${latest%:??}; fi
    dm_ui_kv 'APT 源' "${count} 个源文件  ${DM_C_DIM:-}·${DM_C_RESET:-}  索引更新 ${latest:-无索引}"
}

dm_dnsproxy_listener() {
    local listeners
    listeners=$(ss -H -lntup '( sport = :53 )' 2>/dev/null) || return 1
    [[ $listeners == *'"dnsproxy"'* ]]
}

dm_config_value() {
    local file=$1 key=$2
    [[ -r $file ]] || return 1
    awk -F= -v key="$key" '$1 ~ ("^[[:space:]]*" key "[[:space:]]*$") {
        val=$2; sub(/[[:space:]]*[#;].*/, "", val); gsub(/^[[:space:]"\047]+|[[:space:]"\047]+$/, "", val); found=1
    } END { if (found) print val; else exit 1 }' "$file"
}

dm_fail2ban_ipv6_state() {
    local dir="${DM_ROOT:-}/etc/fail2ban" file value result=auto
    [[ -d $dir ]] || return 1
    for file in "$dir/fail2ban.conf" "$dir"/fail2ban.d/*.conf "$dir/fail2ban.local" "$dir"/fail2ban.d/*.local; do
        if value=$(dm_config_value "$file" allowipv6); then result=$value; fi
    done
    printf '%s\n' "$result"
}

dm_detect_ipv6_state() {
    local iface value enabled=0 disabled=0 ipv6_addrs ipv6_default lo='未知' gai='系统默认'
    local apt_v4 ufw_v6 f2b_v6 lo_disp state_disp addr_disp sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}" link_line
    while IFS= read -r iface; do
        [[ -n $iface ]] || continue
        value=$(<"${DM_ROOT:-}/proc/sys/net/ipv6/conf/$iface/disable_ipv6")
        case $value in 0) enabled=$((enabled+1)) ;; 1) disabled=$((disabled+1)) ;; esac
    done < <(dm_ipv6_ifaces)
    if [[ -r ${DM_ROOT:-}/proc/sys/net/ipv6/conf/lo/disable_ipv6 ]]; then
        lo=$(<"${DM_ROOT:-}/proc/sys/net/ipv6/conf/lo/disable_ipv6")
    fi
    case $lo in
        0) lo_disp='lo=启用' ;;
        1) lo_disp="${DM_C_YELLOW:-}lo=禁用${DM_C_RESET:-}" ;;
        *) lo_disp="lo=${lo}" ;;
    esac
    ipv6_addrs=$(dm_global_addrs 6 2>/dev/null) || ipv6_addrs='探测失败'
    ipv6_default=$(dm_default_ifaces 6 2>/dev/null) || ipv6_default='探测失败'
    case $(dm_gai_policy_state) in
        ipv4) gai='IPv4 优先' ;;
        custom) gai='自定义' ;;
        *) gai='默认' ;;
    esac
    if (( enabled > 0 )); then
        state_disp="${DM_C_GREEN:-}已启用 (${enabled} 个接口)${DM_C_RESET:-}"
        if (( disabled > 0 )); then state_disp+="  ${DM_C_DIM:-}·  已关闭 ${disabled}${DM_C_RESET:-}"; fi
    else
        state_disp="${DM_C_DIM:-}已关闭${DM_C_RESET:-}"
    fi
    state_disp+="  ${DM_C_DIM:-}·${DM_C_RESET:-}  ${lo_disp}"
    addr_disp=${ipv6_addrs//$'\n'/, }
    if [[ -z $addr_disp ]]; then addr_disp="${DM_C_DIM:-}无${DM_C_RESET:-}"; fi
    apt_v4=$(dm_apt_force_ipv4_state 2>/dev/null || printf '未知')
    if [[ ! -f ${DM_ROOT:-}/etc/default/ufw ]] && ! command -v ufw >/dev/null; then
        ufw_v6="${DM_C_DIM:-}未安装${DM_C_RESET:-}"
    else
        ufw_v6=$(dm_config_value "${DM_ROOT:-}/etc/default/ufw" IPV6 || printf '未配置')
    fi
    if [[ ! -d ${DM_ROOT:-}/etc/fail2ban ]] && ! command -v fail2ban-client >/dev/null; then
        f2b_v6="${DM_C_DIM:-}未安装${DM_C_RESET:-}"
    else
        f2b_v6=$(dm_fail2ban_ipv6_state || printf '未配置')
    fi
    link_line="APT ForceIPv4 ${apt_v4}${sep}gai.conf ${gai}${sep}UFW ${ufw_v6}${sep}Fail2Ban ${f2b_v6}"
    if dm_dnsproxy_listener; then link_line+="${sep}${DM_C_YELLOW:-}dnsproxy 监听 53${DM_C_RESET:-}"; fi
    dm_ui_kv 'IPv6 状态' "$state_disp"
    if [[ -z ${DM_PUBLIC_IPV6_PREPROBED:-} ]]; then
        local r6_cur=${ipv6_default//$'\n'/, }
        DM_PUBLIC_IPV6=
        if [[ -n $r6_cur && $r6_cur != '探测失败' && -z ${DM_ROOT:-} ]]; then
            DM_PUBLIC_IPV6=$(dm_public_ip 6 2>/dev/null) || DM_PUBLIC_IPV6=
        fi
    fi
    addr_disp=$(dm_format_ip_display "${DM_PUBLIC_IPV6:-}" "$ipv6_addrs" "$ipv6_default")
    dm_ui_kv 'IPv6 地址' "$addr_disp"
    if [[ -n ${ipv6_default//$'\n'/} ]]; then
        dm_ui_kv 'IPv6 路由' "${ipv6_default//$'\n'/, }"
    fi
    dm_ui_kv 'IPv6 联动' "$link_line"
}

dm_ssh_config() {
    command -v sshd >/dev/null || return 1
    LC_ALL=C sshd -T -f "${DM_ROOT:-}/etc/ssh/sshd_config" "$@"
}

dm_detect_ssh_state() {
    local service=no socket=no config= actual= configured= srv_disp auth_disp
    local permit= pw= pubkey= kbd= methods=
    if dm_service_active ssh.service; then service=yes; fi
    if dm_service_active ssh.socket; then socket=yes; fi
    if config=$(dm_ssh_config 2>/dev/null); then
        configured=$(awk '$1=="port" { print $2 }' <<< "$config" | paste -sd ',' -)
    fi
    local main_pid=
    if [[ $service == yes ]]; then main_pid=$(systemctl show -p MainPID --value ssh.service 2>/dev/null || true); fi
    actual=$(LC_ALL=C ss -H -lntp 2>/dev/null | awk -v mpid="$main_pid" '
        {
            if (mpid ~ /^[1-9][0-9]*$/ && $0 ~ /pid=[0-9]+/) {
                if ($0 !~ ("pid=" mpid "([^0-9]|$)")) next
            } else if ($0 !~ /"sshd"|"sshd-session"/) next
            sub(/^.*:/,"",$4); if ($4 ~ /^[0-9]+$/ && !seen[$4]++) print $4
        }' | paste -sd ',' -) || actual=
    if [[ $service == yes || $socket == yes ]]; then
        srv_disp="${DM_C_GREEN:-}运行中${DM_C_RESET:-}  ${DM_C_DIM:-}·${DM_C_RESET:-}  端口 ${actual:-${configured:-未知}}"
        if [[ $socket == yes && $service == no ]]; then srv_disp+=" ${DM_C_DIM:-}(socket 激活)${DM_C_RESET:-}"; fi
        if [[ -n $actual && -n $configured && $actual != "$configured" ]]; then
            srv_disp+="  ${DM_C_YELLOW:-}(配置端口 ${configured})${DM_C_RESET:-}"
        fi
    else
        srv_disp="${DM_C_RED:-}未运行${DM_C_RESET:-}"
    fi
    dm_ui_kv 'SSH 服务' "$srv_disp"
    if [[ -n $config ]]; then
        permit=$(awk '$1=="permitrootlogin" {print $2; exit}' <<< "$config")
        pw=$(awk '$1=="passwordauthentication" {print $2; exit}' <<< "$config")
        pubkey=$(awk '$1=="pubkeyauthentication" {print $2; exit}' <<< "$config")
        kbd=$(awk '$1=="kbdinteractiveauthentication" {print $2; exit}' <<< "$config")
        methods=$(awk '$1=="authenticationmethods" {print $2; exit}' <<< "$config")
        if [[ $permit == no ]]; then
            auth_disp="${DM_C_GREEN:-}禁止 root 登录${DM_C_RESET:-}"
        elif [[ $permit == prohibit-password || $permit == without-password || $methods == publickey || ( $pw == no && $kbd == no ) ]]; then
            auth_disp="${DM_C_GREEN:-}仅允许密钥${DM_C_RESET:-}"
        elif [[ $permit == yes ]]; then
            auth_disp="${DM_C_YELLOW:-}允许密码${DM_C_RESET:-}"
            if [[ $pubkey == yes ]]; then auth_disp+="  ${DM_C_DIM:-}·${DM_C_RESET:-}  允许密钥"; fi
        else
            auth_disp="${permit:-未知}"
        fi
        dm_ui_kv 'root 认证' "$auth_disp"
    fi
}

dm_ufw_active() {
    local output
    output=$(LC_ALL=C ufw status 2>/dev/null) || return 1
    [[ $output == 'Status: active'* ]]
}

dm_detect_firewall_and_f2b_state() {
    local output ufw_disp v4 v6 nft_disp f2b_disp f2b_out banned
    local sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    if ! command -v ufw >/dev/null; then
        ufw_disp="${DM_C_DIM:-}未安装${DM_C_RESET:-}"
    elif output=$(LC_ALL=C ufw status 2>/dev/null); then
        if [[ $output == 'Status: active'* ]]; then
            ufw_disp="${DM_C_GREEN:-}已启用${DM_C_RESET:-}"
            v4=$(awk '$1 ~ /^25(\/tcp|\/udp)?$/ && $0 !~ /\(v6\)/ {print}' <<< "$output")
            v6=$(awk '$1 ~ /^25(\/tcp|\/udp)?$/ && $0 ~ /\(v6\)/ {print}' <<< "$output")
        else
            ufw_disp="${DM_C_YELLOW:-}已关闭${DM_C_RESET:-}"
        fi
    else
        ufw_disp="${DM_C_DIM:-}未知${DM_C_RESET:-}"
    fi
    if dm_service_active nftables.service; then nft_disp="${DM_C_GREEN:-}运行${DM_C_RESET:-}"
    else nft_disp="${DM_C_DIM:-}未运行${DM_C_RESET:-}"; fi
    f2b_disp=$(dm_menu_f2b_summary)
    dm_ui_kv '防火墙' "UFW ${ufw_disp}${sep}nftables ${nft_disp}${sep}Fail2Ban ${f2b_disp}"
    if [[ -n ${v4:-} || -n ${v6:-} ]]; then
        dm_ui_kv 'UFW 25 端口' "IPv4: ${v4//$'\n'/; }${sep}IPv6: ${v6//$'\n'/; }"
    fi
}

dm_detect_bbr_and_swap_state() {
    local cc qdisc swap= listing managed cc_disp bbr_disp
    local DM_BBR_VALID DM_BBR_READONLY DM_BBR_SOURCE DM_BBR_HAS_USER=no
    local -a DM_BBR_EDIT
    cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null) || cc='未知'
    qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null) || qdisc='未知'
    if [[ $cc == bbr && $qdisc == fq ]]; then
        cc_disp="拥塞控制 ${DM_C_GREEN:-}${cc}${DM_C_RESET:-}  ${DM_C_DIM:-}·${DM_C_RESET:-}  默认队列 ${DM_C_GREEN:-}${qdisc}${DM_C_RESET:-}"
    else
        cc_disp="拥塞控制 ${cc}  ${DM_C_DIM:-}·${DM_C_RESET:-}  默认队列 ${qdisc}"
    fi
    dm_ui_kv '内核网络' "$cc_disp"
    managed=$(dm_bbr_file) && listing=$(dm_bbr_scan_configs) || return 1
    if [[ -n $listing ]]; then
        if [[ ${DM_UI_TTY:-no} == yes ]]; then
            dm_bbr_review "$listing" "$managed" >/dev/null || return 1
        else
            dm_bbr_review "$listing" "$managed" || return 1
        fi
        if [[ $DM_BBR_VALID == yes ]]; then
            bbr_disp="${DM_C_GREEN:-}已规范${DM_C_RESET:-} ${DM_C_DIM:-}(${DM_BBR_SOURCE:-$managed})${DM_C_RESET:-}"
        elif [[ $DM_BBR_HAS_USER != yes ]]; then
            bbr_disp="${DM_C_DIM:-}未配置${DM_C_RESET:-}"
        else
            bbr_disp="${DM_C_YELLOW:-}未规范（存在重复或冲突项，建议进入系统维护规范）${DM_C_RESET:-}"
            dm_warn 'BBR 持久化未规范，应保留唯一一组 fq + bbr。'
        fi
    else
        bbr_disp="${DM_C_DIM:-}未配置${DM_C_RESET:-}"
    fi
    dm_ui_kv 'BBR 持久项' "$bbr_disp"
    if [[ ${DM_DEBIAN_VERSION:-} == 13 && $cc == bbr ]]; then
        if ! grep -Eq $'/sysctl\\.d/[^\t]+\t[0-9]+\tnet\\.ipv4\\.tcp_congestion_control\t' <<< "$listing"; then
            dm_warn '运行态为 BBR，未发现 sysctl.d 中的拥塞控制设置。'
        fi
    fi
    if [[ -r ${DM_ROOT:-}/proc/swaps ]]; then
        swap=$(awk 'NR>1 {printf "%s%s %.0f MiB (已用 %.0f MiB)", sep, $1, $3/1024, $4/1024; sep="，"}' "${DM_ROOT:-}/proc/swaps") || return 1
    fi
    if [[ -n $swap ]]; then dm_ui_kv 'Swap' "$swap"
    else dm_ui_kv 'Swap' "${DM_C_DIM:-}未配置${DM_C_RESET:-}"; fi
}

dm_detect_external_services() {
    local prefs config wg= forwarding=0 fwd_disp
    local -a items=() docker_networks=()
    if dm_service_active tailscaled.service || [[ -e ${DM_ROOT:-}/sys/class/net/tailscale0 ]]; then
        local ts='Tailscale 运行'
        if command -v jq >/dev/null && prefs=$(timeout 4 tailscale debug prefs 2>/dev/null); then
            ts=$(jq -r '"Tailscale 运行 (" + (((.ExitNodeIP // "") + " " + ((.AdvertiseRoutes // []) | join(","))) | gsub("^ +| +$";"")) + ")"' <<< "$prefs" 2>/dev/null) || ts='Tailscale 运行'
            ts=${ts% ()}
        fi
        items+=("${DM_C_GREEN:-}${ts}${DM_C_RESET:-}")
    fi
    if dm_service_active docker.service || [[ -S ${DM_ROOT:-}/run/docker.sock ]]; then
        local dk='Docker 运行'
        if config=$(timeout 4 docker network ls -q 2>/dev/null) && [[ -n $config ]]; then
            mapfile -t docker_networks <<< "$config"
            if config=$(timeout 4 docker network inspect --format '{{.EnableIPv6}}' "${docker_networks[@]}" 2>/dev/null) &&
                grep -Fxq true <<< "$config"; then
                dk='Docker 运行 (含 IPv6 网络)'
            fi
        fi
        items+=("${DM_C_GREEN:-}${dk}${DM_C_RESET:-}")
    elif [[ -x ${DM_ROOT:-}/usr/bin/docker ]]; then
        items+=("${DM_C_DIM:-}Docker 已安装${DM_C_RESET:-}")
    fi
    if wg=$(wg show interfaces 2>/dev/null) && [[ -n $wg ]]; then
        items+=("${DM_C_GREEN:-}WireGuard (${wg//$'\n'/, })${DM_C_RESET:-}")
    fi
    if dm_dnsproxy_listener; then
        items+=("${DM_C_YELLOW:-}dnsproxy 监听 53${DM_C_RESET:-}")
    elif pgrep -x dnsproxy >/dev/null 2>&1; then
        items+=("${DM_C_YELLOW:-}dnsproxy 运行中${DM_C_RESET:-}")
    fi
    if [[ -r ${DM_ROOT:-}/proc/sys/net/ipv6/conf/all/forwarding ]]; then
        forwarding=$(<"${DM_ROOT:-}/proc/sys/net/ipv6/conf/all/forwarding")
    fi
    if [[ $forwarding == 1 ]]; then fwd_disp="${DM_C_YELLOW:-}IPv6 转发开启${DM_C_RESET:-}"
    else fwd_disp="${DM_C_DIM:-}IPv6 转发关闭${DM_C_RESET:-}"; fi
    if (( ${#items[@]} > 0 )); then
        local joined= entry
        for entry in "${items[@]}"; do joined+="${joined:+  ${DM_C_DIM:-}|${DM_C_RESET:-}  }${entry}"; done
        dm_ui_kv '外部组件' "${joined}  ${DM_C_DIM:-}·${DM_C_RESET:-}  ${fwd_disp}"
    else
        dm_ui_kv '外部组件' "${DM_C_DIM:-}无第三方网络/容器组件${DM_C_RESET:-}  ${DM_C_DIM:-}·${DM_C_RESET:-}  ${fwd_disp}"
    fi
}

dm_show_status_overview() {
    local maint_disp a4_local dns_disp v4_disp
    local DM_DNS_MODE DM_DNS_FILE DM_DNS_REASON DM_DNS_FORCE_TCP
    dm_require_supported_debian || return 1
    case $DM_DEBIAN_VERSION in
        11) maint_disp="${DM_C_YELLOW:-}Debian 官方 LTS 已结束${DM_C_RESET:-}" ;;
        12) maint_disp="${DM_C_GREEN:-}Debian LTS 维护期${DM_C_RESET:-}" ;;
        13) maint_disp="${DM_C_GREEN:-}Debian 常规安全维护期${DM_C_RESET:-}" ;;
    esac
    dm_probe_public_ips
    local DM_PUBLIC_IPV6_PREPROBED=yes
    a4_local=$(dm_global_addrs 4 2>/dev/null) || a4_local=
    dns_disp=$(dm_current_dns_summary)
    if [[ -z $dns_disp ]]; then dns_disp="${DM_C_DIM:-}未配置${DM_C_RESET:-}"; fi

    dm_ui_section '系统与软件源'
    dm_ui_kv '系统版本' "Debian ${DM_DEBIAN_VERSION} (${DM_DEBIAN_CODENAME})  ${DM_C_DIM:-}·${DM_C_RESET:-}  内核 $(uname -r)"
    dm_ui_kv '维护状态' "$maint_disp"
    dm_detect_apt_state || dm_warn '无法读取 APT 源文件或索引状态。'

    dm_ui_section '网络与 IPv6'
    dm_detect_default_ifaces || dm_warn '无法读取默认路由或网卡。'
    v4_disp=$(dm_format_ip_display "${DM_PUBLIC_IPV4:-}" "$a4_local" "${DM_IFACES_IPV4:-}")
    dm_ui_kv 'IPv4 地址' "$v4_disp"
    dm_ui_kv '当前 DNS' "$dns_disp"
    dm_resolv_use_vc_inspect
    dm_ui_kv 'DNS 策略' "强制 TCP：$(dm_dns_force_tcp_label)"
    dm_detect_net_manager || dm_warn '无法识别网络管理器。'
    dm_detect_ipv6_state

    dm_ui_section 'SSH 与防火墙'
    dm_detect_ssh_state
    dm_detect_firewall_and_f2b_state

    dm_ui_section '内核与组件'
    dm_detect_bbr_and_swap_state || dm_warn '无法读取全部内核持久配置。'
    dm_detect_external_services
}

dm_dns_query() {
    local type=$1 host=${2:-deb.debian.org} output
    local DM_DNS_MODE DM_DNS_FILE DM_DNS_REASON DM_DNS_FORCE_TCP
    local -a transport=()
    DM_DNS_QUERY_METHOD=
    dm_resolv_use_vc_inspect
    if [[ $DM_DNS_MODE == systemd-resolved ]] && command -v resolvectl >/dev/null && dm_service_active systemd-resolved.service; then
        DM_DNS_QUERY_METHOD=resolvectl
        timeout 5 resolvectl query --type="$type" "$host"
    elif command -v dig >/dev/null; then
        DM_DNS_QUERY_METHOD=dig
        if [[ $DM_DNS_FORCE_TCP == on ]]; then transport=(+tcp); DM_DNS_QUERY_METHOD='dig +tcp'; fi
        output=$(dig -r "${transport[@]}" +time=3 +tries=1 +noall +answer "$host" "$type") || return 1
        awk -v type="$type" '$4==type {print $5; found=1} END {exit !found}' <<< "$output"
    else
        [[ $DM_DNS_MODE != systemd-resolved ]] && command -v getent >/dev/null || return 1
        DM_DNS_QUERY_METHOD=getent
        if [[ $DM_DNS_FORCE_TCP == on ]]; then DM_DNS_QUERY_METHOD='getent (use-vc)'; fi
        if [[ $type == A ]]; then
            env -u RES_OPTIONS timeout 5 getent -s hosts:dns ahostsv4 "$host"
        else
            # ahostsv6 也可能返回映射的 IPv4 地址，不能据此确认 AAAA。
            local ipv6_answer='$1 ~ /:/ && tolower($1) !~ /^::ffff:/ {print $1; found=1} END {exit !found}'
            if output=$(env -u RES_OPTIONS timeout 5 getent -s hosts:dns ahostsv6 "$host") && awk "$ipv6_answer" <<< "$output"; then
                return 0
            fi
            output=$(env -u RES_OPTIONS timeout 5 getent -s hosts:dns hosts "$host") || return 1
            awk "$ipv6_answer" <<< "$output"
        fi
    fi
}

dm_tcp_probe_address() {
    timeout 2 bash --noprofile --norc -c 'exec 3<>"/dev/tcp/$1/443"' bash "$1" 2>/dev/null
}

dm_tcp_probe() {
    local family=$1 address
    local -a addresses
    DM_TCP_PROBE_TARGET=
    case $family in
        4) addresses=(1.1.1.1 9.9.9.9 223.5.5.5) ;;
        6) addresses=(2606:4700:4700::1111 2620:fe::fe 2400:3200::1) ;;
        *) return 1 ;;
    esac
    if command -v curl >/dev/null &&
        timeout 4 curl -q --noproxy '*' "-$family" --connect-timeout 3 --max-time 4 -sI -o /dev/null https://deb.debian.org 2>/dev/null; then
        DM_TCP_PROBE_TARGET='deb.debian.org:443'
        return 0
    fi
    for address in "${addresses[@]}"; do
        if dm_tcp_probe_address "$address"; then
            if [[ $address == *:* ]]; then DM_TCP_PROBE_TARGET="[${address}]:443"
            else DM_TCP_PROBE_TARGET="${address}:443"; fi
            return 0
        fi
        DM_TCP_PROBE_TARGET+="${DM_TCP_PROBE_TARGET:+ / }$address"
    done
    return 1
}

dm_diagnose_network() {
    local a4 a6 r4 r6 tcp4='跳过' tcp6='跳过' dns4='失败' dns6='失败' diagnosis dns_cur
    local target4= target6= method4 method6 DM_TCP_PROBE_TARGET= DM_DNS_QUERY_METHOD=
    local DM_DNS_MODE DM_DNS_FILE DM_DNS_REASON DM_DNS_FORCE_TCP
    a4=$(dm_global_addrs 4) && a6=$(dm_global_addrs 6) && r4=$(dm_default_ifaces 4) && r6=$(dm_default_ifaces 6) ||
        { dm_err '地址或路由探测失败。'; return 1; }
    dm_probe_public_ips "$r4" "$r6"
    if [[ -n $a4 && -n $r4 ]]; then
        if dm_tcp_probe 4; then tcp4='通过'; else tcp4='失败'; fi
        target4=$DM_TCP_PROBE_TARGET
    fi
    if [[ -n $a6 && -n $r6 ]]; then
        if dm_tcp_probe 6; then tcp6='通过'; else tcp6='失败'; fi
        target6=$DM_TCP_PROBE_TARGET
    fi
    if dm_dns_query A >/dev/null 2>&1; then dns4='通过'; fi
    method4=${DM_DNS_QUERY_METHOD:-无可用验证工具}
    if dm_dns_query AAAA >/dev/null 2>&1; then dns6='通过'; fi
    method6=${DM_DNS_QUERY_METHOD:-无可用验证工具}
    case "$tcp4/$tcp6" in
        通过/通过) diagnosis='正常双栈' ;;
        通过/跳过) diagnosis='IPv4-only' ;;
        跳过/通过) diagnosis='IPv6-only（可含 DNS64/NAT64）' ;;
        通过/失败) diagnosis='疑似双栈 IPv6 黑洞（有地址和路由，探测目标的 TCP 不通）' ;;
        失败/通过) diagnosis='IPv6 可用，IPv4 TCP 探测失败' ;;
        *) diagnosis='外部 TCP 未验证连通，请按地址、路由和 DNS 逐层排查' ;;
    esac
    local sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}" tcp4_d tcp6_d dns4_d dns6_d diag_d v4_addr_d v6_addr_d
    local r4_d=${r4//$'\n'/, } r6_d=${r6//$'\n'/, }
    v4_addr_d=$(dm_format_ip_display "${DM_PUBLIC_IPV4:-}" "$a4" "$r4")
    v6_addr_d=$(dm_format_ip_display "${DM_PUBLIC_IPV6:-}" "$a6" "$r6")
    dns_cur=$(dm_current_dns_summary)
    case $tcp4 in 通过) tcp4_d="${DM_C_GREEN:-}通过${DM_C_RESET:-}" ;; 失败) tcp4_d="${DM_C_RED:-}失败${DM_C_RESET:-}" ;; *) tcp4_d="${DM_C_DIM:-}${tcp4}${DM_C_RESET:-}" ;; esac
    case $tcp6 in 通过) tcp6_d="${DM_C_GREEN:-}通过${DM_C_RESET:-}" ;; 失败) tcp6_d="${DM_C_RED:-}失败${DM_C_RESET:-}" ;; *) tcp6_d="${DM_C_DIM:-}${tcp6}${DM_C_RESET:-}" ;; esac
    case $dns4 in 通过) dns4_d="${DM_C_GREEN:-}通过${DM_C_RESET:-}" ;; *) dns4_d="${DM_C_RED:-}${dns4}${DM_C_RESET:-}" ;; esac
    case $dns6 in 通过) dns6_d="${DM_C_GREEN:-}通过${DM_C_RESET:-}" ;; *) dns6_d="${DM_C_DIM:-}${dns6}${DM_C_RESET:-}" ;; esac
    case "$tcp4/$tcp6" in
        通过/通过|通过/跳过|跳过/通过) diag_d="${DM_C_GREEN:-}${DM_C_BOLD:-}${diagnosis}${DM_C_RESET:-}" ;;
        通过/失败|失败/通过) diag_d="${DM_C_YELLOW:-}${DM_C_BOLD:-}${diagnosis}${DM_C_RESET:-}" ;;
        *) diag_d="${DM_C_RED:-}${DM_C_BOLD:-}${diagnosis}${DM_C_RESET:-}" ;;
    esac
    dm_ui_section '连通性探测结果'
    dm_resolv_use_vc_inspect
    dm_ui_kv 'IPv4' "${v4_addr_d}${sep}路由 ${r4_d:-无}${sep}TCP/443 ${tcp4_d}${target4:+ ($target4)}"
    dm_ui_kv 'IPv6' "${v6_addr_d}${sep}路由 ${r6_d:-无}${sep}TCP/443 ${tcp6_d}${target6:+ ($target6)}"
    dm_ui_kv 'DNS 解析' "强制 TCP：$(dm_dns_force_tcp_label)${sep}A ${dns4_d} (${method4})${sep}AAAA ${dns6_d} (${method6})${dns_cur:+${sep}服务器 ${dns_cur}}"
    dm_ui_kv '诊断结论' "$diag_d"
}

# 模块 20_apt_pkg
# Debian APT：镜像生成与回滚、索引刷新、基础工具和 Python 环境。

dm_apt_generate_sources_content() {
    local version=$1 codename=$2 main=$3 security=$4 backports=${5:-off} format=${6:-}
    local components='main contrib non-free' keyring=/usr/share/keyrings/debian-archive-keyring.gpg suite
    local -a suites=("$codename" "$codename-updates")
    case "$version/$codename" in
        11/bullseye)
            format=${format:-list}
            if [[ $backports == on ]]; then
                dm_warn 'bullseye-backports 已从常规镜像下线，已跳过该套件。'
                backports=off
            fi ;;
        12/bookworm|13/trixie) components+=' non-free-firmware'; format=${format:-deb822} ;;
        *) dm_err 'Debian 版本与代号不匹配。'; return 1 ;;
    esac
    [[ $main =~ ^https?://[a-zA-Z0-9][a-zA-Z0-9./:_-]*$ &&
        $security =~ ^https?://[a-zA-Z0-9][a-zA-Z0-9./:_-]*$ ]] ||
        { dm_err '镜像地址必须是有效的 HTTP 或 HTTPS 仓库地址。'; return 1; }
    case $backports in on) suites+=("$codename-backports") ;; off) ;; *) return 1 ;; esac
    [[ $format == list || $format == deb822 ]] || { dm_err '源格式须为 list 或 deb822。'; return 1; }
    printf '# 由 Debian Manager 管理。\n'
    case $format in
        list)
            for suite in "${suites[@]}"; do
                printf 'deb [signed-by=%s] %s %s %s\n' "$keyring" "$main" "$suite" "$components"
            done
            printf 'deb [signed-by=%s] %s %s-security %s\n' "$keyring" "$security" "$codename" "$components" ;;
        deb822)
            printf 'Types: deb\nURIs: %s\nSuites: %s\nComponents: %s\nSigned-By: %s\n\n' "$main" "${suites[*]}" "$components" "$keyring"
            printf 'Types: deb\nURIs: %s\nSuites: %s-security\nComponents: %s\nSigned-By: %s\n' "$security" "$codename" "$components" "$keyring" ;;
    esac
}

dm_apt_update() {
    DM_APT_UPDATED=no
    apt-get -o APT::Update::Error-Mode=any update || return 1
    DM_APT_UPDATED=yes
}

dm_apt_ensure_updated() {
    if [[ ${DM_APT_UPDATED:-no} != yes ]]; then dm_apt_update || return 1; fi
}

dm_apt_write_sources() {
    local version=$1 list=$2 deb822=$3 content=$4
    if [[ $version == 11 ]]; then
        dm_atomic_write "$list" "$content" || return 1
        if [[ -e $deb822 || -L $deb822 ]]; then
            printf '# Debian 主源见 ../sources.list。\n' | dm_atomic_write "$deb822" || return 1
        fi
    else
        mkdir -p -- "${deb822%/*}" && dm_atomic_write "$deb822" "$content" || return 1
        printf '# Debian 主源见 sources.list.d/debian.sources。\n' | dm_atomic_write "$list" || return 1
    fi
}

dm_apt_apply_mirror_locked() {
    local host=$1 backports=$2 main security list deb822 id content format=deb822 backports_label=关闭
    case $host in
        deb.debian.org|cdn-aws.deb.debian.org|mirrors.ustc.edu.cn|mirrors.tuna.tsinghua.edu.cn|mirrors.aliyun.com|mirrors.tencent.com) ;;
        *) dm_err "不在内置镜像列表中：$host"; return 1 ;;
    esac
    [[ $backports == on || $backports == off ]] || return 1
    [[ -r ${DM_ROOT:-}/usr/share/keyrings/debian-archive-keyring.gpg ]] ||
        { dm_err '未找到 Debian 官方归档签名密钥。'; return 1; }
    main="https://$host/debian" security="https://$host/debian-security"
    if [[ $host == cdn-aws.deb.debian.org ]]; then security=https://deb.debian.org/debian-security; fi
    [[ -f ${DM_ROOT:-}/etc/ssl/certs/ca-certificates.crt && -s ${DM_ROOT:-}/etc/ssl/certs/ca-certificates.crt ]] ||
        { dm_err '缺少 HTTPS CA 证书。请先使用当前可用源安装 ca-certificates，再切换镜像。'; return 1; }
    list="${DM_ROOT:-}/etc/apt/sources.list" deb822="${DM_ROOT:-}/etc/apt/sources.list.d/debian.sources"
    content=$(dm_apt_generate_sources_content "$DM_DEBIAN_VERSION" "$DM_DEBIAN_CODENAME" "$main" "$security" "$backports") || return 1
    dm_tx_begin 'APT 换源' "$list" "$deb822" || return 1
    id=$DM_TX_ID
    if ! dm_apt_write_sources "$DM_DEBIAN_VERSION" "$list" "$deb822" <(printf '%s\n' "$content") ||
        ! dm_apt_update || ! dm_tx_commit "$id"; then
        DM_APT_UPDATED=no
        dm_err 'APT 换源未通过，正在恢复原软件源。'
        dm_tx_fail "$id"
        return 1
    fi
    if [[ $DM_DEBIAN_VERSION == 11 ]]; then format=sources.list
    elif [[ $backports == on ]]; then backports_label=开启; fi
    dm_ui_section 'APT 换源结果'
    dm_ui_kv '当前镜像' "$host"
    dm_ui_kv '源格式' "$format"
    dm_ui_kv 'Backports' "$backports_label"
    dm_ui_kv '备份事务' "$id"
    dm_ok '镜像已生效，索引刷新成功。'
}

dm_apt_current_host() {
    local apt_f
    local -a apt_files=()
    for apt_f in "${DM_ROOT:-}/etc/apt/sources.list.d/debian.sources" "${DM_ROOT:-}/etc/apt/sources.list" "${DM_ROOT:-}"/etc/apt/sources.list.d/*.sources "${DM_ROOT:-}"/etc/apt/sources.list.d/*.list; do
        [[ -r $apt_f ]] && apt_files+=("$apt_f")
    done
    (( ${#apt_files[@]} > 0 )) || return 1
    awk '
        /^[[:space:]]*(deb|URIs:)/ {
            for (i=1; i<=NF; i++) if ($i ~ /^https?:\/\//) {
                u=$i; sub(/^https?:\/\//, "", u); sub(/\/.*/, "", u); print u; exit
            }
        }' "${apt_files[@]}" 2>/dev/null
}

# 省略镜像名时进入选择界面，也可由其他入口直接传镜像域名和 on/off。
dm_apt_apply_mirror() {
    local host=${1:-} backports=${2:-off} choice cur_host rec=1 exit_label='返回'
    local tag1= tag3=
    dm_require_root && dm_require_supported_debian || return 1
    if [[ -z $host ]]; then
        dm_probe_ip_geo
        if [[ ${DM_GEO_COUNTRY:-} == CN ]]; then rec=3; tag3=' (推荐)'
        else rec=1; tag1=' (推荐)'; fi
        if [[ ${DM_IN_WIZARD:-no} == yes ]]; then exit_label='跳过此步'; fi
        cur_host=$(dm_apt_current_host 2>/dev/null) || cur_host=
        dm_ui_banner '选择 APT 镜像' 'Debian Manager'
        dm_ui_status_strip "镜像: ${cur_host:-${DM_C_DIM:-}未配置${DM_C_RESET:-}}  ${DM_C_DIM:-}|${DM_C_RESET:-}  Debian ${DM_DEBIAN_VERSION} (${DM_DEBIAN_CODENAME})${DM_GEO_COUNTRY:+  ${DM_C_DIM:-}|${DM_C_RESET:-}  地区 ${DM_GEO_COUNTRY}}"
        printf '\n'
        dm_ui_item 1 '海外 · Debian 官方 CDN' "deb.debian.org${tag1}"
        dm_ui_item 2 '海外 · Debian AWS CDN' 'cdn-aws.deb.debian.org'
        dm_ui_item 3 '国内 · 中科大' "mirrors.ustc.edu.cn${tag3}"
        dm_ui_item 4 '国内 · 清华' 'mirrors.tuna.tsinghua.edu.cn'
        dm_ui_item 5 '国内 · 阿里云' 'mirrors.aliyun.com'
        dm_ui_item 6 '国内 · 腾讯云' 'mirrors.tencent.com'
        dm_ui_exit_item "$exit_label"
        dm_ui_select choice '0-6' "$rec" || { dm_ui_cancel "$?"; return; }
        case $choice in
            1) host=deb.debian.org ;; 2) host=cdn-aws.deb.debian.org ;;
            3) host=mirrors.ustc.edu.cn ;; 4) host=mirrors.tuna.tsinghua.edu.cn ;;
            5) host=mirrors.aliyun.com ;; 6) host=mirrors.tencent.com ;;
            0) dm_ui_cancel; return ;;
        esac
        dm_warn '将替换 sources.list 和 Debian 主源文件。其他独立源文件继续生效。'
        dm_confirm "切换到 $host 并刷新索引？" || { dm_ui_cancel; return; }
    fi
    dm_with_lock dm_apt_apply_mirror_locked "$host" "$backports"
}

dm_apt_force_file() { printf '%s/etc/apt/apt.conf.d/99-debian-mgr-ipv4.conf\n' "${DM_ROOT:-}"; }

dm_apt_write_force_ipv4() {
    local state=$1 file expected existing
    file=$(dm_apt_force_file)
    expected=$'# 由 Debian Manager 管理。\nAcquire::ForceIPv4 "true";'
    if [[ -e $file || -L $file ]]; then
        if [[ ! -f $file || -L $file ]]; then dm_err "受管文件路径已被其他配置占用：$file"; return 1; fi
        existing=$(<"$file")
        [[ $existing == "$expected" ]] || { dm_err "受管文件路径已有管理员配置：$file"; return 1; }
    fi
    case $state in
        on) mkdir -p -- "${file%/*}" && printf '%s\n' "$expected" | dm_atomic_write "$file" || return 1 ;;
        off) rm -f -- "$file" || return 1 ;;
        *) return 1 ;;
    esac
}

dm_apt_force_ipv4_locked() {
    local id file managed_state=已移除 effective= expected=关闭 state_ok=yes
    file=$(dm_apt_force_file)
    dm_tx_begin 'APT IPv4 传输策略' "$file" || return 1
    id=$DM_TX_ID
    if ! dm_apt_write_force_ipv4 "$1" || ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    if [[ $1 == on ]]; then managed_state=已写入; expected=开启; fi
    if ! effective=$(dm_apt_force_ipv4_state); then state_ok=no; effective='读取失败'; fi
    dm_ui_section 'APT IPv4 策略结果'
    dm_ui_kv '受管配置' "$managed_state"
    dm_ui_kv 'APT 生效值' "$effective"
    dm_ui_kv '配置文件' "$file"
    dm_ui_kv '备份事务' "$id"
    if [[ $state_ok != yes ]]; then
        dm_warn '受管配置已更新，但未能读取 APT 生效值，请检查 APT 配置。'
    elif [[ $effective != "$expected" ]]; then
        dm_warn "受管配置已更新，但其他 APT 配置使 ForceIPv4 仍为「$effective」，请核对 /etc/apt/apt.conf.d/。"
    else
        dm_ok 'APT IPv4 传输策略已更新。'
    fi
}

dm_apt_set_force_ipv4() {
    [[ ${1:-} == on || ${1:-} == off ]] || return 1
    dm_require_root && dm_require_supported_debian || return 1
    # 同一锁内已有事务时，将更改并入调用方的快照。
    if [[ -n ${DM_LOCK_FD:-} && -n ${DM_TX_DIR:-} && -r $DM_TX_DIR/status && $(<"$DM_TX_DIR/status") == pending ]]; then
        dm_tx_add_file "$(dm_apt_force_file)" && dm_apt_write_force_ipv4 "$1"
    else
        dm_with_lock dm_apt_force_ipv4_locked "$1"
    fi
}

dm_pkg_install_missing_locked() {
    local package state confirm_install=no
    local -a missing=()
    if [[ ${1:-} == --confirm ]]; then confirm_install=yes; shift; fi
    dm_tx_no_pending || return 1
    for package in "$@"; do
        [[ $package =~ ^[a-z0-9][a-z0-9+.-]+(:[a-z0-9-]+)?$ ]] || { dm_err "包名无效：$package"; return 1; }
        if state=$(dpkg-query -W -f='${Status}' "$package" 2>/dev/null) && [[ $state == *' ok installed' ]]; then continue; fi
        missing+=("$package")
    done
    if (( ${#missing[@]} == 0 )); then
        dm_ui_section '软件包安装结果'
        dm_ui_kv '本次安装' '0 个'
        dm_ok '所选工具均已安装，无需重复操作。'
        return 0
    fi
    dm_log "待安装软件包：${missing[*]}。"
    if [[ $confirm_install == yes ]]; then
        dm_ui_flush_input
        dm_confirm '安装这些基础工具？' || { dm_ui_cancel; return; }
    fi
    dm_apt_ensure_updated || { dm_err '软件包索引刷新失败。'; return 1; }
    local -a apt_opts=()
    local apt_conf= apt_rc=0
    if [[ " ${missing[*]} " == *' iperf3 '* ]]; then
        printf 'iperf3 iperf3/start_daemon boolean false\n' | debconf-set-selections || return 1
        # Debian 12 的 iperf3.config 在 dpkg-preconfigure 阶段会误调 deb-systemd-helper / systemctl stop；
        # DPkg::Pre-Install-Pkgs 在 70debconf 中为列表项，-o 无法清空，须经 -c 传入 #clear 指令。
        apt_conf=$(mktemp) || return 1
        if ! printf '#clear DPkg::Pre-Install-Pkgs;\n' > "$apt_conf"; then
            rm -f -- "$apt_conf"
            return 1
        fi
        apt_opts=(-c "$apt_conf")
    fi
    apt-get "${apt_opts[@]}" -y install -- "${missing[@]}" || apt_rc=$?
    if [[ -n $apt_conf ]] && ! rm -f -- "$apt_conf"; then
        dm_warn "临时 APT 配置文件未能删除：$apt_conf"
    fi
    if (( apt_rc != 0 )); then
        dm_err "安装命令失败，涉及软件包：${missing[*]}。"
        return 1
    fi
    dm_net_cache_invalidate
    dm_ui_section '软件包安装结果'
    dm_ui_kv '本次安装' "${#missing[@]} 个"
    dm_ui_kv '已安装包' "${missing[*]}"
    dm_ok '所选软件包已安装。'
}

dm_pkg_install_missing() {
    dm_require_root && dm_require_supported_debian || return 1
    dm_with_lock dm_pkg_install_missing_locked "$@"
}

dm_install_base_tools() {
    local -a options=()
    if [[ ${DM_UI_CANCELLED:-} == no ]] || dm_is_interactive; then options=(--confirm); fi
    dm_pkg_install_missing "${options[@]}" sudo curl wget unzip bind9-dnsutils tree net-tools cron jq nano htop ca-certificates iperf3
}

dm_install_python_env() {
    local directory creator answer=0
    local -a packages=(python3 python3-pip python3-venv python-is-python3)
    dm_require_root && dm_detect_os || return 1
    if [[ $DM_DEBIAN_VERSION != 11 ]]; then
        dm_log 'Debian 12/13 使用 PEP 668 管理系统 Python。请在虚拟环境中用 pip 安装项目依赖。'
    fi
    if dm_is_interactive; then
        dm_confirm '同时安装编译扩展所需的 python3-dev 和 build-essential？' || answer=$?
        case $answer in
            0) packages+=(python3-dev build-essential) ;;
            1) ;;
            *) dm_ui_cancel; return ;;
        esac
    fi
    dm_pkg_install_missing "${packages[@]}" || return 1
    dm_ui_flush_input
    if ! dm_is_interactive || ! dm_confirm '现在创建一个独立虚拟环境？'; then return 0; fi
    dm_prompt directory '输入尚不存在的虚拟环境绝对路径（留空取消）：' || return 1
    [[ -n $directory ]] || return 0
    [[ $directory == /* && ! -e $directory && ! -L $directory && -d ${directory%/*} ]] ||
        { dm_err '路径须为尚不存在的绝对路径，且上级目录须已存在。'; return 1; }
    creator=${SUDO_USER:-root}
    if [[ $creator == root ]]; then
        dm_run_quiet python3 -m venv -- "$directory" || return 1
    else
        dm_run_quiet runuser -u "$creator" -- python3 -m venv -- "$directory" || return 1
    fi
    dm_ui_section 'Python 虚拟环境结果'
    dm_ui_kv '环境路径' "$directory"
    dm_ui_kv '激活命令' "source $(printf '%q' "$directory/bin/activate")"
    dm_ok 'Python 虚拟环境已创建。'
}

dm_apt_cleanup_locked() {
    dm_tx_no_pending || return 1
    dm_ui_section '待移除软件包预览'
    apt-get --simulate autoremove || return 1
    dm_ui_flush_input
    dm_confirm '按预览移除不再需要的依赖包？' || { dm_ui_cancel; return; }
    apt-get -y autoremove || return 1
    dm_ui_section 'APT 清理结果'
    dm_ui_kv '清理项目' '不再需要的依赖包'
    dm_ok '已完成无用依赖包清理。'
}

dm_apt_cleanup() {
    dm_require_root && dm_require_supported_debian && dm_with_lock dm_apt_cleanup_locked
}

# 模块 30_ipv6_net
# IPv6 总开关：SSH 保活、接口和网络管理器联动，以及 DNS 和地址优先级。

dm_sysctl_iface_key() {
    if [[ $1 != default ]]; then dm_iface_valid "$1" || { dm_err "不支持的网络接口名：$1"; return 1; }; fi
    printf 'net.ipv6.conf.%s\n' "${1//./\/}"
}

dm_ipv4_literal() {
    local literal=$1 octet
    local -a octets
    [[ $literal =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    IFS=. read -r -a octets <<< "$literal"
    for octet in "${octets[@]}"; do (( 10#$octet <= 255 )) || return 1; done
}

dm_address_family() {
    local address=${1,,} left right hextet mapped_prefix= i
    local -a groups=() left_groups=() right_groups=()
    if dm_ipv4_literal "$address"; then printf '4\n'; return; fi
    if [[ $address == *%* ]]; then
        [[ ${address#*%} =~ ^[a-z0-9_.-]+$ ]] || return 1
        address=${address%%%*}
    fi
    [[ $address == *:* ]] || return 1
    if [[ $address == *.* ]]; then
        dm_ipv4_literal "${address##*:}" || return 1
        address=${address%:*}:0:0
    fi
    if [[ $address == *::* ]]; then
        left=${address%%::*} right=${address#*::}
        [[ $left != :* && $left != *: && $right != :* && $right != *: && $right != *::* ]] || return 1
        IFS=: read -r -a left_groups <<< "$left"
        IFS=: read -r -a right_groups <<< "$right"
        (( ${#left_groups[@]} + ${#right_groups[@]} < 8 )) || return 1
        groups=("${left_groups[@]}")
        for ((i=${#left_groups[@]}+${#right_groups[@]}; i<8; i++)); do groups+=(0); done
        groups+=("${right_groups[@]}")
    else
        [[ $address != :* && $address != *: ]] || return 1
        IFS=: read -r -a groups <<< "$address"
        (( ${#groups[@]} == 8 )) || return 1
    fi
    for hextet in "${groups[@]}"; do [[ $hextet =~ ^[0-9a-f]{1,4}$ ]] || return 1; done
    for ((i=0; i<6; i++)); do mapped_prefix+="$((16#${groups[i]})):"; done
    if [[ $mapped_prefix == 0:0:0:0:0:65535: ]]; then
        printf '4\n'
    else
        # 其他带点写法仍是 IPv6（例如嵌入 IPv4 的兼容地址）。
        printf '6\n'
    fi
}

dm_ssh_session_family() {
    local peer peer_port server server_port extra peer_family terminal pid=$$ key parent name
    if [[ -z ${SSH_CONNECTION:-} ]]; then
        terminal=$(tty 2>/dev/null) || terminal=$(readlink -- "${DM_ROOT:-}/proc/$$/fd/0" 2>/dev/null) || terminal=
        while [[ $pid =~ ^[0-9]+$ && $pid -gt 1 && -r ${DM_ROOT:-}/proc/$pid/status ]]; do
            name= parent=
            while read -r key extra _; do
                case $key in Name:) name=$extra ;; PPid:) parent=$extra; break ;; esac
            done < "${DM_ROOT:-}/proc/$pid/status" || break
            if [[ $name == sshd || $name == sshd-* ]]; then printf 'unknown-remote\n'; return; fi
            [[ $parent != "$pid" ]] || break
            pid=$parent
        done
        if [[ -n ${SSH_CLIENT:-}${SSH_TTY:-} || $terminal == /dev/pts/* ]]; then
            printf 'unknown-remote\n'
            return
        fi
        case $terminal in
            /dev/tty[0-9]*|/dev/ttyS*|/dev/hvc*|/dev/console|/dev/ttyAMA*) ;;
            *) if [[ -n ${SUDO_USER:-} || -t 0 || -t 2 ]]; then printf 'unknown-remote\n'; return; fi ;;
        esac
        printf 'local\n'
        return
    fi
    [[ $SSH_CONNECTION != *[$'\r\n']* ]] || return 1
    IFS=$' \t' read -r peer peer_port server server_port extra <<< "$SSH_CONNECTION"
    [[ -n $peer && -n $server && -z $extra ]] || return 1
    dm_parse_uint "$peer_port" 1 65535 >/dev/null && dm_parse_uint "$server_port" 1 65535 >/dev/null || return 1
    peer_family=$(dm_address_family "$peer") || return 1
    [[ $(dm_address_family "$server") == "$peer_family" ]] || return 1
    printf '%s\n' "$peer_family"
}

dm_ipv6_preflight() {
    local target=$1 ipv4 routes family settings listeners external bind address line configured4=no configured6=no
    DM_IPV6_HIGH_RISK=no
    dm_detect_net_manager || return 1
    if [[ $DM_NET_MANAGER == 多管理器 ]]; then
        dm_err '主要网卡由多个网络管理器接管，无法安全地只重载一个管理器。'
        return 1
    fi
    family=$(dm_ssh_session_family) || { dm_err '无法识别当前 SSH 会话的地址族。请从已验证的控制台或 SSH 会话重试。'; return 1; }
    DM_SSH_FAMILY=$family
    if [[ $target == off ]]; then
        ipv4=$(dm_global_addrs 4) && routes=$(dm_default_ifaces 4) || return 1
        [[ -n $ipv4 && -n $routes ]] || { dm_err '缺少可用 IPv4 全局地址或默认路由，关闭 IPv6 会失去网络连接。'; return 1; }
        if [[ $family == 6 || $family == unknown-remote ]]; then DM_IPV6_HIGH_RISK=yes; fi
        if [[ -r ${DM_ROOT:-}/etc/ssh/sshd_config ]]; then
            settings=$(dm_ssh_config) || { dm_err '无法读取 SSH 生效配置。'; return 1; }
            while read -r bind address; do
                [[ $bind == listenaddress ]] || continue
                address=${address%:*}
                address=${address#\[}
                address=${address%\]}
                case $(dm_address_family "$address") in 4) configured4=yes ;; 6) configured6=yes ;; esac
            done <<< "$settings"
            if [[ $configured4 == no && $configured6 == yes ]]; then
                DM_IPV6_HIGH_RISK=yes
                dm_warn 'SSH 配置只绑定了 IPv6。请核对当前监听和重启后可用的 IPv4 入口。'
            fi
        fi
        if [[ $family != local || $DM_IPV6_HIGH_RISK == yes ]]; then
            listeners=$(dm_ssh_list_listeners 4) || return 1
            if [[ -z $listeners && $family != 4 ]]; then
                dm_err '未发现 IPv4 SSH 监听。请先建立可用的 IPv4 SSH 入口。'
                return 1
            fi
        fi
    fi
    if [[ -r ${DM_ROOT:-}/etc/hosts ]] && ! awk '$1=="::1" {for(i=2;i<=NF && $i !~ /^#/;i++) if($i=="localhost") found=1} END {exit !found}' "${DM_ROOT:-}/etc/hosts"; then
        dm_warn '/etc/hosts 未将 localhost 映射到 ::1。请核对依赖此映射的服务。'
    fi
    if [[ $DM_NET_CLOUD_INIT == yes ]]; then dm_warn '检测到 cloud-init 网络配置，实例重新下发网络配置时可能覆盖本地设置。'; fi
    external=$(dm_detect_external_services) || return 1
    printf '%s\n' "$external"
    if [[ $target == off && ( $external == *'Tailscale 运行'* || $external == *'IPv6 转发 1'* ) ]]; then
        dm_warn '关闭 IPv6 会中断 Tailscale 或本机的 IPv6 出口与转发。'
    fi
    if [[ $target == off && $external == *'有 IPv6 网络'* ]]; then dm_warn 'Docker 的 IPv6 容器网络可能中断。'; fi
    if dm_dnsproxy_listener; then dm_warn 'dnsproxy 正在监听 53 端口，请核对其上游在目标地址族下可用。'; fi
}

dm_ipv6_sysctl_file() { printf '%s/etc/sysctl.d/99-debian-mgr-ipv6.conf\n' "${DM_ROOT:-}"; }

dm_ipv6_render_sysctl() {
    local target=$1 iface key disabled=0 forwarding ra all_forward=no
    shift
    if [[ $target == off ]]; then disabled=1; fi
    if [[ $(<"${DM_ROOT:-}/proc/sys/net/ipv6/conf/all/forwarding") == 1 ]]; then all_forward=yes; fi
    printf '# 由 Debian Manager 管理。\nnet.ipv6.conf.lo.disable_ipv6 = 0\n'
    for iface in default "$@"; do
        key=$(dm_sysctl_iface_key "$iface") || return 1
        printf '%s.disable_ipv6 = %s\n' "$key" "$disabled"
        if [[ $target == on ]]; then
            forwarding=$(<"${DM_ROOT:-}/proc/sys/net/ipv6/conf/$iface/forwarding")
            ra=1
            if [[ $forwarding == 1 || $all_forward == yes ]]; then
                ra=2
                dm_warn "$iface 已开启 IPv6 转发，使用 accept_ra=2 接收路由器通告。"
            fi
            printf '%s.autoconf = 1\n%s.accept_ra = %s\n' "$key" "$key" "$ra"
        fi
    done
}

dm_ipv6_snapshot_kernel() {
    local file=$1 settings=$2 iface path key option value
    shift 2
    (
        for iface in lo default "$@"; do
            key=$(dm_sysctl_iface_key "$iface") || return 1
            for option in disable_ipv6 autoconf accept_ra; do
                path="${DM_ROOT:-}/proc/sys/net/ipv6/conf/$iface/$option"
                [[ -r $path ]] || return 1
                value=$(<"$path")
                [[ $value =~ ^[0-9]+$ ]] || return 1
                printf '%s.%s = %s\n' "$key" "$option" "$value"
            done
        done
    ) > "$settings" || return 1
    ip -6 address save > "$DM_TX_DIR/ip6-addresses" && ip -6 route save table all > "$DM_TX_DIR/ip6-routes" || return 1
    dm_tx_add_file "$file"
}

dm_ipv6_restore_kernel() {
    local settings=$1 key equals value path result=0
    while read -r key equals value; do
        path=${key//./:}; path=${path//\//.}; path=${path//:/\/}
        # 接口可能由容器或 VPN 销毁，已不存在的接口无需重写 sysctl。
        [[ -r ${DM_ROOT:-}/proc/sys/$path ]] || continue
        sysctl -q -w "$key=$value" || result=1
    done < "$settings"
    return "$result"
}

dm_ipv6_restore_addresses() {
    local result=0 iface index current
    current=$(ip -o link show) || return 1
    while IFS=$'\t' read -r index iface; do
        if ! awk -F ': ' -v index_id="$index" -v iface="$iface" '
            $1==index_id {sub(/@.*/, "", $2); if ($2==iface) found=1} END {exit !found}' <<< "$current"; then
            dm_err "网卡 $iface 的内核编号已变化，无法安全恢复原 IPv6 地址和路由。"
            return 1
        fi
    done < "$DM_TX_DIR/ip-link-index.tsv"
    ip -6 address restore < "$DM_TX_DIR/ip6-addresses" || result=1
    ip -6 route restore < "$DM_TX_DIR/ip6-routes" || result=1
    return "$result"
}

dm_ipv6_verify_kernel() {
    local target=$1 iface expected=0 value loopback
    if [[ $target == off ]]; then expected=1; fi
    while IFS= read -r iface; do
        [[ -n $iface ]] || continue
        value=$(<"${DM_ROOT:-}/proc/sys/net/ipv6/conf/$iface/disable_ipv6")
        [[ $value == "$expected" ]] || { dm_err "$iface 的 IPv6 状态未达到预期。"; return 1; }
    done < <(printf 'default\n'; dm_ipv6_ifaces)
    loopback=$(ip -o -6 addr show dev lo) || return 1
    [[ $loopback == *' ::1/128 '* ]] || { dm_err '回环接口缺少 ::1/128。'; return 1; }
}

# 删除一段完整的受管配置。标记不成对时不覆盖原文件。
dm_remove_managed_block() {
    local file=$1 tag=$2
    if [[ ! -e $file && ! -L $file ]]; then return 0; fi
    awk -v begin="# BEGIN DEBIAN-MANAGER $tag" -v end="# END DEBIAN-MANAGER $tag" '
        $0==begin { if (inside || seen++) exit 1; inside=1; next }
        $0==end { if (!inside) exit 1; inside=0; next }
        !inside { print }
        END { if (inside) exit 1 }
    ' "$file"
}

dm_gai_write_preference() {
    local target=$1 file="${DM_ROOT:-}/etc/gai.conf" content
    [[ $target == on || $target == off ]] || return 1
    if [[ $target == off && ! -e $file && ! -L $file ]]; then return 0; fi
    content=$(dm_remove_managed_block "$file" 'IPV4 PRECEDENCE') || { dm_err "$file 的受管标记不完整。"; return 1; }
    if [[ $target == on && $content =~ (^|$'\n')[[:blank:]]*(label|precedence)[[:blank:]] ]]; then
        dm_err "$file 已有管理员 label 或 precedence 规则，请先整理这些规则。"
        return 1
    fi
    if [[ $target == off ]] && ! grep -qFx '# BEGIN DEBIAN-MANAGER IPV4 PRECEDENCE' "$file"; then return 0; fi
    {
        if [[ -n $content ]]; then printf '%s\n' "$content"; fi
        if [[ $target == on ]]; then
            cat <<'DM_GAI_TABLE'
# BEGIN DEBIAN-MANAGER IPV4 PRECEDENCE
# RFC 6724 第 10.3 节。
label ::1/128        0
label ::/0           1
label ::ffff:0:0/96  4
label 2002::/16      2
label 2001::/32      5
label fc00::/7      13
label ::/96          3
label fec0::/10     11
label 3ffe::/16     12
precedence ::1/128       50
precedence ::/0          40
precedence ::ffff:0:0/96 100
precedence 2002::/16     30
precedence 2001::/32      5
precedence fc00::/7       3
precedence ::/96          1
precedence fec0::/10      1
precedence 3ffe::/16      1
# END DEBIAN-MANAGER IPV4 PRECEDENCE
DM_GAI_TABLE
        fi
    } | dm_atomic_write "$file"
}

dm_gai_set_prefer_ipv4() {
    dm_require_root && dm_require_supported_debian && dm_with_lock dm_gai_change_locked "$1"
}

dm_gai_policy_state() {
    local file="${DM_ROOT:-}/etc/gai.conf"
    [[ -r $file ]] || { printf 'default\n'; return 0; }
    if grep -qFx '# BEGIN DEBIAN-MANAGER IPV4 PRECEDENCE' "$file" && grep -Eq '^[[:space:]]*precedence[[:space:]]' "$file"; then
        printf 'ipv4\n'
    elif grep -Eq '^[[:space:]]*(precedence|label)[[:space:]]' "$file"; then
        printf 'custom\n'
    else
        printf 'default\n'
    fi
}

dm_gai_change_locked() {
    local id v4 v6 policy='系统默认'
    if [[ $1 == on ]]; then
        v4=$(dm_default_ifaces 4) && v6=$(dm_default_ifaces 6) || return 1
        [[ -n $v4 && -n $v6 ]] || { dm_err '仅在两个地址族均有默认路由时启用双栈 IPv4 优先。'; return 1; }
    fi
    dm_tx_begin '双栈地址优先级' "${DM_ROOT:-}/etc/gai.conf" || return 1
    id=$DM_TX_ID
    if ! dm_gai_write_preference "$1" || ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    dm_net_cache_invalidate
    case $(dm_gai_policy_state) in
        ipv4) policy='IPv4 优先' ;;
        custom) policy='自定义（保留管理员规则）' ;;
        *) policy='系统默认' ;;
    esac
    dm_ui_section '双栈地址优先级结果'
    dm_ui_kv '当前策略' "$policy"
    dm_ui_kv '配置文件' '/etc/gai.conf'
    dm_ui_kv '备份事务' "$id"
    dm_ok '双栈地址优先级已更新。'
}

# 只读识别模式和实际的 resolv.conf 目标，不登记事务。
dm_dns_inspect() {
    local link="${DM_ROOT:-}/etc/resolv.conf" target
    DM_DNS_MODE=静态 DM_DNS_FILE=$link DM_DNS_REASON=
    if [[ -L $link ]]; then
        if ! target=$(realpath -m -- "$link") || [[ -L $target ]]; then
            DM_DNS_MODE=非法 DM_DNS_REASON='无法解析 resolv.conf 的软链接目标。'
            return 0
        elif [[ $target != "${DM_ROOT:-}/"* ]]; then
            DM_DNS_MODE=非法 DM_DNS_REASON='resolv.conf 的软链接超出配置根目录。'
            return 0
        fi
        DM_DNS_FILE=$target
    fi
    case $DM_DNS_FILE in
        "${DM_ROOT:-}/run/systemd/resolve/"*)
            DM_DNS_MODE=systemd-resolved
            if ! dm_service_active systemd-resolved.service; then
                DM_DNS_REASON='resolv.conf 使用 systemd-resolved，但服务未运行。'
            fi ;;
        "${DM_ROOT:-}/run/"*|"${DM_ROOT:-}/var/run/"*)
            DM_DNS_MODE=动态
            DM_DNS_REASON="resolv.conf 由其他服务动态生成：$DM_DNS_FILE。请先在该服务中配置 DNS。" ;;
        *)
            if [[ -e $DM_DNS_FILE && ! -f $DM_DNS_FILE ]]; then
                DM_DNS_MODE=非法 DM_DNS_REASON="resolv.conf 的目标不是常规文件：$DM_DNS_FILE"
            elif [[ -f $DM_DNS_FILE && -r $DM_DNS_FILE ]] && dm_resolv_has_stub "$DM_DNS_FILE"; then
                if dm_service_active systemd-resolved.service; then
                    DM_DNS_MODE=systemd-resolved
                elif dm_resolv_is_stub_only "$DM_DNS_FILE"; then
                    DM_DNS_MODE=stub-inactive
                    DM_DNS_REASON='resolv.conf 仅指向 systemd-resolved 本机代理，但服务未运行。请先配置可用的 DNS 服务器。'
                fi
            elif dm_service_active systemd-resolved.service && dm_nss_uses_resolve; then
                DM_DNS_MODE=systemd-resolved
            fi ;;
    esac
}

dm_dns_plan() {
    local link="${DM_ROOT:-}/etc/resolv.conf"
    dm_dns_inspect
    case $DM_DNS_MODE in
        动态|非法) dm_err "$DM_DNS_REASON"; return 1 ;;
        # DNS 设置可替换静态文件中失效的 stub 服务器。
        stub-inactive) DM_DNS_MODE=静态 ;;
    esac
    if [[ -L $link ]]; then dm_tx_add_file "$link" || return 1; fi
    if [[ $DM_DNS_MODE == systemd-resolved ]]; then
        [[ -z $DM_DNS_REASON ]] || { dm_err "$DM_DNS_REASON"; return 1; }
        DM_DNS_FILE="${DM_ROOT:-}/etc/systemd/resolved.conf.d/99-debian-mgr-dns.conf"
        if [[ -e $DM_DNS_FILE || -L $DM_DNS_FILE ]]; then
            [[ ! -L $DM_DNS_FILE ]] && grep -qFx '# 由 Debian Manager 管理。' "$DM_DNS_FILE" ||
                { dm_err "受管文件路径已被其他配置占用：$DM_DNS_FILE"; return 1; }
        fi
    fi
    dm_tx_add_file "$DM_DNS_FILE" && dm_tx_add_file "$DM_STATE_DIR/dns-profile" &&
        dm_tx_add_file "$DM_STATE_DIR/dns-ipv6-servers" && dm_tx_add_file "$DM_STATE_DIR/dns-lock" || return 1
}

dm_dns_lock_managed() {
    local marker="$DM_STATE_DIR/dns-lock"
    [[ -r $marker && $(<"$marker") == "$1" ]]
}

dm_dns_admin_lock_error() {
    dm_err "静态 DNS 文件已由管理员锁定。确认锁定原因后，可执行 chattr -i -- $(printf '%q' "$1") 解锁，再重试。"
}

dm_dns_force_tcp_scope() {
    printf '%s\n' '仅对遵循 resolv.conf 的系统解析生效；sing-box 等自带独立 DNS 配置的程序需单独配置。'
}

dm_dns_render_force_tcp() {
    local target=$1 file=$2 line ending=$'\n' token rendered
    local -a options
    while :; do
        if ! IFS= read -r line; then
            [[ -n $line ]] || break
            ending=
        fi
        if [[ $target == off ]] && dm_resolv_options_line "$line"; then
            IFS=$' \t' read -r -a options <<< "$line"
            if [[ " ${options[*]:1} " == *' use-vc '* ]]; then
                rendered=
                for token in "${options[@]:1}"; do
                    if [[ $token != use-vc ]]; then rendered+=" $token"; fi
                done
                [[ -n $rendered ]] || continue
                line="options$rendered"
            fi
        fi
        printf '%s%s' "$line" "$ending" || return 1
    done < "$file" || return 1
    if [[ $target == on ]]; then
        if [[ -z $ending ]]; then printf '\n' || return 1; fi
        printf 'options use-vc\n'
    fi
}

dm_dns_set_force_tcp_locked() {
    local target=$1 id link="${DM_ROOT:-}/etc/resolv.conf" unlock=no routes4 routes6 type methods=
    local DM_DNS_MODE DM_DNS_FILE DM_DNS_REASON DM_DNS_FORCE_TCP DM_DNS_QUERY_METHOD
    local -a records=()
    dm_resolv_use_vc_inspect
    case $DM_DNS_FORCE_TCP in
        on|off) ;;
        *) dm_err "$DM_DNS_REASON"; return 1 ;;
    esac
    if [[ $DM_DNS_FORCE_TCP == "$target" ]]; then
        dm_ok "DNS 强制 TCP 解析当前为「$(dm_dns_force_tcp_label)」，无需重复操作。"
        return 0
    fi
    if dm_file_immutable "$DM_DNS_FILE"; then
        if ! dm_dns_lock_managed "$DM_DNS_FILE"; then dm_dns_admin_lock_error "$DM_DNS_FILE"; return 1; fi
        unlock=yes
    fi
    routes4=$(dm_default_ifaces 4) && routes6=$(dm_default_ifaces 6) || { dm_err '无法读取默认路由。'; return 1; }
    if [[ -n $routes4 || -z $routes6 ]]; then records+=(A); fi
    if [[ -n $routes6 ]]; then records+=(AAAA); fi

    dm_tx_begin 'DNS 强制 TCP 解析' || return 1
    id=$DM_TX_ID
    if ! dm_tx_add_file "$DM_DNS_FILE" || { [[ -L $link ]] && ! dm_tx_add_file "$link"; }; then
        dm_tx_discard "$id"
        return 1
    fi
    if ! dm_dns_render_force_tcp "$target" "$DM_DNS_FILE" > "$DM_TX_DIR/resolv-after.conf" ||
        ! dm_atomic_write "$DM_DNS_FILE" "$DM_TX_DIR/resolv-after.conf" '' "$unlock"; then
        dm_err "无法更新静态 DNS 文件：$DM_DNS_FILE。"
        dm_tx_fail "$id"
        return 1
    fi
    if [[ $unlock == yes ]] && ! dm_safe_chattr_lock "$DM_DNS_FILE"; then
        dm_err "无法重新锁定静态 DNS 文件：$DM_DNS_FILE。"
        dm_tx_fail "$id"
        return 1
    fi
    for type in "${records[@]}"; do
        if ! dm_dns_query "$type" >/dev/null; then
            dm_err "DNS $type 记录解析失败（${DM_DNS_QUERY_METHOD:-无可用验证工具}）。"
            dm_tx_fail "$id"
            return 1
        fi
        methods+="${methods:+ / }$type ($DM_DNS_QUERY_METHOD)"
    done
    if ! dm_tx_commit "$id"; then
        dm_err "无法提交 DNS 事务：$id。"
        dm_tx_fail "$id"
        return 1
    fi
    dm_net_cache_invalidate
    DM_DNS_FORCE_TCP=$target
    dm_ui_section 'DNS 强制 TCP 解析结果'
    dm_ui_kv '当前策略' "$(dm_dns_force_tcp_label)"
    dm_ui_kv '配置文件' "$DM_DNS_FILE"
    dm_ui_kv '解析验证' "$methods"
    dm_ui_kv '文件锁定' "$(dm_dns_file_lock_status)"
    dm_ui_kv '备份事务' "$id"
    dm_ok 'DNS 强制 TCP 策略已更新并验证。'
    dm_log "$(dm_dns_force_tcp_scope)"
}

dm_dns_set_force_tcp() {
    [[ $# == 1 && ( $1 == on || $1 == off ) ]] || { dm_err 'DNS 强制 TCP 参数必须为 on 或 off。'; return 1; }
    dm_require_root && dm_require_supported_debian || return 1
    dm_with_lock dm_dns_set_force_tcp_locked "$1"
}

dm_dns_restart_resolved() { dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl restart systemd-resolved.service; }

dm_dns_resolved_global_servers() {
    local output
    output=$(LC_ALL=C timeout 5 resolvectl dns) || return 1
    awk '$1=="Global:" {for(i=2;i<=NF;i++) if (!seen[$i]++) print $i}' <<< "$output"
}

dm_dns_warn_resolved_link_ipv6() {
    local output line
    output=$(LC_ALL=C timeout 5 resolvectl dns) || return 1
    output=$(awk '
        /^Link[[:blank:]]/ {
            split_at=index($0,"):"); if (!split_at) next
            link=substr($0,1,split_at+1); count=split(substr($0,split_at+2),servers,/[[:blank:]]+/)
            result=""
            for (i=1;i<=count;i++) if (servers[i] ~ /:/ && servers[i] !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:/)
                result=result " " servers[i]
            if (result!="") print link result
        }' <<< "$output") || return 1
    while IFS= read -r line; do
        if [[ -n $line ]]; then dm_warn "链路仍配置了 IPv6 DNS，请在其网络管理器中核对：$line"; fi
    done <<< "$output"
}

# 事务内调用。inherit 沿用已选配置或保留现有静态服务器。
dm_dns_sync_for_ipv6() {
    local target=$1 profile=${2:-inherit} request_lock=${3:-no}
    local file=$DM_DNS_FILE raw filtered ipv4 ipv6 routes4= routes6= result unlock=no lock_after=no source=/dev/null
    local profile_file="$DM_STATE_DIR/dns-profile" saved="$DM_STATE_DIR/dns-ipv6-servers" lock="$DM_STATE_DIR/dns-lock"
    [[ $target == on || $target == off ]] || return 1
    if [[ $profile == inherit ]]; then
        if [[ -f $profile_file ]]; then profile=$(<"$profile_file"); fi
    else
        printf '%s\n' "$profile" | dm_atomic_write "$profile_file" - 0600 || return 1
    fi
    case $profile in
        inherit|international) ipv4='1.1.1.1 1.0.0.1'; ipv6='2606:4700:4700::1111' ;;
        domestic) ipv4='223.5.5.5 223.6.6.6'; ipv6='2400:3200::1' ;;
        *) dm_err 'DNS 配置须为 international 或 domestic。'; return 1 ;;
    esac
    if [[ $target == on ]]; then
        routes4=$(dm_default_ifaces 4) && routes6=$(dm_default_ifaces 6) || return 1
        if [[ -n $routes6 && -z $routes4 ]]; then ipv4=; fi
    else
        ipv6=
    fi
    if [[ $DM_DNS_MODE == systemd-resolved ]]; then
        [[ $request_lock == no ]] || { dm_err '防覆盖锁仅用于静态 resolv.conf。'; return 1; }
        if [[ $profile == inherit ]]; then
            raw=$(dm_dns_resolved_global_servers) || return 1
            if [[ -n $ipv4 ]]; then
                filtered=$(awk '/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+($|[:%#])/' <<< "$raw" | paste -sd ' ' -) || return 1
                ipv4=${filtered:-$ipv4}
            fi
            filtered=$(awk '/:/ && !/^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:/' <<< "$raw" | paste -sd ' ' -) || return 1
            if [[ $target == off && -n $filtered ]]; then
                printf '%s\n' "$filtered" | dm_atomic_write "$saved" - 0600 || return 1
            elif [[ -n $ipv6 ]]; then
                if [[ -s $saved ]]; then filtered=$(<"$saved"); fi
                ipv6=${filtered:-$ipv6}
            fi
        fi
        mkdir -p -- "${file%/*}" || return 1
        printf '# 由 Debian Manager 管理。\n[Resolve]\nDNS=\nDNS=%s\nFallbackDNS=\n' "${ipv4} ${ipv6//$'\n'/ }" |
            dm_atomic_write "$file" || return 1
        dm_dns_restart_resolved || return 1
        if [[ $target == off ]] && ! dm_dns_warn_resolved_link_ipv6; then
            dm_warn '无法读取 systemd-resolved 的链路级 DNS，请手动核对其他链路是否仍有 IPv6 DNS。'
        fi
    else
        if [[ -f $file ]]; then source=$file; fi
        raw=$(awk '$1=="nameserver" && $2 ~ /:/ {print $2}' "$source") || return 1
        if [[ $target == off && $profile == inherit && -n $raw ]]; then
            printf '%s\n' "$raw" | dm_atomic_write "$saved" - 0600 || return 1
        fi
        filtered=$(awk -v profile="$profile" -v target="$target" '
            $1=="nameserver" && (profile!="inherit" || (target=="off" && $2 ~ /:/)) {next} {print}
        ' "$source") || return 1
        if [[ $profile == inherit ]] && grep -Eq '^[[:blank:]]*nameserver[[:blank:]]+[0-9]+\.' <<< "$filtered"; then ipv4=; fi
        if [[ $target == on && $profile == inherit ]]; then
            if [[ -n $raw ]]; then ipv6=; fi
            if [[ -s $saved ]]; then ipv6=$(<"$saved"); fi
        fi
        if dm_file_immutable "$file"; then
            if [[ $request_lock != yes ]] && ! dm_dns_lock_managed "$file"; then
                dm_dns_admin_lock_error "$file"
                return 1
            fi
            unlock=yes
            lock_after=yes
        fi
        if [[ $request_lock == yes ]]; then lock_after=yes; fi
        result=$(
            {
                if [[ -n $filtered ]]; then printf '%s\n' "$filtered"; fi
                if [[ -n $ipv4$ipv6 ]]; then
                    printf '%s\n' "$ipv4 $ipv6" | awk '{for(i=1;i<=NF;i++) print "nameserver " $i}'
                fi
            } | awk '$1!="nameserver" || !seen[$2]++'
        ) || return 1
        if [[ -f $file && ! -L $file && $(<"$file") == "$result" ]]; then
            if [[ $lock_after == yes ]] && ! dm_file_immutable "$file"; then
                printf '%s\n' "$file" | dm_atomic_write "$lock" - 0600 && dm_safe_chattr_lock "$file" || return 1
            fi
        else
            printf '%s\n' "$result" | dm_atomic_write "$file" - '' "$unlock" || return 1
            if [[ $lock_after == yes ]]; then
                printf '%s\n' "$file" | dm_atomic_write "$lock" - 0600 && dm_safe_chattr_lock "$file" || return 1
            fi
        fi
    fi
    dm_dns_query A >/dev/null || { dm_err 'DNS A 记录解析失败。'; return 1; }
    if [[ $target == on ]]; then
        dm_dns_query AAAA >/dev/null || { dm_err 'DNS AAAA 记录解析失败。'; return 1; }
    fi
    dm_net_cache_invalidate
}

dm_dns_configure_locked() {
    local profile=$1 request_lock=$2 id target=off routes profile_label servers lock_state=未锁定
    routes=$(dm_default_ifaces 6) || return 1
    if [[ -n $routes ]]; then target=on; fi
    dm_tx_begin 'DNS 设置' || return 1
    id=$DM_TX_ID
    if ! dm_dns_plan; then dm_tx_discard "$id"; return 1; fi
    if [[ $DM_DNS_MODE == systemd-resolved ]] && ! dm_tx_add_callback dm_dns_restart_resolved; then dm_tx_discard "$id"; return 1; fi
    if ! dm_dns_sync_for_ipv6 "$target" "$profile" "$request_lock" || ! dm_tx_commit "$id"; then
        dm_tx_fail "$id"
        return 1
    fi
    if [[ $profile == domestic ]]; then profile_label='国内 (阿里云)'; else profile_label='国际 (Cloudflare)'; fi
    dm_ui_section 'DNS 配置结果'
    dm_ui_kv '配置方案' "$profile_label"
    dm_ui_kv '管理模式' "$DM_DNS_MODE"
    if [[ $DM_DNS_MODE == systemd-resolved ]]; then
        local resolv_servers=
        servers=$(dm_dns_resolved_global_servers 2>/dev/null | awk '{printf "%s%s", (NR>1?", ":""), $0}') || servers=
        dm_ui_kv '全局 DNS' "${servers:-未读取到全局服务器}"
        resolv_servers=$(dm_resolv_conf_servers)
        if [[ -n $resolv_servers ]]; then
            if dm_resolv_is_stub_only; then
                dm_ui_kv '本机代理' "$resolv_servers"
            else
                dm_ui_kv 'resolv.conf' "$resolv_servers"
            fi
        fi
        dm_ui_kv '配置文件' "$DM_DNS_FILE"
    else
        if [[ $DM_DNS_MODE == 静态 ]] && dm_file_immutable "$DM_DNS_FILE"; then lock_state=已锁定; fi
        servers=$(dm_current_dns_summary)
        dm_ui_kv '当前生效' "${servers:-未获取到服务器地址}"
        dm_ui_kv '文件锁定' "$lock_state"
    fi
    dm_ui_kv '强制 TCP 策略' "$(dm_resolv_use_vc_inspect; dm_dns_force_tcp_label)"
    dm_ui_kv '备份事务' "$id"
    dm_ok 'DNS 已更新并验证。'
}

dm_dns_configure() {
    local profile=${1:-} request_lock=${2:-no} choice cur_dns rec=1 tag1= tag2= exit_label='返回' answer=0
    local DM_DNS_MODE DM_DNS_FILE DM_DNS_REASON DM_DNS_FORCE_TCP
    dm_require_root && dm_require_supported_debian || return 1
    if [[ -z $profile ]]; then
        dm_probe_ip_geo
        if [[ ${DM_GEO_COUNTRY:-} == CN ]]; then rec=2; tag2=' (推荐)'
        else rec=1; tag1=' (推荐)'; fi
        if [[ ${DM_IN_WIZARD:-no} == yes ]]; then exit_label='跳过此步'; fi
        cur_dns=$(dm_current_dns_summary)
        cur_dns=${cur_dns:-${DM_C_DIM:-}未配置${DM_C_RESET:-}}
        dm_resolv_use_vc_inspect
        if [[ $DM_DNS_FORCE_TCP == on || $DM_DNS_FORCE_TCP == unsupported ]]; then
            cur_dns+="  |  强制 TCP：$(dm_dns_force_tcp_label)"
        fi
        dm_ui_banner 'DNS 设置' 'Debian Manager'
        dm_ui_status_strip "DNS: ${cur_dns}${DM_GEO_COUNTRY:+  ${DM_C_DIM:-}|${DM_C_RESET:-}  地区 ${DM_GEO_COUNTRY}}"
        printf '\n'
        dm_ui_item 1 '国际 DNS' "Cloudflare (1.1.1.1 / 1.0.0.1)${tag1}"
        dm_ui_item 2 '国内 DNS' "阿里云 (223.5.5.5 / 223.6.6.6)${tag2}"
        dm_ui_exit_item "$exit_label"
        dm_ui_select choice '0-2' "$rec" || { dm_ui_cancel "$?"; return; }
        case $choice in
            1) profile=international ;;
            2) profile=domestic ;;
            0) dm_ui_cancel; return ;;
        esac
        dm_confirm '锁定静态 DNS 文件以防被覆盖？选择否仍会更新 DNS。' || answer=$?
        case $answer in
            0) request_lock=yes ;;
            1) ;;
            *) dm_ui_cancel 1; return ;;
        esac
    fi
    [[ $profile == international || $profile == domestic ]] && [[ $request_lock == yes || $request_lock == no ]] || return 1
    dm_with_lock dm_dns_configure_locked "$profile" "$request_lock"
}

dm_networkd_config_files() {
    local network_file=$1 own=$2 base=${1##*/} directory entry
    local -A dropins=()
    printf '%s\n' "$network_file"
    for directory in /lib /usr/lib /usr/local/lib /run /etc; do
        for entry in "${DM_ROOT:-}$directory/systemd/network/$base.d/"*.conf; do
            [[ -f $entry || -L $entry ]] || continue
            [[ $entry != "$own" ]] || continue
            dropins[${entry##*/}]=$entry
        done
    done
    if (( ${#dropins[@]} )); then
        while IFS= read -r entry; do printf '%s\n' "${dropins[$entry]}"; done < <(printf '%s\n' "${!dropins[@]}" | LC_ALL=C sort)
    fi
}

# networkd 247 无法通过 drop-in 清空原有静态地址段。仅在关闭期间屏蔽 IPv6 配置。
dm_networkd_filter_static() {
    local target=$1 file=$2
    awk -v target="$target" '
        BEGIN { marker="# DEBIAN-MANAGER networkd IPv6 OFF: " }
        function emit(    i) {
            for (i=1; i<=count; i++) {
                if (ipv6_section || flags[i]) printf "%s", marker
                print buffer[i]
            }
            delete buffer; delete flags; ipv6_section=0; count=0
        }
        target=="on" {
            if (index($0,marker)==1) print substr($0,length(marker)+1); else print
            next
        }
        /^[[:space:]]*\[/ {
            emit(); section=$0; gsub(/[[:space:]\[\]]/, "", section)
        }
        { buffer[++count]=$0 }
        /^[[:space:]]*[#;]/ { next }
        /=/ {
            key=$0; sub(/=.*/, "", key); gsub(/[[:space:]]/, "", key)
            value=$0; sub(/^[^=]*=[[:space:]]*/, "", value)
            if (section=="Network") {
                if (key ~ /^(Address|Gateway|IPv6ProxyNDPAddress)$/ && value ~ /:/) flags[count]=1
                next
            }
            if (section ~ /^(Address|Route|RoutingPolicyRule|Neighbor|NextHop)$/ &&
                ((key ~ /^(Address|Gateway|Destination|Source|PreferredSource|Peer|From|To)$/ && value ~ /:/) ||
                 (key=="Gateway" && value ~ /^_ipv6ra([[:space:]]|$)/) ||
                 (key=="Family" && value ~ /^ipv6([[:space:]]|$)/))) ipv6_section=1
        }
        END { if (target=="off") emit() }
    ' "$file"
}

dm_networkd_plan_static() {
    local target=$1 file=$2 relative=$3 plan dest digest header
    [[ -f $file ]] || return 0
    header=$(head -n 1 -- "$file") || return 1
    if [[ $header == '# DEBIAN-MANAGER networkd shadow '* ]]; then
        if [[ $target == off ]]; then return 0; fi
        digest=$(tail -n +2 -- "$file" | sha256sum) || return 1
        [[ ${digest%% *} == "${header##* }" ]] || { dm_err "受管 networkd 覆盖文件已被修改：$file"; return 1; }
        dm_tx_add_file "$file" && printf '@remove\t%s\n' "$file" >> "$DM_TX_DIR/network-files.tsv"
        return
    fi
    dest="${DM_ROOT:-}/etc/systemd/network/$relative"
    plan="$DM_TX_DIR/networkd-${relative//\//_}"
    dm_networkd_filter_static "$target" "$file" > "$plan" || return 1
    if cmp -s -- "$plan" "$file"; then return 0; fi
    if [[ -L $dest || ( $file != "$dest" && -e $dest ) ]]; then
        dm_err "当前 networkd 配置路径无法安全覆盖：$dest"
        return 1
    fi
    if [[ $file != "$dest" ]]; then
        digest=$(sha256sum < "$plan") || return 1
        {
            printf '# DEBIAN-MANAGER networkd shadow %s\n' "${digest%% *}"
            cat -- "$plan"
        } > "$plan.shadow" || return 1
        plan+=.shadow
    fi
    dm_tx_add_file "$dest" && printf '%s\t%s\n' "$plan" "$dest" >> "$DM_TX_DIR/network-files.tsv"
}

dm_networkd_plan() {
    local target=$1 iface network_file name plan effective dhcp link_local dhcp4 ll4 file entry
    local -a files
    local -A seen=()
    shift
    for iface in "$@"; do
        network_file=$(dm_networkd_file "$iface") || return 1
        [[ -n $network_file ]] || continue
        name=${network_file##*/}
        [[ $name =~ ^[a-zA-Z0-9_.-]+\.network$ ]] || return 1
        [[ ! ${seen[$name]+yes} ]] || continue
        seen[$name]=yes
        file="${DM_ROOT:-}/etc/systemd/network/$name.d/99-debian-mgr-ipv6.conf"
        dm_tx_add_file "$file" || return 1
        if [[ -e $file || -L $file ]]; then
            [[ ! -L $file ]] && grep -qFx '# 由 Debian Manager 管理。' "$file" ||
                { dm_err "受管文件路径已被其他配置占用：$file"; return 1; }
        fi
        mapfile -t files < <(dm_networkd_config_files "${DM_ROOT:-}$network_file" "$file")
        effective=$(awk '
            BEGIN {dhcp="no"; ll="ipv6"}
            FNR==1 { section="" }
            /^[[:space:]]*\[/ { section=$0; gsub(/[[:space:]\[\]]/, "", section); next }
            /^[[:space:]]*[#;]/ { next }
            /=/ {
                key=$0; sub(/=.*/, "", key); gsub(/[[:space:]]/, "", key)
                value=$0; sub(/^[^=]*=[[:space:]]*/, "", value); sub(/[[:space:]]*$/, "", value)
                if (section=="Network" && key=="DHCP") dhcp=tolower(value)
                if (section=="Network" && key=="LinkLocalAddressing") ll=tolower(value)
                if (section=="Network" && key=="Bridge" && value!="" && ll=="ipv6") ll="no"
            }
            END { printf "%s %s\n", dhcp=="" ? "no" : dhcp, ll=="" ? "ipv6" : ll }' "${files[@]}") || return 1
        read -r dhcp link_local <<< "$effective"
        for entry in "${files[@]}"; do
            case $entry in
                */"$name.d/"*) dm_networkd_plan_static "$target" "$entry" "$name.d/${entry##*/}" || return 1 ;;
                *) dm_networkd_plan_static "$target" "$entry" "$name" || return 1 ;;
            esac
        done
        case $dhcp in yes|true|on|1|ipv4) dhcp4=ipv4 ;; *) dhcp4=no ;; esac
        case $link_local in yes|true|on|1|ipv4) ll4=ipv4 ;; fallback|ipv4-fallback) ll4=ipv4-fallback ;; *) ll4=no ;; esac
        plan="$DM_TX_DIR/$name.conf"
        {
            printf '# 由 Debian Manager 管理。\n[Network]\n'
            if [[ $target == off ]]; then
                printf 'DHCP=%s\nLinkLocalAddressing=%s\nIPv6AcceptRA=no\nIPv6SendRA=no\n' "$dhcp4" "$ll4"
            else
                case $ll4 in ipv4) link_local=yes ;; ipv4-fallback) link_local=fallback ;; *) link_local=ipv6 ;; esac
                printf 'DHCP=%s\nLinkLocalAddressing=%s\nIPv6AcceptRA=yes\n' "$dhcp" "$link_local"
            fi
        } > "$plan" || return 1
        printf '%s\t%s\n' "$plan" "$file" >> "$DM_TX_DIR/network-files.tsv" || return 1
    done
    [[ -s $DM_TX_DIR/network-files.tsv ]] || { dm_err '无法定位 networkd 的生效配置文件。'; return 1; }
    dm_tx_add_callback timeout 20 networkctl reload
}

dm_nm_plan() {
    local target=$1 active filenames uuid iface entry path saved field value name
    local -a fields=(method addresses gateway dns dns-search may-fail)
    local -A active_uuids=()
    active=$(dm_nm_active_profiles) || return 1
    filenames=$(LC_ALL=C dm_exec_close_lock_fd nmcli -t -e no -f UUID,FILENAME connection show) || return 1
    while IFS=: read -r uuid iface; do
        if [[ -n $uuid ]]; then active_uuids[$uuid]=yes; fi
        [[ -n $iface && $iface != lo ]] || continue
        [[ -f ${DM_ROOT:-}/proc/sys/net/ipv6/conf/$iface/disable_ipv6 ]] || continue
        dm_iface_valid "$iface" && [[ $uuid =~ ^[0-9a-fA-F-]{36}$ ]] || return 1
        entry=$(awk -v uuid="$uuid" 'index($0, uuid ":")==1 { print substr($0, length(uuid)+2); exit }' <<< "$filenames")
        case $entry in
            /etc/NetworkManager/system-connections/*) path="${DM_ROOT:-}$entry" ;;
            *) dm_err "NetworkManager 网卡 $iface 缺少可持久化的连接文件。"; return 1 ;;
        esac
        [[ -f $path && ! -L $path ]] || return 1
        saved="$DM_STATE_DIR/nm-ipv6-$uuid"
        dm_tx_add_file "$path" && dm_tx_add_file "$saved" || return 1
        : > "$DM_TX_DIR/nm-$uuid" || return 1
        for field in "${fields[@]}"; do
            value=$(LC_ALL=C dm_exec_close_lock_fd nmcli -e no -g "ipv6.$field" connection show uuid "$uuid") || return 1
            printf '%s\0' "$value" >> "$DM_TX_DIR/nm-$uuid" || return 1
        done
        printf '%s\t%s\n' "$uuid" "$iface" >> "$DM_TX_DIR/nm-profiles.tsv" || return 1
    done <<< "$active"
    if [[ $target == off ]]; then
        while IFS=: read -r uuid entry; do
            [[ $uuid =~ ^[0-9a-fA-F-]{36}$ && ! ${active_uuids[$uuid]+yes} ]] || continue
            case $entry in
                /etc/NetworkManager/system-connections/*|/usr/lib/NetworkManager/system-connections/*) ;;
                *) continue ;;
            esac
            value=$(LC_ALL=C dm_exec_close_lock_fd nmcli -e no -g ipv6.method connection show uuid "$uuid") || return 1
            case $value in disabled|ignore|'') continue ;; esac
            name=$(LC_ALL=C dm_exec_close_lock_fd nmcli -e no -g connection.id connection show uuid "$uuid") || return 1
            dm_warn "未激活的 NetworkManager 连接「$name」($uuid) 仍启用 IPv6（$value）。"
        done <<< "$filenames"
    fi
    [[ -s $DM_TX_DIR/nm-profiles.tsv ]] || { dm_err '未找到 NetworkManager 正在使用的持久连接。'; return 1; }
    dm_tx_add_callback dm_nm_restore
}

dm_nm_restore() {
    local uuid iface result=0
    dm_exec_close_lock_fd timeout 15 nmcli connection reload || return 1
    while IFS=$'\t' read -r uuid iface; do
        dm_exec_close_lock_fd timeout 20 nmcli -w 16 connection up uuid "$uuid" ifname "$iface" || result=1
    done < "$DM_TX_DIR/nm-profiles.tsv"
    return "$result"
}

dm_nm_apply() {
    local target=$1 uuid iface source saved
    local -a values options
    while IFS=$'\t' read -r uuid iface; do
        saved="$DM_STATE_DIR/nm-ipv6-$uuid"
        source="$DM_TX_DIR/nm-$uuid"
        if [[ -f $saved && $target == on ]]; then source=$saved; fi
        mapfile -d '' -t values < "$source" || return 1
        [[ ${#values[@]} == 6 ]] || return 1
        if [[ $target == off ]]; then
            if [[ ! -f $saved && ${values[0]} != disabled && ${values[0]} != ignore ]]; then
                dm_atomic_write "$saved" "$source" 0600 || return 1
            fi
            options=(ipv6.method disabled ipv6.addresses '' ipv6.gateway '' ipv6.dns '' ipv6.dns-search '' ipv6.may-fail yes)
        else
            case ${values[0]} in disabled|ignore|'') values[0]=auto ;; esac
            options=(ipv6.method "${values[0]}" ipv6.addresses "${values[1]}" ipv6.gateway "${values[2]}"
                ipv6.dns "${values[3]}" ipv6.dns-search "${values[4]}" ipv6.may-fail "${values[5]}")
        fi
        dm_exec_close_lock_fd timeout 12 nmcli connection modify uuid "$uuid" "${options[@]}" || return 1
        dm_exec_close_lock_fd timeout 20 nmcli -w 16 connection up uuid "$uuid" ifname "$iface" || return 1
        if [[ $target == on ]]; then rm -f -- "$saved" || return 1; fi
    done < "$DM_TX_DIR/nm-profiles.tsv"
}

# 跟随 interfaces 中显式的 include，保留逻辑接口名称和 IPv4 配置。
dm_ifupdown_collect() {
    local file=$1 kind pattern entry resolved
    local -a includes
    [[ -f $file ]] || return 0
    resolved=$(realpath -e -- "$file") || return 1
    [[ $resolved == "${DM_ROOT:-}/etc/"* ]] || { dm_err "ifupdown 配置超出 /etc：$resolved"; return 1; }
    if [[ ${seen_files[$resolved]+yes} ]]; then return 0; fi
    seen_files[$resolved]=yes
    interface_files+=("$resolved")
    while read -r kind pattern entry; do
        case $kind in source|source-directory) ;; *) continue ;; esac
        [[ -n $pattern && -z $entry && $pattern != *[\'\"\`\$\\]* ]] ||
            { dm_err "ifupdown include 格式不支持自动改写：$resolved"; return 1; }
        if [[ $pattern == /* ]]; then pattern="${DM_ROOT:-}$pattern"; else pattern="${file%/*}/$pattern"; fi
        mapfile -t includes < <(compgen -G "$pattern")
        for entry in "${includes[@]}"; do
            if [[ $kind == source ]]; then
                dm_ifupdown_collect "$entry" || return 1
            else
                for entry in "$entry"/*; do
                    if [[ ${entry##*/} =~ ^[a-zA-Z0-9_-]+$ ]]; then dm_ifupdown_collect "$entry" || return 1; fi
                done
            fi
        done
    done < "$resolved"
}

dm_ifupdown_plan() {
    local target=$1 file plan index=0
    local -A seen_files=()
    local -a interface_files=()
    dm_ifupdown_collect "${DM_ROOT:-}/etc/network/interfaces" || return 1
    (( ${#interface_files[@]} )) || return 1
    : > "$DM_TX_DIR/ifupdown-ipv6" || return 1
    for file in "${interface_files[@]}"; do
        plan="$DM_TX_DIR/ifupdown-$index"
        index=$((index+1))
        awk -v target="$target" '
            BEGIN {marker="# DEBIAN-MANAGER IPv6 OFF: "}
            index($0,marker)==1 { if(target=="on") print substr($0,length(marker)+1); else print; next }
            $1 ~ /^(iface|mapping|auto|allow-.*|rename|source|source-directory|no-auto-down|no-scripts)$/ && !continued {
                inside=($1=="iface" && $2!="lo" && $3=="inet6")
                if ($1=="iface" && $0 ~ /\\$/) exit 1
            }
            { if (target=="off" && inside && $0 !~ /^[[:space:]]*(#|$)/) print marker $0; else print }
            { continued=($0 ~ /\\$/) }
        ' "$file" > "$plan" || return 1
        awk '
            { sub(/^# DEBIAN-MANAGER IPv6 OFF: /,"",$0) }
            $1 ~ /^(iface|mapping|auto|allow-.*|rename|source|source-directory|no-auto-down|no-scripts)$/ && !continued {
                inside=($1=="iface" && $2!="lo" && $3=="inet6")
            }
            inside {print}
            {continued=($0 ~ /\\$/)}
        ' "$plan" >> "$DM_TX_DIR/ifupdown-ipv6" || return 1
        if cmp -s -- "$file" "$plan"; then continue; fi
        dm_tx_add_file "$file" || return 1
        printf '%s\t%s\n' "$plan" "$file" >> "$DM_TX_DIR/network-files.tsv" || return 1
    done
    if [[ $target == on ]] && grep -Eq '^[[:blank:]]*iface[[:blank:]]+[^[:blank:]]+[[:blank:]]+inet6[[:blank:]]+dhcp([[:blank:]]|$)' "$DM_TX_DIR/ifupdown-ipv6" &&
        ! command -v dhclient >/dev/null; then
        dm_err '此 ifupdown 配置声明了 inet6 dhcp，但未安装它所调用的 dhclient。请先用 dhcpcd 或其他受支持的 DHCPv6 管理方式接管该网卡。'
        return 1
    fi
    dm_tx_add_callback dm_ifupdown_restore "$target"
}

dm_ifupdown_dhcp6_process() {
    local iface=$1 pidfile="${DM_ROOT:-}/run/dhclient6.$1.pid" pid cmdline argument ipv6=no process
    local -a argv fields
    [[ -f $pidfile && ! -L $pidfile ]] || return 1
    pid=$(dm_parse_uint "$(<"$pidfile")" 2) || return 1
    cmdline="${DM_ROOT:-}/proc/$pid/cmdline"
    [[ -r $cmdline ]] && mapfile -d '' -t argv < "$cmdline" || return 1
    argument=${argv[0]:-}
    [[ ${argument##*/} == dhclient ]] || return 1
    local index exact_pidfile=no
    for ((index=1; index<${#argv[@]}-1; index++)); do
        case ${argv[index]} in
            -6) ipv6=yes ;; -4|-4o6) return 1 ;;
            -pf)
                argument=${argv[index+1]}
                if [[ $argument == "$pidfile" || $argument == "/run/dhclient6.$iface.pid" ||
                    $argument == "/var/run/dhclient6.$iface.pid" ]]; then exact_pidfile=yes; fi ;;
        esac
    done
    [[ $ipv6 == yes && $exact_pidfile == yes && ${argv[${#argv[@]}-1]} == "$iface" ]] || return 1
    [[ -r ${DM_ROOT:-}/proc/$pid/stat ]] || return 1
    process=$(<"${DM_ROOT:-}/proc/$pid/stat")
    read -r -a fields <<< "${process##*) }"
    [[ ${fields[19]:-} =~ ^[0-9]+$ ]] || return 1
    printf '%s:%s\n' "$pid" "${fields[19]}"
}

dm_ifupdown_stop_dhcp6() {
    dm_exec_close_lock_fd timeout 15 dhclient -6 -x -pf "${DM_ROOT:-}/run/dhclient6.$1.pid" "$1"
}

dm_ifupdown_start_ipv6() {
    local physical=$1 logical=$2
    dm_private_dir "$DM_TX_DIR/ifupdown-state" || return 1
    dm_exec_close_lock_fd timeout 25 ifup --state-dir="$DM_TX_DIR/ifupdown-state" --no-mappings -i "$DM_TX_DIR/ifupdown-ipv6" "$physical=$logical"
}

dm_ifupdown_restore() {
    local target=$1 physical logical recorded process result=0 changes="$DM_TX_DIR/ifupdown-dhcp6.tsv"
    [[ -f $changes ]] || return 0
    while IFS=$'\t' read -r physical logical recorded; do
        process=$(dm_ifupdown_dhcp6_process "$physical") || process=
        if [[ $target == off && -z $process ]]; then
            dm_ifupdown_start_ipv6 "$physical" "$logical" || result=1
        elif [[ $target == on && -n $process && $process == "$recorded" ]]; then
            dm_ifupdown_stop_dhcp6 "$physical" || result=1
        fi
    done < "$changes"
    return "$result"
}

dm_ifupdown_apply() {
    local target=$1 physical logical method process result state="${DM_ROOT:-}/run/network/ifstate" interfaces="$DM_TX_DIR/ifupdown-ipv6"
    dm_exec_close_lock_fd ifquery --list >/dev/null || return 1
    [[ -s $interfaces ]] || return 0
    while IFS== read -r physical logical; do
        [[ $physical != lo ]] && dm_iface_valid "$physical" || continue
        method=$(awk -v iface="$logical" '$1=="iface" && $2==iface {print $4; exit}' "$interfaces") || return 1
        [[ -n $method ]] || continue
        process=$(dm_ifupdown_dhcp6_process "$physical") || process=
        case $target:$process in off:|on:?*) continue ;; esac
        if [[ $target == off ]]; then
            printf '%s\t%s\t%s\n' "$physical" "$logical" "$process" >> "$DM_TX_DIR/ifupdown-dhcp6.tsv" || return 1
            dm_ifupdown_stop_dhcp6 "$physical" || return 1
        else
            if [[ $method == static ]]; then
                local expected_cidr expected_addr expected_mask expected_gw static_ready=yes
                expected_cidr=$(awk -v iface="$logical" '
                    $1=="iface" && $2==iface && $3=="inet6" && $4=="static" {in_stanza=1; next}
                    $1 ~ /^(iface|auto|allow-|mapping|source)/ {in_stanza=0}
                    in_stanza && $1=="address" {print $2; exit}' "$interfaces") || return 1
                expected_mask=$(awk -v iface="$logical" '
                    $1=="iface" && $2==iface && $3=="inet6" && $4=="static" {in_stanza=1; next}
                    $1 ~ /^(iface|auto|allow-|mapping|source)/ {in_stanza=0}
                    in_stanza && $1=="netmask" {print $2; exit}' "$interfaces") || return 1
                expected_gw=$(awk -v iface="$logical" '
                    $1=="iface" && $2==iface && $3=="inet6" && $4=="static" {in_stanza=1; next}
                    $1 ~ /^(iface|auto|allow-|mapping|source)/ {in_stanza=0}
                    in_stanza && $1=="gateway" {print $2; exit}' "$interfaces") || return 1
                if [[ -n $expected_cidr ]]; then
                    expected_addr=${expected_cidr%%/*}
                    if [[ $expected_cidr == */* ]]; then expected_mask=${expected_cidr#*/}; fi
                    expected_mask=${expected_mask:-64}
                    ip -o -6 addr show dev "$physical" scope global 2>/dev/null |
                        awk -v target="${expected_addr,,}/${expected_mask}" 'tolower($4)==target {found=1} END {exit !found}' || static_ready=no
                else
                    [[ -n $(ip -o -6 addr show dev "$physical" scope global 2>/dev/null) ]] || static_ready=no
                fi
                if [[ -n $expected_gw ]]; then
                    ip -6 route show default dev "$physical" 2>/dev/null |
                        awk -v gw="${expected_gw,,}" '{for(i=1;i<NF;i++) if($i=="via" && tolower($(i+1))==gw) found=1} END {exit !found}' || static_ready=no
                fi
                if [[ $static_ready == yes ]]; then continue; fi
            fi
            result=0
            dm_ifupdown_start_ipv6 "$physical" "$logical" || result=1
            if [[ $method == dhcp ]] && process=$(dm_ifupdown_dhcp6_process "$physical"); then
                if ! printf '%s\t%s\t%s\n' "$physical" "$logical" "$process" >> "$DM_TX_DIR/ifupdown-dhcp6.tsv"; then
                    dm_ifupdown_stop_dhcp6 "$physical"
                    return 1
                fi
            fi
            (( result == 0 )) || return 1
        fi
    done < "$state"
}

dm_dhcpcd_plan() {
    local target=$1 file="${DM_ROOT:-}/etc/dhcpcd.conf" content plan
    if [[ -L $file ]]; then
        file=$(realpath -e -- "$file") && [[ $file == "${DM_ROOT:-}/etc/"* ]] || return 1
    fi
    content=$(dm_remove_managed_block "$file" 'DHCPCD IPV6') || return 1
    if [[ $target == off ]] && grep -Eq '^[[:blank:]]*ipv6only([[:blank:]#]|$)' <<< "$content"; then
        dm_err 'dhcpcd.conf 含 ipv6only，须先为相关网卡配置 IPv4，才能关闭 IPv6。'
        return 1
    fi
    plan="$DM_TX_DIR/dhcpcd.conf"
    {
        if [[ $target == off ]]; then printf '# BEGIN DEBIAN-MANAGER DHCPCD IPV6\nnoipv6\n# END DEBIAN-MANAGER DHCPCD IPV6\n'; fi
        if [[ -n $content ]]; then
            awk -v target="$target" '
                BEGIN { marker="# DEBIAN-MANAGER dhcpcd IPv6: " }
                index($0,marker)==1 { $0=substr($0,length(marker)+1) }
                (target=="off" && $1=="ipv6") || (target=="on" && $1=="noipv6") { printf "%s", marker }
                { print }
            ' <<< "$content"
        fi
    } > "$plan" || return 1
    dm_tx_add_file "$file" && dm_tx_add_callback timeout 20 dhcpcd -n || return 1
    printf '%s\t%s\n' "$plan" "$file" >> "$DM_TX_DIR/network-files.tsv"
}

dm_ipv6_manager_apply() {
    local target=$1 manager=$2 plan file
    while IFS=$'\t' read -r plan file; do
        if [[ $plan == @remove ]]; then
            rm -f -- "$file" || return 1
        else
            mkdir -p -- "${file%/*}" && dm_atomic_write "$file" "$plan" || return 1
        fi
    done < "$DM_TX_DIR/network-files.tsv"
    case $manager in
        systemd-networkd) dm_exec_close_lock_fd timeout 20 networkctl reload ;;
        NetworkManager) dm_nm_apply "$target" ;;
        ifupdown) dm_ifupdown_apply "$target" ;;
        dhcpcd) dm_exec_close_lock_fd timeout 20 dhcpcd -n ;;
        内核) return 0 ;;
        *) return 1 ;;
    esac
}

dm_ipv6_prepare_firewall() {
    local ufw="${DM_ROOT:-}/etc/default/ufw" f2b="${DM_ROOT:-}/etc/fail2ban" output
    DM_IPV6_UFW=未安装 DM_IPV6_F2B=未安装 DM_IPV6_UFW_RUNNING=no DM_IPV6_F2B_RUNNING=no
    if [[ -f $ufw ]]; then
        if command -v ufw >/dev/null; then
            DM_IPV6_UFW=已配置
            dm_tx_add_file "$ufw" || return 1
            dm_ufw_snapshot_rules no || return 1
            output=$(dm_ufw_runtime) || return 1
            if [[ $output == active ]]; then DM_IPV6_UFW_RUNNING=yes; fi
        else
            DM_IPV6_UFW='仅残留配置(未安装)'
        fi
    fi
    if [[ -d $f2b ]]; then
        if command -v fail2ban-client >/dev/null; then
            DM_IPV6_F2B=已配置
            if [[ $DM_DEBIAN_VERSION != 11 ]]; then dm_tx_add_file "$f2b/fail2ban.d/99-debian-mgr-ipv6.local" || return 1; fi
            if dm_fail2ban_running; then DM_IPV6_F2B_RUNNING=yes; fi
        else
            DM_IPV6_F2B='仅残留配置(未安装)'
        fi
    fi
}

dm_ipv6_rollback_firewall() {
    if [[ $DM_IPV6_UFW_RUNNING == yes ]]; then dm_tx_add_callback timeout 15 ufw reload || return 1; fi
    if [[ $DM_IPV6_F2B_RUNNING == yes ]]; then dm_tx_add_callback timeout 15 fail2ban-client reload || return 1; fi
}

dm_ipv6_sync_firewall() {
    local target=$1 value=yes file effective
    if [[ $target == off ]]; then value=no; fi
    if [[ $DM_IPV6_UFW == 已配置 ]]; then
        file="${DM_ROOT:-}/etc/default/ufw"
        dm_ufw_sync_ipv6 "$target" || return 1
        [[ $(dm_config_value "$file" IPV6) == "$value" ]] || { dm_err 'UFW 的 IPV6 设置未达到预期。'; return 1; }
        DM_IPV6_UFW="IPV6=$value"
    fi
    if [[ $DM_IPV6_F2B == 已配置 ]]; then
        dm_fail2ban_sync_ipv6 "$target" || return 1
        if [[ $DM_DEBIAN_VERSION == 11 ]]; then
            DM_IPV6_F2B='保留 Debian 11 配置'
            return 0
        fi
        if [[ $target == on ]]; then value=auto; fi
        effective=$(dm_fail2ban_ipv6_state) || return 1
        if [[ $effective != "$value" ]]; then
            dm_err 'Fail2Ban 的 allowipv6 设置未达到预期。'
            return 1
        fi
        DM_IPV6_F2B="allowipv6=$effective"
    fi
}

dm_ipv6_check_sysctl_conflicts() {
    local LC_ALL=C managed=$1 file conflicts files later
    files=$(dm_sysctl_effective_files) || return 1
    while IFS= read -r file; do
        [[ -n $file && ${file##*/} != "${managed##*/}" ]] || continue
        later=0
        if [[ ${file##*/} > ${managed##*/} || $file == */etc/sysctl.conf ]]; then later=1; fi
        conflicts=$(awk -v later="$later" '
            /^[[:blank:]]*[#;]/ {next}
            /^[[:blank:]]*-?net[.\/]ipv6[.\/]conf[.\/]all[.\/]disable_ipv6[[:blank:]]*=[[:blank:]]*1([[:blank:]#;]|$)/ {print FNR; next}
            later && /^[[:blank:]]*-?net[.\/]ipv6[.\/]conf[.\/].*[.\/]disable_ipv6[[:blank:]]*=/ {print FNR}
        ' "$file") || return 1
        if [[ -n $conflicts ]]; then
            dm_err "IPv6 持久设置会覆盖或与总开关冲突，须先处理 $file 的行号 ${conflicts//$'\n'/, }。"
            return 1
        fi
    done <<< "$files"
}

dm_ipv6_prepare() {
    local target=$1 file=$2 iface_data content settings="$DM_TX_DIR/sysctl-before.conf"
    local -a ifaces
    iface_data=$(dm_ipv6_ifaces) || return 1
    [[ -n $iface_data ]] || { dm_err '未检测到可切换 IPv6 的非回环接口。'; return 1; }
    mapfile -t ifaces <<< "$iface_data"
    if [[ -e $file || -L $file ]]; then
        [[ ! -L $file ]] && grep -qFx '# 由 Debian Manager 管理。' "$file" ||
            { dm_err "受管文件路径已被其他配置占用：$file"; return 1; }
    fi
    dm_ipv6_check_sysctl_conflicts "$file" || return 1
    content=$(dm_ipv6_render_sysctl "$target" "${ifaces[@]}") || return 1
    printf '%s\n' "$content" > "$DM_TX_DIR/sysctl-after.conf" || return 1
    ip -o link show | awk -F ': ' '{sub(/@.*/, "", $2); print $1 "\t" $2}' > "$DM_TX_DIR/ip-link-index.tsv" || return 1
    dm_ipv6_snapshot_kernel "$file" "$settings" "${ifaces[@]}" && dm_ipv6_prepare_firewall &&
        dm_dns_plan && dm_tx_add_file "$(dm_apt_force_file)" && dm_tx_add_file "${DM_ROOT:-}/etc/gai.conf" || return 1
    if [[ $target == off ]]; then dm_ipv6_rollback_firewall || return 1; fi
    dm_tx_add_callback dm_ipv6_restore_kernel "$settings" || return 1
    : > "$DM_TX_DIR/network-files.tsv" || return 1
    case $DM_NET_MANAGER in
        systemd-networkd) dm_networkd_plan "$target" "${ifaces[@]}" || return 1 ;;
        NetworkManager) dm_nm_plan "$target" || return 1 ;;
        ifupdown) dm_ifupdown_plan "$target" || return 1 ;;
        dhcpcd) dm_dhcpcd_plan "$target" || return 1 ;;
        内核) ;;
        *) return 1 ;;
    esac
    dm_tx_add_callback dm_ipv6_restore_addresses || return 1
    if [[ $DM_DNS_MODE == systemd-resolved ]]; then dm_tx_add_callback dm_dns_restart_resolved || return 1; fi
    if [[ $target == on ]]; then dm_ipv6_rollback_firewall || return 1; fi
}

dm_ipv6_apply() {
    local target=$1 file=$2 force=off effective candidate
    if [[ $target == on ]]; then dm_ipv6_sync_firewall on || return 1; else force=on; fi
    mkdir -p -- "${file%/*}" && dm_atomic_write "$file" "$DM_TX_DIR/sysctl-after.conf" || return 1
    # 内核在 disable_ipv6 从 0 变为 1 时移除对应接口的 IPv6 地址和路由。
    sysctl -q --load="$file" && dm_ipv6_manager_apply "$target" "$DM_NET_MANAGER" && dm_ipv6_verify_kernel "$target" || return 1
    if [[ $target == off ]]; then dm_ipv6_sync_firewall off || return 1; fi
    dm_dns_sync_for_ipv6 "$target" && dm_apt_set_force_ipv4 "$force" && dm_gai_write_preference off || return 1
    effective=$(dm_apt_force_ipv4_state) || return 1
    if [[ ( $force == on && $effective != 开启 ) || ( $force == off && $effective != 关闭 ) ]]; then
        dm_err 'APT ForceIPv4 的生效值与预期冲突。请核对以下配置后重试。'
        for candidate in "${DM_ROOT:-}/etc/apt/apt.conf" "${DM_ROOT:-}"/etc/apt/apt.conf.d/*; do
            [[ -f $candidate ]] || continue
            if grep -Eiq 'ForceIPv4' "$candidate"; then dm_warn "$candidate"; fi
        done
        return 1
    fi
    dm_ui_section 'IPv6 联动结果'
    dm_ui_kv 'sysctl' '已应用，::1 已验证'
    dm_ui_kv '网络管理' "$DM_NET_MANAGER"
    dm_ui_kv 'DNS' "${DM_DNS_MODE}，解析通过"
    dm_ui_kv 'APT' "ForceIPv4 ${effective}"
    dm_ui_kv 'gai.conf' '已清理脚本管理的 IPv4 优先规则'
    dm_ui_kv 'UFW' "$DM_IPV6_UFW"
    dm_ui_kv 'Fail2Ban' "$DM_IPV6_F2B"
    dm_net_cache_invalidate
}

dm_ipv6_start_locked() {
    local target=$1 confirmed=$2 seconds=$3 result=0 id file uptime
    dm_ipv6_preflight "$target" || return 1
    if [[ $DM_IPV6_HIGH_RISK == yes ]]; then
        dm_warn '当前 SSH 可能使用 IPv6。请在新窗口用 IPv4 SSH 登录并确认可操作。'
        dm_is_interactive || return 1
        dm_ui_flush_input
        dm_confirm '已验证新窗口的 IPv4 SSH 入口？' CONFIRM-DISABLE-IPV6 || { dm_ui_cancel 1; return; }
    elif [[ $confirmed != yes ]]; then
        local label='启用'
        if [[ $target == off ]]; then label='关闭'; fi
        if dm_is_interactive; then dm_ui_flush_input; fi
        dm_confirm "${label} IPv6 并联动更新系统配置？" || { dm_ui_cancel 1; return; }
    fi
    file=$(dm_ipv6_sysctl_file)
    dm_tx_begin "IPv6 $target" || return 1
    id=$DM_TX_ID
    if ! dm_ipv6_prepare "$target" "$file"; then dm_tx_discard "$id" || return 1; return 1; fi
    if [[ -r ${DM_ROOT:-}/proc/uptime ]]; then
        if ! read -r uptime _ < "${DM_ROOT:-}/proc/uptime" ||
            ! printf '%s\n' "$(( ${uptime%%.*} + seconds ))" | dm_atomic_write "$DM_TX_DIR/deadline" - 0600; then
            dm_tx_discard "$id" || return 1
            return 1
        fi
    fi
    dm_arm_rollback_timer "$id" "$seconds" || result=$?
    case $result in
        0) dm_log "已安排 $seconds 秒后自动回滚。事务：$id" ;;
        2)
            if [[ $DM_IPV6_HIGH_RISK == yes || $DM_SSH_FAMILY != local ]] || ! dm_is_interactive; then
                dm_tx_discard "$id" || return 1
                return 1
            fi
            dm_ui_flush_input
            if ! dm_confirm '请从已登录的带外控制台操作。当前终端就是带外控制台？' CONFIRM-CONSOLE; then
                dm_tx_discard "$id" || return 1
                dm_ui_cancel 1
                return
            fi ;;
        *) dm_tx_discard "$id" && dm_cancel_rollback_timer "$id"; return 1 ;;
    esac
    if ! dm_ipv6_apply "$target" "$file" ||
        ! printf '%s\n' "$target" | dm_atomic_write "$DM_TX_DIR/ipv6-ready" - 0600; then
        dm_err "IPv6 联动失败，正在整体回滚事务 $id。"
        dm_tx_fail "$id"
        return 1
    fi
    DM_IPV6_PENDING_ID=$id DM_IPV6_HAS_TIMER=$([[ $result == 0 ]] && printf yes || printf no)
}

dm_ipv6_confirm_locked() {
    local id=$1 dir target family uptime deadline
    dir=$(dm_tx_dir "$id") && [[ -r $dir/ipv6-ready ]] || { dm_err '事务尚未应用完成，或该编号不属于 IPv6 切换。'; return 1; }
    target=$(<"$dir/ipv6-ready")
    if [[ $target == off ]]; then
        family=$(dm_ssh_session_family) || return 1
        [[ $family == 4 || $family == local ]] || {
            dm_err '请从 IPv4 SSH 新窗口或带外控制台确认。经 sudo 提权时，请用 sudo -E 保留 SSH_CONNECTION。'; return 1;
        }
    fi
    if [[ -f $dir/timer && -r $dir/deadline ]]; then
        read -r uptime _ < "${DM_ROOT:-}/proc/uptime" && read -r deadline < "$dir/deadline" || return 1
        if (( ${uptime%%.*} >= deadline )); then
            dm_err '确认时间已到，正在恢复原配置。'
            dm_tx_fail "$id"
            return 1
        fi
    fi
    dm_tx_commit "$id" || return 1
    dm_ok "已确认 IPv6 切换。备份事务 $id。"
}

dm_ipv6_confirm() {
    dm_require_root && dm_require_supported_debian && dm_with_lock dm_ipv6_confirm_locked "$1"
}

dm_ipv6_toggle() {
    local target=${1:-} confirmed=no seconds=90 id dir
    [[ $target == on || $target == off ]] || { dm_err 'IPv6 总开关参数必须为 on 或 off。'; return 1; }
    shift
    while (( $# )); do
        case $1 in
            --yes) confirmed=yes; shift ;;
            --timeout)
                seconds=$(dm_parse_uint "${2:-}" 1 3600) || { dm_err '回滚时间须为 1–3600 秒的十进制整数。'; return 1; }
                shift 2 ;;
            *) dm_err "未知选项：$1"; return 1 ;;
        esac
    done
    dm_require_root && dm_require_supported_debian || return 1
    dm_with_lock dm_ipv6_start_locked "$target" "$confirmed" "$seconds" || return 1
    id=$DM_IPV6_PENDING_ID
    dir=$(dm_tx_dir "$id") || return 1
    dm_log "请验证连接后确认事务 $id。可从新窗口打开 IPv6 菜单，选择「确认已应用的切换」。"
    dm_diagnose_network || dm_warn '连通性诊断未能完成，请核对当前连接。'
    local tx_state=
    if dm_is_interactive && { dm_ui_flush_input; dm_confirm '网络与远程入口均已验证，保留此次切换？' '' "$seconds"; }; then
        dm_ipv6_confirm "$id" || return 1
    elif [[ $DM_IPV6_HAS_TIMER == no ]]; then
        dm_tx_fail "$id"
        return 1
    else
        tx_state=$(<"$dir/status") || tx_state=pending
        case $tx_state in
            committed)
                dm_ok "事务 $id 已确认生效。"
                return 0 ;;
            rolled-back)
                dm_warn '未在规定时间确认，配置已恢复。'
                return 1 ;;
            rollback-failed)
                dm_err "事务 $id 自动回滚失败，请检查事务历史。"
                return 1 ;;
            *)
                dm_log '配置仍待确认，超时将自动回滚。'
                [[ ${DM_IN_WIZARD:-no} != yes ]] || return 1 ;;
        esac
    fi
}

dm_ipv6_menu() {
    local choice id iface val v6_on r6 v6_disp gai_v4 gai_disp dns_disp sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    local pending_v6 tx_id tx_state tx_dir selection_range dns_action dns_hint dns_target
    local DM_DNS_MODE DM_DNS_FILE DM_DNS_REASON DM_DNS_FORCE_TCP
    while :; do
        v6_on=no
        r6=$(dm_default_ifaces 6 2>/dev/null) || r6=
        r6=${r6//$'\n'/, }
        if [[ -n $r6 ]]; then
            v6_on=yes
        else
            while IFS= read -r iface; do
                [[ -n $iface ]] || continue
                val=$(<"${DM_ROOT:-}/proc/sys/net/ipv6/conf/$iface/disable_ipv6")
                if [[ $val == 0 ]]; then v6_on=yes; break; fi
            done < <(dm_ipv6_ifaces)
        fi
        if [[ $v6_on == yes ]]; then
            local pub6=
            if [[ -n $r6 ]]; then
                if [[ ${DM_CACHE_PUB_LOADED:-no} == yes && -n ${DM_CACHE_PUB_V6:-} ]]; then
                    pub6=$DM_CACHE_PUB_V6
                else
                    pub6=$(dm_public_ip 6 2>/dev/null) || pub6=
                fi
                if [[ -n $pub6 ]]; then v6_disp="${DM_C_GREEN:-}${pub6}${DM_C_RESET:-}"
                elif [[ -n ${DM_ROOT:-} ]]; then v6_disp="${DM_C_GREEN:-}已开启 (${r6})${DM_C_RESET:-}"
                else v6_disp="${DM_C_YELLOW:-}公网不通 (${r6})${DM_C_RESET:-}"; fi
            else
                v6_disp="${DM_C_YELLOW:-}已开启 (无默认路由)${DM_C_RESET:-}"
            fi
        else
            v6_disp="${DM_C_DIM:-}已关闭${DM_C_RESET:-}"
        fi
        gai_v4=no
        case $(dm_gai_policy_state) in
            ipv4)
                gai_v4=yes
                gai_disp="${DM_C_GREEN:-}IPv4 优先${DM_C_RESET:-}" ;;
            custom) gai_disp='自定义' ;;
            *) gai_disp="${DM_C_DIM:-}系统默认${DM_C_RESET:-}" ;;
        esac
        dns_disp=$(dm_current_dns_summary)
        if [[ -z $dns_disp ]]; then dns_disp="${DM_C_DIM:-}未配置${DM_C_RESET:-}"; fi
        dm_resolv_use_vc_inspect
        dns_disp+="${sep}强制 TCP：$(dm_dns_force_tcp_label)"
        case $DM_DNS_FORCE_TCP in
            off) dns_target=on dns_action='开启 DNS 强制 TCP 解析' dns_hint='向静态 resolv.conf 写入 options use-vc' ;;
            on) dns_target=off dns_action='关闭 DNS 强制 TCP 解析' dns_hint='从静态 resolv.conf 移除 options use-vc' ;;
            *) dns_target= dns_action='DNS 强制 TCP 解析' dns_hint=$DM_DNS_REASON ;;
        esac
        pending_v6=0
        while IFS=$'\t' read -r tx_id tx_state _; do
            if [[ $tx_state == pending ]] && tx_dir=$(dm_tx_dir "$tx_id") && [[ -r $tx_dir/ipv6-ready ]]; then
                pending_v6=$((pending_v6+1))
            fi
        done < <(dm_tx_list)

        dm_ui_banner 'IPv6 与网络管理' 'Debian Manager'
        if [[ ${DM_UI_TTY:-no} == yes ]]; then
            printf '  %s当前%s  IPv6: %s%s优先级: %s\n' "${DM_C_DIM:-}" "${DM_C_RESET:-}" "$v6_disp" "$sep" "$gai_disp"
            printf '  %sDNS%s   %s\n' "${DM_C_DIM:-}" "${DM_C_RESET:-}" "$dns_disp"
            dm_ui_rule
        else
            dm_ui_status_strip "IPv6: ${v6_disp}${sep}优先级: ${gai_disp}${sep}DNS: ${dns_disp}"
        fi
        printf '\n'
        if [[ $v6_on == yes ]]; then
            dm_ui_item 1 '关闭 IPv6' '联动关闭并启用超时自动回滚'
        else
            dm_ui_item 1 '启用 IPv6' '联动网络、DNS、UFW、Fail2Ban 与 APT'
        fi
        if [[ $gai_v4 == yes ]]; then
            dm_ui_item 2 '恢复系统地址优先级' '移除 IPv4 优先规则，恢复默认'
        else
            dm_ui_item 2 '切换为 IPv4 优先' '双栈时优先走 IPv4 (gai.conf)'
        fi
        dm_ui_item 3 '设置 DNS' '国际 (Cloudflare) 或国内 (阿里云)'
        dm_ui_item 4 '网络分层诊断' '路由、DNS 解析与双栈连通性测试'
        dm_ui_item 5 "$dns_action" "$dns_hint"
        selection_range='0-5'
        if (( pending_v6 > 0 )); then
            dm_ui_item 6 '确认已应用的切换' "当前有 ${pending_v6} 条待确认事务"
            selection_range='0-6'
        fi
        dm_ui_exit_item '返回主菜单'
        dm_ui_select choice "$selection_range" || return 0
        case $choice in
            1)
                DM_CACHE_PUB_LOADED=no
                if [[ $v6_on == yes ]]; then dm_ui_run '本次操作未提交。' dm_ipv6_toggle off
                else dm_ui_run '本次操作未提交。' dm_ipv6_toggle on; fi ;;
            2)
                if [[ $gai_v4 == yes ]]; then dm_ui_run '优先级设置未完成。' dm_gai_set_prefer_ipv4 off
                else dm_ui_run '优先级设置未完成。' dm_gai_set_prefer_ipv4 on; fi ;;
            3) DM_CACHE_PUB_LOADED=no; dm_ui_run 'DNS 设置未完成。' dm_dns_configure ;;
            4)
                DM_CACHE_PUB_LOADED=no
                dm_ui_banner '网络分层诊断' 'Debian Manager'
                dm_diagnose_network || dm_warn '网络诊断未完成。'
                dm_ui_page_end; dm_pause ;;
            5)
                if [[ -z $dns_target ]]; then
                    dm_warn "$dns_hint"
                    dm_pause || return 0
                else
                    local confirm_rc=0
                    dm_confirm "${dns_action}？当前文件$(dm_dns_file_lock_status)。$(dm_dns_force_tcp_scope)" || confirm_rc=$?
                    case $confirm_rc in
                        0) dm_ui_run 'DNS 强制 TCP 设置未完成。' dm_dns_set_force_tcp "$dns_target" ;;
                        1) ;;
                        *) return 0 ;;
                    esac
                fi ;;
            6)
                dm_ui_banner '确认已应用的 IPv6 切换' 'Debian Manager'
                dm_tx_show_table
                printf '\n'
                dm_prompt id '输入待确认事务编号（留空返回）：' && [[ -n $id ]] || continue
                dm_ui_run '确认未完成。' dm_ipv6_confirm "$id" ;;
            0) return 0 ;;
        esac || { local rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
    done
}

# 模块 40_ssh
# SSH 管理：换钥、root 密码策略与监听端口。

dm_ssh_detect_unit() {
    if dm_service_active ssh.socket; then printf 'ssh.socket\n'
    elif dm_service_active ssh.service; then printf 'ssh.service\n'
    else dm_err '未发现活动的 ssh.service 或 ssh.socket。'; return 1
    fi
}

dm_ssh_trusted_path() {
    local path=$1 mode owner expected_owner=0
    if [[ -n ${DM_ROOT:-} ]]; then expected_owner=$EUID; fi
    while [[ $path != "${DM_ROOT:-}" && -n $path ]]; do
        [[ ! -L $path ]] || return 1
        mode=$(stat -c '%a' -- "$path") && owner=$(stat -c '%u' -- "$path") || return 1
        [[ $mode =~ ^[0-7]{3,4}$ && $owner == "$expected_owner" ]] && (( (8#$mode & 022) == 0 )) || return 1
        path=${path%/*}
    done
}

dm_ssh_include_patterns() {
    awk '
        tolower($0) ~ /^[[:blank:]]*include([[:blank:]]+|[[:blank:]]*=)/ {
            line=$0; sub(/^[[:blank:]]*[^[:blank:]=]+[[:blank:]=]+/, "", line)
            while (line!="" && line !~ /^#/) {
                if (line ~ /^"[^"]+"([[:blank:]]|$)/) { match(line,/^"[^"]+"/); item=substr(line,2,RLENGTH-2) }
                else if (line ~ /^[^[:blank:]"\047#]+([[:blank:]]|$)/) { match(line,/^[^[:blank:]"\047#]+/); item=substr(line,1,RLENGTH) }
                else exit 1
                if (item ~ /[\\~\t\r]/) exit 1
                print item; line=substr(line,RLENGTH+1); sub(/^[[:blank:]]+/, "", line)
            }
        }' "$1"
}

dm_ssh_scan_file() {
    local path=$1 depth=$2 file patterns pattern files child
    (( depth <= 16 )) || { dm_err "SSH Include 嵌套超出 16 层：$path"; return 1; }
    file=$(realpath -e -- "$path") || return 1
    [[ $file == "${DM_ROOT:-}/"* && -f $file && $file != *[$'\r\n\t']* ]] && dm_ssh_trusted_path "$file" ||
        { dm_err "SSH 配置文件的路径、属主或权限不安全：$path"; return 1; }
    [[ ! ${visiting[$file]+yes} ]] || { dm_err "SSH Include 存在循环：$file"; return 1; }
    if [[ ${visited[$file]+yes} ]]; then return 0; fi
    visiting[$file]=yes
    DM_SSH_CONFIG_FILES+=("$file")
    patterns=$(dm_ssh_include_patterns "$file") || { dm_err "无法解析 $file 中的 Include。"; return 1; }
    while IFS= read -r pattern; do
        [[ -n $pattern ]] || continue
        if [[ $pattern == /* ]]; then pattern="${DM_ROOT:-}$pattern"; else pattern="${DM_ROOT:-}/etc/ssh/$pattern"; fi
        files=$(compgen -G "$pattern" || true)
        [[ -n $files ]] || continue
        files=$(LC_ALL=C sort <<< "$files") || return 1
        while IFS= read -r child; do dm_ssh_scan_file "$child" "$((depth+1))" || return 1; done <<< "$files"
    done <<< "$patterns"
    unset 'visiting[$file]'
    visited[$file]=yes
}

dm_ssh_scan_includes() {
    local -A visited=() visiting=()
    DM_SSH_CONFIG_FILES=()
    dm_ssh_scan_file "${DM_ROOT:-}/etc/ssh/sshd_config" 0 || return 1
    printf '%s\n' "${DM_SSH_CONFIG_FILES[@]}"
}

dm_ssh_effective() {
    local user=$1 peer=127.0.0.1 local_ip=127.0.0.1 local_port=22 peer_port
    if [[ -n ${SSH_CONNECTION:-} ]]; then
        dm_ssh_session_family >/dev/null || return 1
        read -r peer peer_port local_ip local_port <<< "$SSH_CONNECTION"
    fi
    local context="user=$user,host=$peer,addr=$peer,laddr=$local_ip,lport=${2:-$local_port}"
    if (( $# >= 2 )); then shift 2; else shift; fi
    dm_ssh_config -C "$context" "$@"
}

dm_ssh_value() { awk -v key="$1" '$1==key {sub(/^[^[:space:]]+[[:space:]]+/, ""); print}' <<< "$2"; }

dm_ssh_expect() {
    local config=$1 key=$2 expected=$3 actual
    actual=$(dm_ssh_value "$key" "$config") || return 1
    if [[ $expected == prohibit-password && $actual == without-password ]]; then return 0; fi
    [[ $actual == "$expected" ]] || { dm_err "SSH 生效设置 $key 为「$actual」，应为「$expected」。"; return 1; }
}

dm_ssh_validate_config() { dm_run_quiet sshd -t -f "${DM_ROOT:-}/etc/ssh/sshd_config"; }

dm_ssh_reload() {
    local unit=$1 change_port=${2:-no} port ports
    if [[ $unit == ssh.socket && $change_port == yes ]]; then
        dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl daemon-reload || return 1
        if dm_service_active ssh.service; then
            dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl stop ssh.service ssh.socket &&
                dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl start ssh.socket || return 1
        else
            dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl restart ssh.socket || return 1
        fi
    elif dm_service_active ssh.service; then
        dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl reload ssh.service || return 1
    fi
    dm_service_active "$unit" || { dm_err "$unit 未保持运行。"; return 1; }
    if [[ $change_port == yes ]]; then
        shift 2
        ports=$(dm_ssh_ports) || return 1
        for port in "$@"; do
            grep -Fxq "$port" <<< "$ports" || { dm_err "未发现 SSH 正在监听 TCP $port。"; return 1; }
        done
    fi
}

dm_ssh_validate_and_reload() {
    dm_ssh_validate_config && dm_ssh_effective root >/dev/null && dm_ssh_reload "$@"
}

dm_ssh_list_listeners() {
    local family=${1:-} sockets= listeners= main_pid= bind_v6only=
    local -a ss_args=(-H -lntp)
    if [[ $family == 4 ]]; then ss_args=(-H -4 -lntp); elif [[ $family == 6 ]]; then ss_args=(-H -6 -lntp); fi
    listeners=$(LC_ALL=C ss "${ss_args[@]}") || return 1
    if dm_service_active ssh.socket; then
        sockets=$(dm_exec_close_lock_fd systemctl show -p Listen --value ssh.socket) || return 1
        bind_v6only=$(dm_exec_close_lock_fd systemctl show -p BindIPv6Only --value ssh.socket 2>/dev/null || true)
    fi
    if dm_service_active ssh.service; then main_pid=$(dm_exec_close_lock_fd systemctl show -p MainPID --value ssh.service 2>/dev/null || true); fi
    awk -v sockets="$sockets" -v mpid="$main_pid" -v family="$family" -v v6only="$bind_v6only" '
        BEGIN {
            count=split(sockets,fields,/[[:space:]]+/)
            for(i=1;i<count;i++) if(fields[i+1]=="(Stream)") {
                bind=fields[i]; port=bind; sub(/^.*:/,"",port)
                configured_bind[bind]=1
                if (bind ~ /^\[::\]:/ && v6only!="ipv6-only") {
                    configured_bind["0.0.0.0:" port]=1
                    configured_bind["*:" port]=1
                }
                if (family=="4") {
                    if (bind ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+:/) sock4[port]=bind
                    else if (bind ~ /^\[::\]:/ && v6only!="ipv6-only") sock4[port]=bind
                }
            }
        }
        {
            addr=$4; port=addr; sub(/^.*:/,"",port); is_sshd=0
            if (port ~ /^[0-9]+$/ && port>=1 && port<=65535) {
                if ($0 ~ /"systemd"/ && (addr in configured_bind)) is_sshd=1
                else if (mpid ~ /^[1-9][0-9]*$/ && $0 ~ /pid=[0-9]+/) {
                    if ($0 ~ ("pid=" mpid "([^0-9]|$)")) is_sshd=1
                } else if ($0 ~ /"sshd"|"sshd-session"/) is_sshd=1
                if (is_sshd && !seen[addr]++) { print addr "\t" port; emitted=1 }
            }
        }
        END {
            if (!emitted && family=="4") {
                for (p in sock4) print sock4[p] "\t" p
            }
        }
    ' <<< "$listeners"
}

dm_ssh_ports() {
    local output
    output=$(dm_ssh_list_listeners | awk -F'\t' '!seen[$2]++ {print $2}') || return 1
    [[ -n $output ]] || { dm_err '未能确认 SSH 的实际监听端口。'; return 1; }
    printf '%s\n' "$output"
}

dm_ssh_key_dir() { printf '%s/root/.ssh\n' "${DM_ROOT:-}"; }

dm_ssh_fingerprint() {
    local result
    result=$(ssh-keygen -E sha256 -lf "$1") || return 1
    awk '$2 ~ /^SHA256:[A-Za-z0-9+\/]+=?$/ {print $2; found=1} END {exit !found}' <<< "$result"
}

dm_ssh_authorize() {
    local auth=$1 keys=$2 line identity fingerprints= existing= changed=no
    if [[ -f $auth ]]; then
        existing=$(<"$auth")
        if [[ -n $existing ]]; then fingerprints=$(dm_ssh_fingerprint "$auth" 2>/dev/null) || fingerprints=; fi
    fi
    while IFS= read -r line || [[ -n $line ]]; do
        [[ $line =~ [^[:blank:]] ]] || continue
        [[ $line =~ ^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521))[[:blank:]]+[A-Za-z0-9+/]+={0,2}([[:blank:]]+[^[:cntrl:]]*)?$ ]] ||
            { dm_err '公钥格式无效。请粘贴 OpenSSH 格式的 Ed25519、RSA 或 ECDSA 公钥。'; return 1; }
        identity=$(dm_ssh_fingerprint <(printf '%s\n' "$line")) || { dm_err 'ssh-keygen 未通过公钥校验。'; return 1; }
        if [[ $'\n'$fingerprints$'\n' == *$'\n'"$identity"$'\n'* ]]; then changed=yes; continue; fi
        existing="${existing:+$existing$'\n'}$line"
        fingerprints+=$'\n'"$identity"
        changed=yes
    done <<< "$keys"
    [[ $changed == yes ]] || { dm_err '没有提供公钥。'; return 1; }
    printf '%s\n' "$existing" | dm_atomic_write "$auth" - 0600
}

dm_ssh_key_home() {
    local dir=$1 auth=$2
    dm_ssh_trusted_path "${dir%/*}" || return 1
    [[ ! -L $dir && ! -L $auth && ( ! -e $auth || -f $auth ) ]] || { dm_err 'root 密钥目录或授权文件存在不安全的路径。'; return 1; }
    if [[ -d $dir ]]; then dm_ssh_trusted_path "$dir" || return 1; else mkdir -m 700 -- "$dir" || return 1; fi
    if [[ -f $auth ]]; then dm_ssh_trusted_path "$auth" || return 1; fi
    chmod 700 -- "$dir"
}

# 置顶 Include 独立匹配 root。副本放在 sshd_config.d 的子目录，避免默认通配 Include 重读。
dm_ssh_write_root_policy() {
    local state=$1 root_login=$2 main="${DM_ROOT:-}/etc/ssh/sshd_config" dir policy body preserved=
    dir="${DM_ROOT:-}/etc/ssh/sshd_config.d/debian-manager"
    policy="$dir/00-debian-mgr-auth.conf"
    [[ ! -L $main && ! -L $dir && ! -L ${dir%/*} && ! -L $policy ]] || return 1
    if [[ -f $policy ]]; then
        dm_ssh_trusted_path "$policy" && grep -Fxq '# 由 Debian Manager 管理。' "$policy" || return 1
        case $state in
            key) preserved=$(awk '$1=="PasswordAuthentication" || $1=="KbdInteractiveAuthentication"' "$policy") || return 1 ;;
            password-*) preserved=$(awk '$1=="PubkeyAuthentication"' "$policy") || return 1 ;;
        esac
    fi
    body=$(dm_remove_managed_block "$main" 'SSH ROOT INCLUDE') || return 1
    mkdir -p -- "$dir" || return 1
    dm_tx_add_file "$policy" || return 1
    {
        printf '# 由 Debian Manager 管理。\nMatch User root\n    PermitRootLogin %s\n' "$root_login"
        if [[ -n $preserved ]]; then printf '%s\n' "$preserved"; fi
        case $state in
            key) printf '    PubkeyAuthentication yes\n' ;;
            password-on) printf '    PasswordAuthentication yes\n' ;;
            password-off) printf '    PasswordAuthentication no\n    KbdInteractiveAuthentication no\n' ;;
            *) return 1 ;;
        esac
    } | dm_atomic_write "$policy" || return 1
    printf '# BEGIN DEBIAN-MANAGER SSH ROOT INCLUDE\nInclude sshd_config.d/debian-manager/00-debian-mgr-auth.conf\n# END DEBIAN-MANAGER SSH ROOT INCLUDE\n%s\n' "$body" |
        dm_atomic_write "$main"
}

dm_ssh_check_auth_source() {
    local config=$1 paths methods users
    paths=" $(dm_ssh_value authorizedkeysfile "$config") "
    [[ $paths == *' .ssh/authorized_keys '* || $paths == *' %h/.ssh/authorized_keys '* || $paths == *' /root/.ssh/authorized_keys '* ]] ||
        { dm_err '当前 SSH 策略未读取 /root/.ssh/authorized_keys。请先核对自定义 AuthorizedKeysFile。'; return 1; }
    users=$(dm_ssh_value allowusers "$config")
    [[ -z $users || " $users " == *' root '* ]] && [[ -z $(dm_ssh_value denyusers "$config")$(dm_ssh_value allowgroups "$config")$(dm_ssh_value denygroups "$config") ]] ||
        { dm_err '存在 SSH 用户或组限制，无法确认 root 公钥可用。'; return 1; }
    methods=$(dm_ssh_value authenticationmethods "$config")
    [[ $methods == any || $methods == publickey || $methods == *' publickey '* ]] ||
        { dm_err '当前 SSH 策略要求组合认证，请先确认新公钥可独立登录。'; return 1; }
}

dm_ssh_add_key_locked() {
    local method=$1 unit main dir auth id effective old_login actual base public identity keys changed=no policy='沿用现有策略'
    local -a options=()
    case $method in ed25519) options=(-t ed25519) ;; rsa) options=(-t rsa -b 4096) ;; *) return 1 ;; esac
    main="${DM_ROOT:-}/etc/ssh/sshd_config"
    dir=$(dm_ssh_key_dir); auth="$dir/authorized_keys"
    unit=$(dm_ssh_detect_unit) && dm_ssh_scan_includes >/dev/null && dm_ssh_validate_config && effective=$(dm_ssh_effective root) || return 1
    dm_ssh_check_auth_source "$effective" && dm_ssh_key_home "$dir" "$auth" || return 1
    old_login=$(dm_ssh_value permitrootlogin "$effective")
    case $old_login in
        yes|prohibit-password|without-password) ;;
        no) old_login=prohibit-password; changed=yes ;;
        *) dm_err 'PermitRootLogin 含特殊限制，请先核对当前认证策略。'; return 1 ;;
    esac
    if [[ $(dm_ssh_value pubkeyauthentication "$effective") != yes ]]; then changed=yes; fi
    dm_tx_begin 'SSH 授权公钥' "$auth" "$main" || return 1
    id=$DM_TX_ID
    if [[ $changed == yes ]] && ! dm_tx_add_callback dm_ssh_validate_and_reload "$unit"; then dm_tx_discard "$id"; return 1; fi
    base="debian-manager-$id-$method"
    if ! dm_tx_add_file "$dir/$base" || ! dm_tx_add_file "$dir/$base.pub" || ! dm_tx_add_file "$DM_STATE_DIR/ssh-rotation-current"; then
        dm_tx_discard "$id"; return 1
    fi
    if ! (umask 077; dm_run_quiet ssh-keygen -q "${options[@]}" -N '' -C "$base" -f "$dir/$base") ||
        ! chmod 600 -- "$dir/$base" "$dir/$base.pub" || ! identity=$(dm_ssh_fingerprint "$dir/$base.pub"); then dm_tx_fail "$id"; return 1; fi
    public="$dir/$base.pub"
    keys=$(<"$public")
    if ! printf '%s\n' "$base" | dm_atomic_write "$DM_STATE_DIR/ssh-rotation-current" - 0600; then dm_tx_fail "$id"; return 1; fi
    if ! dm_ssh_authorize "$auth" "$keys"; then dm_tx_fail "$id"; return 1; fi
    if [[ $changed == yes ]]; then
        if ! dm_ssh_write_root_policy key "$old_login" || ! dm_ssh_validate_config || ! actual=$(dm_ssh_effective root) ||
            ! dm_ssh_expect "$actual" pubkeyauthentication yes || ! dm_ssh_expect "$actual" permitrootlogin "$old_login" ||
            ! dm_ssh_reload "$unit"; then dm_tx_fail "$id"; return 1; fi
        policy='已更新并验证 root 公钥认证配置'
    fi
    if ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    dm_ui_section 'SSH 公钥配置结果'
    dm_ui_kv '授权文件' "$auth"
    dm_ui_kv '策略同步' "$policy"
    dm_ui_kv '备份事务' "$id"
    dm_ui_kv '私钥路径' "$dir/$base"
    dm_ui_kv '公钥指纹' "$identity"
    dm_ok '新公钥已追加。请安全下载私钥，并用它在新窗口登录 root 后执行换钥第 2 步。'
}

dm_ssh_rotate_prepare() {
    [[ $1 == ed25519 || $1 == rsa ]] && dm_require_root && dm_require_supported_debian && dm_with_lock dm_ssh_add_key_locked "$1"
}

dm_ssh_rotation_key() {
    local file="${DM_ROOT:-}/var/lib/debian-manager/ssh-rotation-current" dir name
    dir=$(dm_ssh_key_dir)
    [[ -f $file && ! -L $file ]] || { dm_err '请先执行换钥第 1 步。'; return 1; }
    name=$(<"$file")
    [[ $name =~ ^debian-manager-[0-9]{8}T[0-9]{6}Z-[A-Za-z0-9]{8}-(ed25519|rsa)$ && -f $dir/$name.pub && -f $dir/$name ]] &&
        dm_ssh_trusted_path "$dir/$name" && dm_ssh_trusted_path "$dir/$name.pub" || return 1
    printf '%s\n' "$dir/$name.pub"
}

dm_ssh_only_root_policy() {
    cat <<'DM_SSH_POLICY'
# BEGIN DEBIAN-MANAGER SSH ONLY ROOT
AllowUsers root
AuthenticationMethods publickey
PubkeyAuthentication yes
AuthorizedKeysFile /root/.ssh/authorized_keys
AuthorizedKeysCommand none
AuthorizedPrincipalsFile none
AuthorizedPrincipalsCommand none
TrustedUserCAKeys none
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitEmptyPasswords no
PermitRootLogin prohibit-password
HostbasedAuthentication no
GSSAPIAuthentication no
KerberosAuthentication no
StrictModes yes
# END DEBIAN-MANAGER SSH ONLY ROOT
DM_SSH_POLICY
}

dm_ssh_sanitize_auth() {
    awk '
        BEGIN {
            split("allowusers allowgroups denyusers denygroups authenticationmethods pubkeyauthentication authorizedkeysfile authorizedkeyscommand authorizedkeyscommanduser authorizedprincipalsfile authorizedprincipalscommand authorizedprincipalscommanduser trustedusercakeys passwordauthentication kbdinteractiveauthentication challengeresponseauthentication permitemptypasswords permitrootlogin hostbasedauthentication gssapiauthentication kerberosauthentication strictmodes", keys)
            for (i in keys) conflicts[keys[i]]=1
        }
        /^# BEGIN DEBIAN-MANAGER SSH (ONLY ROOT|ROOT INCLUDE)$/ { inside=1; next }
        /^# END DEBIAN-MANAGER SSH (ONLY ROOT|ROOT INCLUDE)$/ { inside=0; next }
        !inside {
            text=$0; sub(/^[[:blank:]]+/, "", text); split(text, fields, /[[:blank:]=]+/)
            if (conflicts[tolower(fields[1])]) printf "# DEBIAN-MANAGER SSH replaced: "
            print
        }
        END { if (inside) exit 1 }' "$1"
}

dm_ssh_verify_only_root() {
    local login effective
    for login in root nobody; do
        effective=$(dm_ssh_effective "$login") || return 1
        dm_ssh_expect "$effective" allowusers root && dm_ssh_expect "$effective" authenticationmethods publickey &&
            dm_ssh_expect "$effective" pubkeyauthentication yes && dm_ssh_expect "$effective" passwordauthentication no &&
            dm_ssh_expect "$effective" kbdinteractiveauthentication no && dm_ssh_expect "$effective" permitrootlogin prohibit-password &&
            dm_ssh_expect "$effective" authorizedkeysfile /root/.ssh/authorized_keys && dm_ssh_expect "$effective" authorizedkeyscommand none &&
            dm_ssh_expect "$effective" trustedusercakeys none || return 1
    done
}

dm_ssh_rotate_activate_locked() {
    local public=$1 fp=$2 auth unit id file staged current content
    auth="$(dm_ssh_key_dir)/authorized_keys"
    current=$(dm_ssh_rotation_key) && [[ $current == "$public" && $(dm_ssh_fingerprint "$public") == "$fp" ]] || return 1
    dm_ssh_fingerprint "$auth" | grep -Fx "$fp" >/dev/null || { dm_err '待换入的公钥已不在授权文件中。'; return 1; }
    unit=$(dm_ssh_detect_unit) && dm_ssh_validate_config && dm_ssh_scan_includes >/dev/null || return 1
    dm_tx_begin 'SSH 仅 root 新密钥登录' "$auth" "$DM_STATE_DIR/ssh-rotation-active" || return 1
    id=$DM_TX_ID
    for file in "${DM_SSH_CONFIG_FILES[@]}"; do
        if ! content=$(dm_ssh_sanitize_auth "$file"); then dm_tx_discard "$id"; return 1; fi
        if [[ $file == "${DM_SSH_CONFIG_FILES[0]}" ]]; then content="$(dm_ssh_only_root_policy)"$'\n'"$content"; fi
        if [[ $content == "$(<"$file")" ]]; then continue; fi
        if [[ $file != "${DM_ROOT:-}/etc/ssh/"* ]] || ! dm_tx_add_file "$file"; then
            dm_err "检测到需调整的共享 SSH 配置，请先处理 $file。"
            dm_tx_discard "$id"; return 1
        fi
        if ! staged=$(mktemp "$DM_TX_DIR/ssh-config.XXXXXXXX") || ! printf '%s\n' "$content" > "$staged" ||
            ! printf '%s\t%s\n' "$staged" "$file" >> "$DM_TX_DIR/ssh-writes.tsv"; then dm_tx_discard "$id"; return 1; fi
    done
    if ! dm_tx_add_callback dm_ssh_validate_and_reload "$unit"; then
        dm_tx_discard "$id"; return 1
    fi
    if [[ -f $DM_TX_DIR/ssh-writes.tsv ]]; then
        while IFS=$'\t' read -r staged file; do
            if ! dm_atomic_write "$file" "$staged"; then dm_tx_fail "$id"; return 1; fi
        done < "$DM_TX_DIR/ssh-writes.tsv"
    fi
    if ! dm_atomic_write "$auth" "$public" 0600 || ! dm_ssh_validate_config || ! dm_ssh_verify_only_root || ! dm_ssh_reload "$unit" ||
        ! printf '%s\n' "$public" | dm_atomic_write "$DM_STATE_DIR/ssh-rotation-active" - 0600 || ! dm_tx_commit "$id"; then
        dm_tx_fail "$id"; return 1
    fi
    dm_ui_section 'SSH 仅 root 新密钥结果'
    dm_ui_kv '服务单元' "$unit"
    dm_ui_kv '认证方式' '仅 root 公钥'
    dm_ui_kv '授权指纹' "$fp"
    dm_ui_kv '备份事务' "$id"
    dm_ok '已切换为仅 root 新密钥登录。'
}

dm_ssh_rotate_activate() {
    local public fp
    dm_require_root && dm_require_supported_debian || return 1
    public=$(dm_ssh_rotation_key) && fp=$(dm_ssh_fingerprint "$public") || return 1
    dm_confirm '已在新窗口用此密钥登录？继续将关闭密码、旧公钥和其他账号的 SSH 登录。' || { dm_ui_cancel 1; return; }
    dm_with_lock dm_ssh_rotate_activate_locked "$public" "$fp"
}

dm_ssh_rotate_cleanup_locked() {
    local id public keep dir file
    local -a old=()
    dm_tx_no_pending || return 1
    keep=$(dm_ssh_rotation_key) || return 1
    [[ -r $DM_STATE_DIR/ssh-rotation-active && $(<"$DM_STATE_DIR/ssh-rotation-active") == "$keep" ]] &&
        cmp -s -- "$(dm_ssh_key_dir)/authorized_keys" "$keep" || { dm_err '请先完成换钥第 2 步。'; return 1; }
    dm_ssh_verify_only_root || return 1
    dir=$(dm_ssh_key_dir)
    for public in "$dir"/debian-manager-*.pub; do
        [[ -f $public && $public != "$keep" && ${public##*/} =~ ^debian-manager-[0-9]{8}T[0-9]{6}Z-[A-Za-z0-9]{8}-(ed25519|rsa)\.pub$ ]] || continue
        dm_ssh_trusted_path "$public" && dm_ssh_trusted_path "${public%.pub}" && dm_ssh_fingerprint "$public" >/dev/null || return 1
        old+=("$public" "${public%.pub}")
    done
    if (( ${#old[@]} == 0 )); then
        dm_ui_section 'SSH 旧密钥清理结果'
        dm_ui_kv '已移除文件' '0 个'
        dm_ui_kv '保留公钥' "$keep"
        dm_ok '没有旧的受管密钥需要清理。'
        return 0
    fi
    dm_ui_section '待清理的旧受管密钥'
    printf '    %s\n' "${old[@]}"
    dm_confirm '已重新验证新密钥登录，清理上述旧密钥文件？' DELETE-OLD-KEYS || { dm_ui_cancel 1; return; }
    dm_tx_begin 'SSH 清理旧受管密钥' "${old[@]}" || return 1
    id=$DM_TX_ID
    for file in "${old[@]}"; do if ! rm -f -- "$file"; then dm_tx_fail "$id"; return 1; fi; done
    if ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    dm_ui_section 'SSH 旧密钥清理结果'
    dm_ui_kv '已移除文件' "${#old[@]} 个"
    dm_ui_kv '保留公钥' "$keep"
    dm_ui_kv '备份事务' "$id"
    dm_ok '旧受管密钥已从 root 密钥目录移除。'
}

dm_ssh_rotate_cleanup() { dm_require_root && dm_require_supported_debian && dm_with_lock dm_ssh_rotate_cleanup_locked; }

dm_ssh_change_root_password() {
    dm_require_root && dm_require_supported_debian || return 1
    dm_log '输入新 root 密码。'
    passwd root || return "$?"
    dm_ui_section 'root 密码修改结果'
    dm_ui_kv '账号' 'root'
    dm_ok 'root 密码已更新。'
}

dm_ssh_password_locked() {
    local state=$1 main="${DM_ROOT:-}/etc/ssh/sshd_config" unit id old new login status account auth expected methods updated= state_label=已关闭
    unit=$(dm_ssh_detect_unit) && dm_ssh_validate_config && dm_ssh_scan_includes >/dev/null && old=$(dm_ssh_effective root) || return 1
    if [[ $state == on ]]; then
        status=$(LC_ALL=C passwd -S root) || return 1
        read -r account status _ <<< "$status"
        [[ $account == root && $status == P ]] || { dm_err 'root 密码未设置或已锁定。先选「修改 root 密码」，再启用登录。'; return 1; }
        methods=" $(dm_ssh_value authenticationmethods "$old") "
        if [[ $methods != ' any ' && $methods != *' password '* ]]; then
            if [[ $methods != ' publickey ' || -L $main ]] || ! dm_remove_managed_block "$main" 'SSH ONLY ROOT' >/dev/null ||
                ! updated=$(awk '
                    /^# BEGIN DEBIAN-MANAGER SSH ONLY ROOT$/ { managed=1 }
                    /^# END DEBIAN-MANAGER SSH ONLY ROOT$/ { managed=0 }
                    managed && $0=="AuthenticationMethods publickey" { $0="AuthenticationMethods any"; changed++ }
                    { print }
                    END { if (changed!=1) exit 1 }
                ' "$main"); then
                dm_err '现有 AuthenticationMethods 不允许仅用密码登录。请先核对管理员设置的认证策略。'
                return 1
            fi
        fi
        login=yes expected=yes state_label=已开启
    else
        auth="$(dm_ssh_key_dir)/authorized_keys"
        dm_ssh_check_auth_source "$old" && dm_ssh_trusted_path "$auth" && dm_ssh_fingerprint "$auth" >/dev/null &&
            dm_ssh_expect "$old" pubkeyauthentication yes || { dm_err '关闭密码前须确认 root 的有效公钥及其登录策略。'; return 1; }
        login=prohibit-password expected=no
    fi
    dm_tx_begin 'SSH root 密码登录' "$main" || return 1
    id=$DM_TX_ID
    if ! dm_tx_add_callback dm_ssh_validate_and_reload "$unit"; then
        dm_tx_discard "$id"; return 1
    fi
    if { [[ -n $updated ]] && ! printf '%s\n' "$updated" | dm_atomic_write "$main"; } ||
        ! dm_ssh_write_root_policy "password-$state" "$login" || ! dm_ssh_validate_config || ! new=$(dm_ssh_effective root) ||
        ! dm_ssh_expect "$new" passwordauthentication "$expected" || ! dm_ssh_expect "$new" permitrootlogin "$login" ||
        ! dm_ssh_expect "$new" pubkeyauthentication "$(dm_ssh_value pubkeyauthentication "$old")" ||
        { [[ -n $updated ]] && ! dm_ssh_expect "$new" authenticationmethods any; } ||
        { [[ $state == off ]] && ! dm_ssh_expect "$new" kbdinteractiveauthentication no; } || ! dm_ssh_reload "$unit"; then
        dm_tx_fail "$id"; return 1
    fi
    if ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    local access_rules= directive rule_val
    if [[ $state == on ]]; then
        for directive in allowusers denyusers allowgroups denygroups; do
            rule_val=$(dm_ssh_value "$directive" "$new" | awk '{printf "%s%s", (NR>1?" ":""), $0}')
            if [[ -z $rule_val ]] || [[ $directive == allowusers && $rule_val == root ]]; then continue; fi
            access_rules+="${access_rules:+；}${directive}=${rule_val}"
        done
    fi
    dm_ui_section 'SSH 密码登录结果'
    dm_ui_kv '服务单元' "$unit"
    dm_ui_kv '密码认证' "root $state_label"
    if [[ -n $access_rules ]]; then dm_ui_kv '访问规则' "${DM_C_YELLOW:-}${access_rules}${DM_C_RESET:-}"; fi
    dm_ui_kv '备份事务' "$id"
    if [[ $state == off ]]; then dm_ok 'root 密码登录已关闭，当前仅允许密钥登录。'
    elif [[ -n $access_rules ]]; then dm_warn 'root 密码认证选项已启用；检测到 SSH 用户/组访问规则，请核对其允许 root 登录并在新窗口实测。'
    else dm_ok 'root 密码认证选项已启用，请在新窗口实测登录。'; fi
}

dm_ssh_set_root_password_login() {
    [[ $1 == on || $1 == off ]] && dm_require_root && dm_require_supported_debian && dm_with_lock dm_ssh_password_locked "$1"
}

dm_ssh_service_port_content() {
    local main=$1 port=$2 old=$3 content effective preview listening address binding family prior
    local -a extra=()
    [[ ! -L $main ]] || { dm_err 'SSH 主配置是软链接，请先确认应修改的实际文件。'; return 1; }
    content=$(dm_remove_managed_block "$main" 'SSH PORTS') && effective=$(dm_ssh_effective root) || return 1
    # sshd -T 将隐式监听也展开成带端口的地址。用 -p 预览来区分显式绑定。
    preview=$(dm_ssh_effective root '' -p "$port") || return 1
    listening=$(dm_ssh_value listenaddress "$preview") || return 1
    while IFS= read -r binding; do
        [[ -n $binding ]] || continue
        if [[ ! $binding =~ ^(\[[^]]+\]|[^:[:space:]]+):([0-9]+)$ ]]; then
            dm_err "无法安全为 ListenAddress $binding 追加新端口，请先手动调整配置。"
            return 1
        fi
        [[ ${BASH_REMATCH[2]} != "$port" ]] || continue
        address=${BASH_REMATCH[1]}
        family=${address#\[}; family=${family%\]}
        dm_address_family "$family" >/dev/null || { dm_err "无法安全追加监听地址：$address"; return 1; }
        if [[ $'\n'$listening$'\n' != *$'\n'"$address:$port"$'\n'* ]]; then extra+=("ListenAddress $address:$port"); fi
    done <<< "$listening"
    prior=$(awk '
        /^# BEGIN DEBIAN-MANAGER SSH PORTS$/ { block=1; next }
        /^# END DEBIAN-MANAGER SSH PORTS$/ { block=0 }
        block && $1=="ListenAddress" { print }
    ' "$main") || return 1
    printf '# BEGIN DEBIAN-MANAGER SSH PORTS\n'
    {
        printf '%s\n' "$port" "$old"
        dm_ssh_value port "$effective"
    } | awk '/^[0-9]+$/ && !seen[$0]++ { print "Port " $0 }' || return 1
    printf '%s\n' "$prior" "${extra[@]}" | awk 'NF && !seen[$0]++' || return 1
    printf '# END DEBIAN-MANAGER SSH PORTS\n%s\n' "$content"
}

dm_ssh_set_port_locked() {
    local port=$1 main="${DM_ROOT:-}/etc/ssh/sshd_config" unit old occupied id dropin content binding socket_list jail jail_running=no
    local firewall_result='UFW 未运行' jail_result='无受管 sshd 配置' DM_UFW_LAST_OUT=
    local -a bindings=() files=() old_ports=()
    unit=$(dm_ssh_detect_unit) && old=$(dm_ssh_ports) && dm_ssh_scan_includes >/dev/null && dm_ssh_validate_config || return 1
    if grep -Fxq "$port" <<< "$old"; then
        dm_ui_section 'SSH 端口配置结果'
        dm_ui_kv '服务单元' "$unit"
        dm_ui_kv '当前监听' "TCP ${old//$'\n'/, }"
        dm_ok "SSH 已监听 $port，无需重复操作。"
        return 0
    fi
    occupied=$(LC_ALL=C ss -H -lntp "( sport = :$port )") || return 1
    [[ -z $occupied ]] || { dm_err "TCP 端口 $port 已被占用。"; return 1; }
    mapfile -t old_ports <<< "$old"
    files=("$main")
    if [[ $unit == ssh.socket ]]; then
        dropin="${DM_ROOT:-}/etc/systemd/system/ssh.socket.d/99-debian-mgr-port.conf"
        if [[ -e $dropin || -L $dropin ]]; then
            [[ ! -L $dropin ]] && grep -Fxq '# 由 Debian Manager 管理。' "$dropin" ||
                { dm_err "受管路径已用于其他配置：$dropin"; return 1; }
        fi
        socket_list=$(dm_exec_close_lock_fd systemctl show -p Listen --value ssh.socket) || return 1
        content=$(awk '{for(i=1;i<NF;i++) if($(i+1)=="(Stream)") print $i}' <<< "$socket_list") || return 1
        [[ -n $content ]] || return 1
        mapfile -t bindings <<< "$content"
        files+=("$dropin")
    else
        content=$(dm_ssh_service_port_content "$main" "$port" "$old") || return 1
    fi
    jail=$(dm_fail2ban_ssh_jail_file) || return 1
    if [[ -f $jail && ! -L $jail ]] && command -v fail2ban-client >/dev/null && grep -Fxq '# 由 Debian Manager 管理。' "$jail"; then
        files+=("$jail")
        if dm_fail2ban_running; then jail_running=yes; fi
    else
        jail=
        if command -v fail2ban-client >/dev/null && dm_fail2ban_running; then dm_fail2ban_check_external_ssh_port "$port"; fi
    fi
    dm_tx_begin 'SSH 新监听端口' "${files[@]}" || return 1
    id=$DM_TX_ID
    if ! dm_ssh_stage_port_firewall || ! dm_tx_add_callback dm_ssh_validate_and_reload "$unit" yes "${old_ports[@]}" ||
        { [[ $jail_running == yes ]] && ! dm_tx_add_callback timeout 15 fail2ban-client reload; }; then
        dm_tx_discard "$id"; return 1
    fi
    if [[ $DM_SSH_PORT_UFW == active ]]; then
        if ! dm_ufw_prepend_rule allow in "$port/tcp" || ! dm_ufw_verify_ssh active "$port"; then dm_tx_fail "$id"; return 1; fi
        firewall_result="已核对 UFW 入站规则 TCP $port（连通性待验证）"
    fi
    if [[ -n $jail ]]; then
        if ! dm_fail2ban_append_ssh_port "$jail" "$port"; then dm_tx_fail "$id"; return 1; fi
        jail_result='已更新受管 sshd 配置，服务未运行'
        if [[ $jail_running == yes ]]; then jail_result='已更新受管 sshd 配置并重载 Fail2Ban'; fi
    fi
    if [[ $unit == ssh.socket ]]; then
        if ! mkdir -p -- "${dropin%/*}" || ! {
            printf '# 由 Debian Manager 管理。\n[Socket]\nListenStream=\n'
            for binding in "${bindings[@]}"; do
                printf 'ListenStream=%s\n' "$binding"
                if [[ $binding == *:* ]]; then printf 'ListenStream=%s:%s\n' "${binding%:*}" "$port"
                else printf 'ListenStream=%s\n' "$port"; fi
            done
        } | awk '!seen[$0]++' | dm_atomic_write "$dropin"; then dm_tx_fail "$id"; return 1; fi
    elif ! printf '%s\n' "$content" | dm_atomic_write "$main"; then
        dm_tx_fail "$id"; return 1
    fi
    if ! dm_ssh_validate_and_reload "$unit" yes "$port" "${old_ports[@]}" ||
        { [[ $jail_running == yes ]] && ! dm_run_quiet dm_exec_close_lock_fd timeout 15 fail2ban-client reload; } || ! dm_tx_commit "$id"; then
        dm_tx_fail "$id"; return 1
    fi
    dm_ui_section 'SSH 端口配置结果'
    dm_ui_kv '服务单元' "$unit" 16
    dm_ui_kv '新增端口' "TCP $port" 16
    dm_ui_kv '保留旧端口' "TCP ${old//$'\n'/, }" 16
    dm_ui_kv '防火墙联动' "$firewall_result" 16
    dm_ui_kv 'Fail2Ban 联动' "$jail_result" 16
    dm_ui_kv '备份事务' "$id" 16
    dm_ok "已新增监听 TCP $port，旧端口保持保留。验证新端口可以登录后，可手动移除旧监听和 UFW 放行规则。"
}

dm_ssh_stage_port_firewall() {
    DM_SSH_PORT_UFW=inactive
    if [[ -f ${DM_ROOT:-}/etc/default/ufw ]] && command -v ufw >/dev/null; then
        DM_SSH_PORT_UFW=$(dm_ufw_runtime) || return 1
        if [[ $DM_SSH_PORT_UFW == active ]]; then dm_ufw_snapshot_rules || return 1; fi
    fi
}

dm_ssh_set_port() {
    local port
    port=$(dm_parse_uint "${1:-}" 1 65535) || { dm_err 'SSH 端口须为 1 至 65535 的十进制整数。'; return 1; }
    dm_require_root && dm_require_supported_debian && dm_with_lock dm_ssh_set_port_locked "$port"
}

dm_ssh_show_policy() {
    local config val file
    dm_ui_section 'SSH 运行状态'
    dm_detect_ssh_state
    dm_ui_section 'root 生效策略'
    if config=$(dm_ssh_effective root 2>/dev/null); then
        val=$(awk '$1=="port" {print $2}' <<< "$config" | paste -sd ', ' -)
        dm_ui_kv '配置端口' "${val:-未知}"
        val=$(awk '$1=="listenaddress" {print $2}' <<< "$config" | paste -sd ', ' -)
        dm_ui_kv '监听地址' "${val:-默认}"
        val=$(dm_ssh_value permitrootlogin "$config")
        case $val in
            prohibit-password|without-password|no) dm_ui_kv 'root 登录' "${DM_C_GREEN:-}${val}${DM_C_RESET:-}" ;;
            yes) dm_ui_kv 'root 登录' "${DM_C_YELLOW:-}${val}${DM_C_RESET:-}" ;;
            *) dm_ui_kv 'root 登录' "${val:-未知}" ;;
        esac
        val=$(dm_ssh_value pubkeyauthentication "$config")
        if [[ $val == yes ]]; then dm_ui_kv '公钥认证' "${DM_C_GREEN:-}${val}${DM_C_RESET:-}"
        else dm_ui_kv '公钥认证' "${DM_C_YELLOW:-}${val:-未知}${DM_C_RESET:-}"; fi
        val=$(dm_ssh_value passwordauthentication "$config")
        if [[ $val == no ]]; then dm_ui_kv '密码认证' "${DM_C_GREEN:-}${val}${DM_C_RESET:-}"
        else dm_ui_kv '密码认证' "${DM_C_YELLOW:-}${val:-未知}${DM_C_RESET:-}"; fi
        val=$(dm_ssh_value kbdinteractiveauthentication "$config")
        if [[ $val == no ]]; then dm_ui_kv '键盘交互' "${DM_C_GREEN:-}${val}${DM_C_RESET:-}"
        else dm_ui_kv '键盘交互' "${DM_C_YELLOW:-}${val:-未知}${DM_C_RESET:-}"; fi
        val=$(dm_ssh_value authenticationmethods "$config")
        if [[ -n $val && $val != any ]]; then dm_ui_kv '认证方式' "$val"; fi
        val=$(dm_ssh_value allowusers "$config")
        if [[ -n $val ]]; then dm_ui_kv '允许用户' "$val"; fi
        val=$(dm_ssh_value authorizedkeysfile "$config")
        if [[ -n $val ]]; then dm_ui_kv '公钥路径' "$val"; fi
    else
        dm_warn '读取 root 生效策略需要访问 SSH 主机密钥。'
    fi
    dm_ui_section '配置文件 (Include 顺序)'
    while IFS= read -r file; do
        [[ -n $file ]] && printf '    %s%s%s\n' "${DM_C_DIM:-}" "$file" "${DM_C_RESET:-}"
    done < <(dm_ssh_scan_includes)
}

dm_ssh_menu() {
    local selection value ssh_disp cfg permit pw kbd methods pw_on
    while :; do
        ssh_disp=$(dm_menu_ssh_summary)
        pw_on=no
        if cfg=$(dm_ssh_effective root 2>/dev/null) || cfg=$(dm_ssh_config 2>/dev/null); then
            permit=$(dm_ssh_value permitrootlogin "$cfg")
            pw=$(dm_ssh_value passwordauthentication "$cfg")
            kbd=$(dm_ssh_value kbdinteractiveauthentication "$cfg")
            methods=$(dm_ssh_value authenticationmethods "$cfg")
            if [[ $permit == yes && $methods != publickey && ( $pw == yes || $kbd == yes ) ]]; then
                pw_on=yes
            fi
        fi

        dm_ui_banner 'SSH 登录与安全加固' 'Debian Manager'
        dm_ui_status_strip "SSH: ${ssh_disp}"
        printf '\n'
        dm_ui_item 1 '换钥 1 · 生成新密钥' '生成并追加受管新密钥'
        dm_ui_item 2 '换钥 2 · 切换新密钥' '仅允许 root 使用新密钥登录'
        dm_ui_item 3 '换钥 3 · 清理旧密钥' '移除上一轮受管旧密钥'
        if [[ $pw_on == yes ]]; then
            dm_ui_item 4 '关闭 root 密码登录' '禁用密码，仅允许密钥登录'
        else
            dm_ui_item 4 '开启 root 密码登录' '允许 root 通过密码远程登录'
        fi
        dm_ui_item 5 '修改 root 密码' '更新当前系统 root 密码'
        dm_ui_item 6 '添加新 SSH 端口' '新增监听并联动 UFW 与 Fail2Ban'
        dm_ui_item 7 '查看当前 SSH 策略' '输出生效配置与 Include 列表'
        dm_ui_exit_item '返回主菜单'
        dm_ui_select selection '0-7' || return 0
        case $selection in
            0) return 0 ;;
            1)
                dm_prompt value '密钥类型 [ed25519/rsa，默认 ed25519]：' || return 0
                dm_ui_run '生成未完成。' dm_ssh_rotate_prepare "${value:-ed25519}" ;;
            2) dm_ui_run '切换未完成。' dm_ssh_rotate_activate ;;
            3) dm_ui_run '清理未完成。' dm_ssh_rotate_cleanup ;;
            4)
                if [[ $pw_on == yes ]]; then
                    dm_confirm '已从新窗口验证 root 公钥登录？' DISABLE-ROOT-PASSWORD || continue
                    dm_ui_run '关闭未完成。' dm_ssh_set_root_password_login off
                else
                    dm_confirm '允许 root 使用密码远程登录？' ENABLE-ROOT-PASSWORD || continue
                    dm_ui_run '开启未完成。' dm_ssh_set_root_password_login on
                fi ;;
            5) dm_ui_run '密码未修改。' dm_ssh_change_root_password ;;
            6)
                dm_prompt value '输入新 TCP 监听端口（留空取消）：' && [[ -n $value ]] || continue
                dm_ui_run '端口设置未完成。' dm_ssh_set_port "$value" ;;
            7)
                dm_ui_banner 'SSH 当前策略' 'Debian Manager'
                dm_ssh_show_policy || dm_warn '策略读取不完整。'
                dm_ui_page_end; dm_pause ;;
        esac || { local rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
    done
}

# 模块 50_security
# 安全防护：增量管理 UFW，使用发行版 Fail2Ban 配置和过滤器。

dm_ufw_runtime() {
    local output
    output=$(LC_ALL=C dm_exec_close_lock_fd ufw status) || return 1
    case $output in
        'Status: active'*) printf 'active\n' ;;
        'Status: inactive'*) printf 'inactive\n' ;;
        *) dm_err '无法识别 UFW 的运行状态。'; return 1 ;;
    esac
}

dm_ufw_snapshot_rules() {
    local callback=${1:-yes} file
    for file in user.rules user6.rules ufw.conf; do
        dm_tx_add_file "${DM_ROOT:-}/etc/ufw/$file" || return 1
    done
    if [[ $callback == yes ]]; then dm_tx_add_callback timeout 15 ufw reload || return 1; fi
}

dm_ufw_prepend_rule() {
    local out result=0
    out=$(dm_exec_close_lock_fd timeout 15 ufw prepend "$@" 2>&1) || result=$?
    if (( result != 0 )); then
        if [[ -n $out ]]; then printf '%s\n' "$out" >&2; fi
        return "$result"
    fi
    if [[ -n $out ]]; then DM_UFW_LAST_OUT+="${DM_UFW_LAST_OUT:+$'\n'}$out"; fi
}

dm_ufw_smtp_rules() { DM_UFW_LAST_OUT=; dm_ufw_prepend_rule deny in 25/tcp && dm_ufw_prepend_rule deny out 25/tcp; }

# 运行时按 status 编号。未启用时读取该版本 UFW 按地址族顺序保存的规则元组。
dm_ufw_check_order() {
    local purpose=$1 port=$2 ipv6=$3 runtime=$4 output= root="${DM_ROOT:-}/etc/ufw"
    if [[ $runtime == active ]]; then
        if ! output=$(LC_ALL=C dm_exec_close_lock_fd ufw status numbered); then
            if [[ -n ${DM_UFW_LAST_OUT:-} ]]; then printf '%s\n' "$DM_UFW_LAST_OUT" >&2; fi
            return 1
        fi
        if [[ $output != 'Status: active'* ]]; then
            dm_err 'UFW 未在运行，无法核对生效规则。'
            if [[ -n ${DM_UFW_LAST_OUT:-} ]]; then printf '%s\n' "$DM_UFW_LAST_OUT" >&2; fi
            return 1
        fi
    fi
    LC_ALL=C awk -v purpose="$purpose" -v port="$port" -v ipv6="$ipv6" -v runtime="$runtime" -v root="$root" '
        function trim(text) {
            sub(/^[[:blank:]]+/, "", text); sub(/[[:blank:]]+$/, "", text)
            return text
        }
        function port_matches(spec,    count, i, parts, bounds) {
            if (spec=="any") return 1
            count=split(spec,parts,",")
            for (i=1; i<=count; i++) {
                if (parts[i]==port) return 1
                if (parts[i] ~ /^[0-9]+:[0-9]+$/) {
                    split(parts[i],bounds,":")
                    if (bounds[1]+0<=port && bounds[2]+0>=port) return 1
                }
            }
            return 0
        }
        function check(number, family, direction, action, generic, matches,    chain) {
            if (direction=="FWD" || (purpose=="ssh" && direction!="IN")) return
            chain=direction family
            if (found[chain]) return
            if (generic && action==(purpose=="ssh" ? "ALLOW" : "DENY")) found[chain]=1
            if (!matches) return
            if (purpose=="ssh" && action ~ /^(DENY|REJECT)$/) {
                printf "[错误] UFW 前置规则 [%s]（IPv%s %s）会阻断 SSH TCP %s，请先处理此规则。\n", number, family, direction, port > "/dev/stderr"
                conflict=1
            } else if (purpose=="smtp" && action ~ /^(ALLOW|LIMIT)$/) {
                printf "[错误] UFW 规则 [%s] 在 IPv%s %s 的 SMTP 25 封禁前放行匹配流量。\n", number, family, direction > "/dev/stderr"
                conflict=1
            }
        }
        function read_tuples(file, family,    result, line, fields, count, action, iface, direction, any_ip, key, matches, number, app, named, generic) {
            any_ip=(family==6 ? "::/0" : "0.0.0.0/0")
            while ((result=(getline line < file))>0) {
                if (line !~ /^### tuple ###[[:blank:]]+/) continue
                sub(/^### tuple ###[[:blank:]]+/, "", line); sub(/[[:blank:]]+comment=.*/, "", line)
                count=split(trim(line),fields,/[[:blank:]]+/)
                if (count<6 || count>9) { invalid=1; continue }
                action=toupper(fields[1]); sub(/_.*/, "", action)
                iface=(count==7 || count==9 ? fields[count] : "in")
                direction=toupper(iface); sub(/_.*/, "", direction)
                if (action ~ /^ROUTE:/) direction="FWD"
                matches=((fields[2]=="tcp" || fields[2]=="any") && port_matches(fields[3]))
                named=(count>=8 && (fields[7]!="-" || fields[8]!="-"))
                if (named) {
                    # status numbered 将同一应用配置展开的多条端口规则合为一条。
                    key=(fields[7]=="-" ? fields[3] : fields[7]) SUBSEP fields[4] SUBSEP \
                        (fields[8]=="-" ? fields[5] : fields[8]) SUBSEP fields[6] SUBSEP iface
                    if (!(key in app_number)) app_number[key]=++tuple_number
                    number=app_number[key]
                } else {
                    number=++tuple_number
                }
                if (runtime=="inactive") {
                    generic=(!named && iface=="in" && fields[2]=="tcp" && fields[3]==port &&
                        fields[4]==any_ip && fields[5]=="any" && fields[6]==any_ip)
                    check(number, family, direction, action, generic, matches)
                } else if (named && fields[7]!="-") {
                    app=fields[7]; gsub(/%20/, " ", app)
                    key=number SUBSEP family SUBSEP direction SUBSEP action SUBSEP app
                    app_known[key]=1
                    if (matches) app_matches[key]=1
                }
            }
            close(file)
            if (result<0 && runtime=="inactive") invalid=1
        }
        function clean_endpoint(text) {
            sub(/[[:blank:]]+on[[:blank:]]+[^[:blank:]]+$/, "", text)
            sub(/[[:blank:]]+\(v6\)$/, "", text)
            return text
        }
        function has_ipv6(text) {
            return text ~ /\(v6\)/ || text ~ /^[0-9a-fA-F]*:[0-9a-fA-F:.]*:/
        }
        function endpoint_port(text) {
            if (text ~ /^(Anywhere|[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(\/[0-9]+)?)([[:blank:]]|$)/ || has_ipv6(text)) {
                if (!sub(/^[^[:blank:]]+[[:blank:]]+/, "", text)) return "any"
            }
            return text
        }
        BEGIN {
            read_tuples(root "/user.rules",4)
            if (ipv6=="yes") read_tuples(root "/user6.rules",6)
        }
        runtime=="active" && /^[[:blank:]]*\[[[:blank:]]*[0-9]+\]/ {
            number=$0; sub(/^[[:blank:]]*\[[[:blank:]]*/, "", number); sub(/\].*$/, "", number)
            line=$0; sub(/^[[:blank:]]*\[[^]]*\][[:blank:]]*/, "", line); sub(/[[:blank:]]+#.*/, "", line)
            sub(/[[:blank:]]+\((log(-all)?(, out)?|out)\)[[:blank:]]*$/, "", line)
            # 优先识别 UFW 的对齐列，应用名本身也可能含 ALLOW 等字样。
            if (!match(line,/[[:blank:]]+(ALLOW|DENY|REJECT|LIMIT)[[:blank:]]+(IN|OUT|FWD)[[:blank:]][[:blank:]]+/) &&
                !match(line,/[[:blank:]]+(ALLOW|DENY|REJECT|LIMIT)([[:blank:]]+(IN|OUT|FWD))?[[:blank:]]+/)) {
                invalid=1; next
            }
            destination=trim(substr(line,1,RSTART-1)); source=trim(substr(line,RSTART+RLENGTH))
            split(trim(substr(line,RSTART,RLENGTH)), operation, /[[:blank:]]+/)
            action=operation[1]; direction=(operation[2]=="" ? "IN" : operation[2])
            family=(has_ipv6(destination) || has_ipv6(source) ? 6 : 4)
            if (family==6 && ipv6!="yes") next
            dest=clean_endpoint(destination); src=clean_endpoint(source)
            generic=(dest==port "/tcp" && src=="Anywhere" && destination !~ / on / && source !~ / on /)
            protocol="any"
            if (match(dest,/\/[a-z0-9-]+$/) && substr(dest,RSTART+1) !~ /^[0-9]+$/) {
                protocol=substr(dest,RSTART+1); dest=substr(dest,1,RSTART-1)
            } else if (match(src,/\/[a-z0-9-]+$/) && substr(src,RSTART+1) !~ /^[0-9]+$/) {
                protocol=substr(src,RSTART+1)
            }
            spec=endpoint_port(dest)
            if (spec ~ /^(any|[0-9]+(:[0-9]+)?(,[0-9]+(:[0-9]+)?)*)$/) {
                matches=(protocol ~ /^(any|tcp)$/ && port_matches(spec))
            } else {
                key=number SUBSEP family SUBSEP direction SUBSEP action SUBSEP spec
                # 优先使用规则内保存的应用端口。无法核实时按可能匹配处理。
                matches=(!(key in app_known) || key in app_matches)
            }
            check(number, family, direction, action, generic, matches)
        }
        END {
            ready=(found["IN4"] && (ipv6!="yes" || found["IN6"]))
            if (purpose=="smtp") ready=(ready && found["OUT4"] && (ipv6!="yes" || found["OUT6"]))
            if (invalid) print "[错误] 无法完整解析 UFW 规则。" > "/dev/stderr"
            if (!ready) printf "[错误] UFW 缺少所需的 %s TCP %s 通用规则。\n", toupper(purpose), port > "/dev/stderr"
            exit !(ready && !invalid && !conflict)
        }' <<< "$output" || {
        local check_rc=$?
        if [[ -n ${DM_UFW_LAST_OUT:-} ]]; then printf '%s\n' "$DM_UFW_LAST_OUT" >&2; fi
        return "$check_rc"
    }
}

dm_ufw_verify_smtp() { dm_ufw_check_order smtp 25 "$1" active; }

dm_ufw_verify_ssh() {
    local runtime=$1 port=$2 ipv6
    ipv6=$(dm_config_value "${DM_ROOT:-}/etc/default/ufw" IPV6) || ipv6=no
    dm_ufw_check_order ssh "$port" "$ipv6" "$runtime"
}

# 由 IPv6 总开关在同一事务内调用。
dm_ufw_sync_ipv6() {
    local state=$1 file="${DM_ROOT:-}/etc/default/ufw" user6="${DM_ROOT:-}/etc/ufw/user6.rules"
    local saved="$DM_STATE_DIR/ufw-user6.rules.saved" value content runtime
    local DM_UFW_LAST_OUT=
    case $state in on) value=yes ;; off) value=no ;; *) return 1 ;; esac
    [[ -f $file ]] || return 0
    runtime=$(dm_ufw_runtime) && dm_tx_add_file "$file" && dm_ufw_snapshot_rules no && dm_tx_add_file "$saved" || return 1
    # Debian UFW 在 IPV6=no 下 reload 会清空 user6.rules，关闭前持久保存以便开启时原样恢复（保留来源约束）。
    if [[ $state == off && -f $user6 ]] && grep -q '^### tuple ### ' "$user6"; then
        dm_atomic_write "$saved" "$user6" 0600 || return 1
    fi
    content=$(awk -v value="$value" '
        /^[[:blank:]]*IPV6[[:blank:]]*=/ {if (!seen++) print "IPV6=" value; next} {print}
        END {if (!seen) print "IPV6=" value}' "$file") || return 1
    printf '%s\n' "$content" | dm_atomic_write "$file" || return 1
    if [[ $state == on && -f $saved ]] && { [[ ! -f $user6 ]] || ! grep -q '^### tuple ### ' "$user6"; }; then
        mkdir -p -- "${user6%/*}" && dm_atomic_write "$user6" "$saved" 0640 || return 1
    fi
    if [[ $runtime == active ]]; then dm_run_quiet dm_exec_close_lock_fd timeout 15 ufw reload || return 1; fi
    if [[ $state == on ]]; then
        if [[ -f $DM_STATE_DIR/ufw-smtp25 ]]; then
            dm_ufw_smtp_rules || return 1
            if [[ $runtime == active ]] && ! dm_ufw_verify_smtp yes; then
                dm_err 'UFW 封禁 SMTP 25 的 IPv4 或 IPv6 双向规则未生效。'
                return 1
            fi
        fi
        rm -f -- "$saved" || return 1
    fi
}

dm_ufw_check_before_rules() {
    local ipv6=$1 ports=$2 file rule port status
    local -a files=("${DM_ROOT:-}/etc/ufw/before.rules")
    if [[ $ipv6 == yes ]]; then files+=("${DM_ROOT:-}/etc/ufw/before6.rules"); fi
    for file in "${files[@]}"; do
        [[ -r $file ]] || continue
        while read -r port; do
            [[ -n $port ]] || continue
            status=0
            rule=$(awk -v port="$port" '
                /^[[:blank:]]*#/ {next}
                /ufw6?-before-input/ && /-p[[:blank:]]+tcp/ && /--dport[[:blank:]]+/ && /-j[[:blank:]]+(DROP|REJECT)/ {
                    if ($0 ~ ("--dport[[:blank:]]+" port "([^0-9:]|$)")) { print FNR ": " $0; found=1 }
                } END {exit (found ? 0 : 1)}' "$file") || status=$?
            if (( status == 0 )); then
                dm_err "在 $file 发现针对 SSH 端口 $port 的前置拒绝规则：$rule。请先处理后再启用 UFW。"
                return 1
            elif (( status != 1 )); then
                dm_err "读取 UFW 前置规则文件失败：$file"
                return 1
            fi
        done <<< "$ports"
    done
    return 0
}

dm_ufw_block_smtp25_locked() {
    local runtime ports port id direction ipv6 family marker="$DM_STATE_DIR/ufw-smtp25"
    local DM_UFW_LAST_OUT=
    runtime=$(dm_ufw_runtime) && ports=$(dm_ssh_ports) || return 1
    if grep -Fxq 25 <<< "$ports"; then dm_err 'SSH 正在使用 TCP 25，封禁前须先迁移 SSH。'; return 1; fi
    ipv6=$(dm_config_value "${DM_ROOT:-}/etc/default/ufw" IPV6) || ipv6=no
    if [[ $runtime == inactive ]]; then
        if [[ $ipv6 == no ]]; then
            family=$(dm_ssh_session_family 2>/dev/null) || family=unknown-remote
            if [[ $family == 6 || $family == unknown-remote ]]; then
                dm_err 'UFW 当前为 IPV6=no，启用将丢弃所有非回环 IPv6 流量。请先改用已验证的 IPv4 SSH、带外控制台，或将 /etc/default/ufw 改为 IPV6=yes 后再启用。'
                return 1
            fi
        fi
        dm_ufw_check_before_rules "$ipv6" "$ports" || return 1
        dm_ui_section '启用 UFW 前核对默认策略'
        for direction in INPUT OUTPUT FORWARD; do
            dm_ui_kv "$direction" "$(dm_config_value "${DM_ROOT:-}/etc/default/ufw" "DEFAULT_${direction}_POLICY" || printf '未知')"
        done
        dm_ui_kv 'SSH 放行' "TCP ${ports//$'\n'/, }"
        dm_confirm '确认应用增量规则并启用 UFW？' ENABLE-UFW || { dm_ui_cancel 1; return; }
    fi
    dm_tx_begin 'UFW 封禁 SMTP 25' "$marker" || return 1
    id=$DM_TX_ID
    if ! dm_ufw_snapshot_rules "$([[ $runtime == active ]] && printf yes || printf no)"; then dm_tx_discard "$id"; return 1; fi
    while read -r port; do
        DM_UFW_LAST_OUT=
        if ! dm_ufw_prepend_rule allow in "$port/tcp" || ! dm_ufw_verify_ssh "$runtime" "$port"; then dm_tx_fail "$id"; return 1; fi
    done <<< "$ports"
    if ! dm_ufw_smtp_rules || { [[ $runtime == inactive ]] &&
        { ! dm_tx_add_callback timeout 15 ufw --force disable || ! dm_run_quiet dm_exec_close_lock_fd timeout 15 ufw --force enable; }; }; then
        dm_tx_fail "$id"; return 1
    fi
    ipv6=$(dm_config_value "${DM_ROOT:-}/etc/default/ufw" IPV6) || ipv6=no
    if ! dm_ufw_verify_smtp "$ipv6" || ! printf '25/tcp\n' | dm_atomic_write "$marker" - 0600 || ! dm_tx_commit "$id"; then
        dm_err 'UFW SMTP 规则复验失败。'
        dm_tx_fail "$id"; return 1
    fi
    dm_ui_section 'UFW 防火墙结果'
    dm_ui_kv '运行状态' "${DM_C_GREEN:-}已启用${DM_C_RESET:-}"
    dm_ui_kv 'SSH 放行' "TCP ${ports//$'\n'/, }"
    dm_ui_kv 'SMTP 25' '入站与出站已封禁'
    dm_ui_kv 'IPv6 规则' "$ipv6"
    dm_ui_kv '备份事务' "$id"
    dm_ok '已放行实际 SSH 端口，并封禁入站和出站 SMTP TCP 25。'
}

dm_ufw_block_smtp25() {
    local installed_ufw=no rc=0
    dm_require_root && dm_require_supported_debian || return 1
    if ! command -v ufw >/dev/null; then
        dm_confirm '尚未安装 UFW。现在安装并继续核对防火墙规则？' || { dm_ui_cancel; return; }
        dm_pkg_install_missing ufw || return 1
        installed_ufw=yes
        dm_ui_flush_input
    fi
    dm_with_lock dm_ufw_block_smtp25_locked || rc=$?
    if (( rc != 0 )) && [[ $installed_ufw == yes && ${DM_UI_CANCELLED:-} == yes ]]; then
        DM_UI_CANCELLED=no
        dm_warn '已安装 UFW，未启用防火墙或应用 SMTP 25 规则。'
    fi
    return "$rc"
}

dm_ufw_manage_port_locked() {
    local operation=$1 port=$2 protocol=$3 id active=no ssh_ports runtime action=放行入站 state=未启用 output= result=0 before_rules= after_rules=
    if [[ $operation == delete && $protocol == tcp ]]; then
        ssh_ports=$(dm_ssh_ports) || return 1
        if grep -Fxq "$port" <<< "$ssh_ports"; then dm_err '该端口仍有 SSH 监听，须先迁移 SSH。'; return 1; fi
    fi
    runtime=$(dm_ufw_runtime) || return 1
    if [[ $runtime == active ]]; then active=yes; state=已启用; fi
    dm_tx_begin 'UFW 端口规则' || return 1
    id=$DM_TX_ID
    if ! dm_ufw_snapshot_rules "$active"; then dm_tx_discard "$id"; return 1; fi
    local -a rule=(allow in "$port/$protocol")
    if [[ $operation == delete ]]; then rule=(--force delete "${rule[@]}"); action=删除放行; fi
    before_rules=$(sha256sum "${DM_ROOT:-}/etc/ufw/user.rules" "${DM_ROOT:-}/etc/ufw/user6.rules" 2>/dev/null || :)
    output=$(LC_ALL=C dm_exec_close_lock_fd timeout 15 ufw "${rule[@]}" 2>&1) || result=$?
    if (( result != 0 )); then
        if [[ -n $output ]]; then printf '%s\n' "$output" >&2; fi
        dm_tx_fail "$id"; return 1
    fi
    after_rules=$(sha256sum "${DM_ROOT:-}/etc/ufw/user.rules" "${DM_ROOT:-}/etc/ufw/user6.rules" 2>/dev/null || :)
    if [[ $operation == delete && $before_rules == "$after_rules" && $output == *'Could not delete non-existent rule'* && $output != *'Rule deleted'* ]]; then
        dm_tx_discard "$id" || return 1
        dm_ui_section 'UFW 端口规则结果'
        dm_ui_kv '操作' '未找到匹配规则'
        dm_ui_kv '规则' "$port/$protocol"
        dm_ui_kv '运行状态' "$state"
        dm_ok "规则 $port/$protocol 不存在，无需删除。"
        return 0
    fi
    if [[ $operation == allow && $before_rules == "$after_rules" && $output == *'Skipping adding existing rule'* && $output != *'Rule added'* ]]; then
        dm_tx_discard "$id" || return 1
        dm_ui_section 'UFW 端口规则结果'
        dm_ui_kv '操作' '规则已存在'
        dm_ui_kv '规则' "$port/$protocol"
        dm_ui_kv '运行状态' "$state"
        dm_ok "规则 $port/$protocol 已存在，无需重复添加。"
        return 0
    fi
    if ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    dm_ui_section 'UFW 端口规则结果'
    dm_ui_kv '操作' "$action"
    dm_ui_kv '规则' "$port/$protocol"
    dm_ui_kv '运行状态' "$state"
    dm_ui_kv '备份事务' "$id"
    dm_ok 'UFW 端口规则已更新。'
}

dm_ufw_manage_port() {
    local operation=$1 protocol=${3:-tcp} port
    [[ $operation == allow || $operation == delete ]] && [[ $protocol == tcp || $protocol == udp ]] || return 1
    port=$(dm_parse_uint "${2:-}" 1 65535) || { dm_err '端口须在 1 至 65535 之间。'; return 1; }
    dm_require_root && dm_require_supported_debian && dm_with_lock dm_ufw_manage_port_locked "$operation" "$port" "$protocol"
}

dm_ufw_show_status() {
    local output
    if ! command -v ufw >/dev/null; then dm_warn '系统尚未安装 UFW。'; return 1; fi
    output=$(LC_ALL=C ufw status verbose) || return 1
    dm_ui_section 'UFW 规则详情'
    if [[ ${DM_UI_TTY:-no} == yes ]]; then
        sed 's/^/    /' <<< "$output"
    else
        printf '%s\n' "$output"
    fi
}

dm_fail2ban_running() { dm_service_active fail2ban.service || dm_exec_close_lock_fd timeout 5 fail2ban-client ping >/dev/null 2>&1; }

dm_fail2ban_parse_count() {
    local field=$1 text=$2
    awk -v field="$field" '
        index($0, field ":") {
            val=substr($0, index($0, field ":") + length(field) + 1)
            sub(/^[[:space:]]+/, "", val); sub(/[[:space:]]+$/, "", val)
            if (val ~ /^[0-9]+$/) { print val; exit }
        }' <<< "$text"
}

dm_fail2ban_test_config() { dm_run_quiet dm_exec_close_lock_fd timeout 15 fail2ban-client -c "${DM_ROOT:-}/etc/fail2ban" -t; }

dm_fail2ban_ssh_jail_file() { printf '%s/etc/fail2ban/jail.d/99-debian-mgr-sshd.local\n' "${DM_ROOT:-}"; }

dm_fail2ban_check_external_ssh_port() {
    local port=$1 output action type ports details= name
    local -a actions=()
    dm_exec_close_lock_fd timeout 5 fail2ban-client status sshd >/dev/null 2>&1 || return 0
    if output=$(LC_ALL=C dm_exec_close_lock_fd timeout 5 fail2ban-client get sshd actions 2>/dev/null) &&
        [[ $output == 'The jail sshd has the following actions:'$'\n'* ]]; then
        IFS=, read -r -a actions <<< "${output#*$'\n'}"
    fi
    for name in "${actions[@]}"; do
        action=${name#"${name%%[![:blank:]]*}"}
        [[ -n $action ]] || continue
        local proto=
        proto=$(dm_exec_close_lock_fd timeout 5 fail2ban-client get sshd action "$action" protocol 2>/dev/null) || proto=
        if [[ -n $proto && ${proto,,} != tcp && ${proto,,} != all ]]; then
            details+="${details:+；}$action 的协议为 $proto（非 tcp）"
            continue
        fi
        type=$(dm_exec_close_lock_fd timeout 5 fail2ban-client get sshd action "$action" type 2>/dev/null) || type=
        if [[ $type == allports || $action == *-allports ]]; then return 0; fi
        ports=$(dm_exec_close_lock_fd timeout 5 fail2ban-client get sshd action "$action" port 2>/dev/null) || ports=
        if [[ -n $ports ]] && awk -v port="$port" -F '[,[:blank:]]+' '
            { for (i=1; i<=NF; i++) {
                if ($i==port || ($i=="ssh" && port==22)) found=1
                if ($i ~ /^[0-9]+[:-][0-9]+$/) {
                    split($i,bounds,/[:-]/); if (bounds[1]+0<=port && bounds[2]+0>=port) found=1
                }
            }} END { exit !found }' <<< "$ports"; then return 0; fi
        details+="${details:+；}$action 的端口 ${ports:-无法核实}"
    done
    dm_warn "检测到非受管的 Fail2Ban sshd jail（${details:-无法核实封禁动作及端口}）。请通过「防火墙与 Fail2Ban」菜单接管配置或手动更新其端口以覆盖新端口 $port。"
}

dm_fail2ban_warn_later_sshd() {
    local file=$1 later
    for later in "${DM_ROOT:-}/etc/fail2ban/jail.d/"*.local; do
        [[ -f $later && ${later##*/} > ${file##*/} ]] || continue
        if grep -Eq '^[[:blank:]]*\[sshd\][[:blank:]]*([#;].*)?$' "$later"; then
            dm_warn "检测到后加载的 Fail2Ban 配置 $later 也包含 [sshd]，可能覆盖受管设置，请核对。"
        fi
    done
}

dm_fail2ban_append_ssh_port() {
    local file=$1 port=$2 content
    content=$(awk -v port="$port" '
        /^[[:blank:]]*\[/ { ssh=$0 ~ /^[[:blank:]]*\[sshd\][[:blank:]]*([#;].*)?$/ }
        ssh && /^[[:blank:]]*port[[:blank:]]*=/ {
            if (found++) exit 1
            ports=$0; sub(/^[^=]*=/,"",ports); gsub(/[[:blank:]]/,"",ports)
            if (ports !~ /^[0-9]+(,[0-9]+)*$/) exit 1
            if (index("," ports ",", "," port ",")==0) ports=ports "," port
            print "port = " ports; next
        }
        { print }
        END { if (found!=1) exit 1 }
    ' "$file") || { dm_err "无法安全更新 $file 中的 [sshd] port。"; return 1; }
    printf '%s\n' "$content" | dm_atomic_write "$file" && dm_fail2ban_test_config || return 1
    dm_fail2ban_warn_later_sshd "$file"
}

dm_fail2ban_sync_ipv6() {
    local state=$1 dir="${DM_ROOT:-}/etc/fail2ban" value file
    case $state in on) value=auto ;; off) value=no ;; *) return 1 ;; esac
    [[ -d $dir ]] || return 0
    if [[ $DM_DEBIAN_VERSION != 11 ]]; then
        file="$dir/fail2ban.d/99-debian-mgr-ipv6.local"
        if [[ -e $file || -L $file ]]; then
            [[ ! -L $file ]] && grep -Fxq '# 由 Debian Manager 管理。' "$file" || { dm_err "受管路径已用于其他配置：$file"; return 1; }
        fi
        dm_tx_add_file "$file" && mkdir -p -- "${file%/*}" || return 1
        printf '# 由 Debian Manager 管理。\n[Definition]\nallowipv6 = %s\n' "$value" | dm_atomic_write "$file" || return 1
        dm_fail2ban_test_config || return 1
    fi
    if dm_fail2ban_running; then dm_run_quiet dm_exec_close_lock_fd timeout 15 fail2ban-client reload || return 1; fi
}

dm_fail2ban_restore_state() {
    local running=$1 enabled=$2
    if [[ $running == yes ]]; then
        dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl start fail2ban.service &&
            dm_run_quiet dm_exec_close_lock_fd timeout 15 fail2ban-client reload || return 1
    else
        dm_run_quiet dm_exec_close_lock_fd timeout 15 systemctl stop fail2ban.service || return 1
    fi
    if [[ $enabled == yes ]]; then dm_run_quiet dm_exec_close_lock_fd systemctl enable fail2ban.service
    else dm_run_quiet dm_exec_close_lock_fd systemctl disable fail2ban.service; fi
}

dm_fail2ban_configure_locked() {
    local retries=$1 period=$2 duration=$3 ports action backend=systemd peer= current file id runtime=no enabled=no banned total
    local dir="${DM_ROOT:-}/etc/fail2ban"
    dm_has_systemd || { dm_err '需要运行中的 systemd 管理 Fail2Ban。'; return 1; }
    ports=$(dm_ssh_ports) || return 1
    ports=${ports//$'\n'/,}
    if [[ -n ${SSH_CONNECTION:-} ]]; then
        dm_ssh_session_family >/dev/null || return 1
        read -r peer _ <<< "$SSH_CONNECTION"
        if [[ ${peer,,} == ::ffff:* && $peer == *.* ]]; then peer=${peer##*:}; fi
    fi
    action=iptables-multiport
    if command -v nft >/dev/null && [[ -f $dir/action.d/nftables-multiport.conf ]]; then action=nftables-multiport; fi
    if ! command -v iptables >/dev/null && [[ $action == iptables-multiport ]]; then
        dm_err '未检测到可用的 nftables 或 iptables 多端口封禁方式。'; return 1
    fi
    if [[ $DM_DEBIAN_VERSION == 11 ]] && ! dm_service_active systemd-journald.service; then
        [[ -r ${DM_ROOT:-}/var/log/auth.log ]] || { dm_err '缺少可读的 SSH 认证日志。'; return 1; }
        backend=polling
    fi
    file=$(dm_fail2ban_ssh_jail_file) || return 1
    if [[ -e $file || -L $file ]]; then
        [[ ! -L $file ]] && grep -Fxq '# 由 Debian Manager 管理。' "$file" || { dm_err "受管路径已用于其他配置：$file"; return 1; }
    fi
    if dm_fail2ban_running; then runtime=yes; fi
    if dm_exec_close_lock_fd systemctl is-enabled --quiet fail2ban.service; then enabled=yes; fi
    dm_tx_begin 'Fail2Ban SSH 防护' "$file" || return 1
    id=$DM_TX_ID
    if ! dm_tx_add_callback dm_fail2ban_restore_state "$runtime" "$enabled"; then dm_tx_discard "$id"; return 1; fi
    local existing_ignore= ignore_list=
    if dm_fail2ban_running; then
        existing_ignore=$(LC_ALL=C dm_exec_close_lock_fd timeout 5 fail2ban-client get sshd ignoreip 2>/dev/null |
            awk '/^[[:blank:]]*[-|`]/ {sub(/^[[:blank:]]*[-|`]+[- ]*/, ""); if ($0 ~ /^[0-9a-zA-Z._:\/-]+$/) print}' | paste -sd ' ' -) || existing_ignore=
    fi
    if [[ -z $existing_ignore ]]; then
        local cfg_f
        for cfg_f in "$dir/jail.local" "$dir"/jail.d/*.local; do
            [[ -r $cfg_f && $cfg_f != "$file" ]] || continue
            local found_ig
            found_ig=$(awk -F= '/^[[:blank:]]*ignoreip[[:blank:]]*=/ {v=$2; sub(/[[:blank:]]*[#;].*/,"",v); print v}' "$cfg_f" | tr ',\n' '  ') || found_ig=
            if [[ -n $found_ig ]]; then existing_ignore+=" $found_ig"; fi
        done
    fi
    ignore_list=$(printf '%s\n' "127.0.0.1/8 ::1 ${existing_ignore} ${peer}" |
        awk '{for(i=1;i<=NF;i++) if($i !~ /^%\(/ && !seen[$i]++) {printf "%s%s", sep, $i; sep=" "}}')
    if ! mkdir -p -- "${file%/*}" || ! {
        printf '# 由 Debian Manager 管理。\n[sshd]\nenabled = true\nfilter = sshd\nbackend = %s\nport = %s\nbanaction = %s\n' "$backend" "$ports" "$action"
        printf 'maxretry = %s\nfindtime = %sm\nbantime = %sm\nbantime.increment = true\n' "$retries" "$period" "$duration"
        printf 'ignoreip = %s\n' "$ignore_list"
        if [[ $backend == polling ]]; then printf 'logpath = /var/log/auth.log\n'; fi
    } | dm_atomic_write "$file" || ! dm_fail2ban_test_config || ! dm_run_quiet dm_exec_close_lock_fd timeout 25 systemctl enable --now fail2ban.service ||
        ! dm_run_quiet dm_exec_close_lock_fd timeout 15 fail2ban-client reload; then
        dm_tx_fail "$id"; return 1
    fi
    if ! current=$(LC_ALL=C dm_exec_close_lock_fd timeout 10 fail2ban-client status sshd 2>&1); then
        if [[ -n $current ]]; then printf '%s\n' "$current" >&2; fi
        dm_tx_fail "$id"; return 1
    fi
    if ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    banned=$(dm_fail2ban_parse_count 'Currently banned' "$current")
    total=$(dm_fail2ban_parse_count 'Total banned' "$current")
    dm_ui_section 'Fail2Ban 配置结果'
    dm_ui_kv '防护状态' '已启用 (sshd)'
    if [[ -n $banned ]]; then dm_ui_kv '当前封禁数' "$banned"; fi
    if [[ -n $total ]]; then dm_ui_kv '累计封禁数' "$total"; fi
    dm_ui_kv '受管端口' "$ports"
    dm_ui_kv '受管动作' "$action"
    dm_ui_kv '受管后端' "$backend"
    dm_ui_kv '受管策略' "${period} 分钟内失败 ${retries} 次 → 封禁 ${duration} 分钟（递增）"
    dm_ui_kv '受管白名单' "$ignore_list"
    dm_ui_kv '配置文件' "$file"
    dm_ui_kv '备份事务' "$id"
    dm_fail2ban_warn_later_sshd "$file"
    dm_ok 'Fail2Ban SSH 防护已启用。'
}

dm_fail2ban_install_and_configure() {
    local retries=${1:-5} period=${2:-10} duration=${3:-60}
    local -a packages=(fail2ban)
    retries=$(dm_parse_uint "$retries" 1 100) && period=$(dm_parse_uint "$period" 1 1440) && duration=$(dm_parse_uint "$duration" 1 10080) ||
        { dm_err '重试次数为 1–100，查找时间为 1–1440 分钟，封禁时间为 1–10080 分钟。'; return 1; }
    dm_require_root && dm_require_supported_debian || return 1
    if [[ $DM_DEBIAN_VERSION != 11 ]] || dm_service_active systemd-journald.service; then packages+=(python3-systemd); fi
    dm_pkg_install_missing "${packages[@]}" && dm_with_lock dm_fail2ban_configure_locked "$retries" "$period" "$duration"
}

dm_fail2ban_status() {
    local s1 s2
    if ! command -v fail2ban-client >/dev/null; then dm_warn '系统尚未安装 Fail2Ban。'; return 1; fi
    s1=$(timeout 10 fail2ban-client status) || return 1
    dm_ui_section 'Fail2Ban 总体状态'
    if [[ ${DM_UI_TTY:-no} == yes ]]; then sed 's/^/    /' <<< "$s1"; else printf '%s\n' "$s1"; fi
    if s2=$(timeout 10 fail2ban-client status sshd 2>/dev/null); then
        dm_ui_section 'sshd 防护详情'
        if [[ ${DM_UI_TTY:-no} == yes ]]; then sed 's/^/    /' <<< "$s2"; else printf '%s\n' "$s2"; fi
    else
        dm_warn '当前未启用 sshd jail。'
    fi
}

dm_fail2ban_unban_ip() {
    local output count= result=0
    dm_address_family "${1:-}" >/dev/null || { dm_err '请输入有效的 IPv4 或 IPv6 地址。'; return 1; }
    dm_require_root && dm_require_supported_debian || return "$?"
    output=$(timeout 15 fail2ban-client set sshd unbanip "$1" 2>&1) || result=$?
    if (( result != 0 )); then
        if [[ -n $output ]]; then printf '%s\n' "$output" >&2; fi
        return "$result"
    fi
    count=$(awk '/^[[:space:]]*[0-9]+[[:space:]]*$/ {v=$1} END {if (v!="") print v}' <<< "$output")
    dm_ui_section 'Fail2Ban 解封结果'
    dm_ui_kv 'IP 地址' "$1"
    if [[ $count =~ ^0+$ ]]; then
        dm_ui_kv '处理状态' '无需解封'
        dm_ok "IP $1 当前不在封禁列表中，无需解封。"
    elif [[ -n $count ]]; then
        dm_ui_kv '处理状态' '已解封'
        dm_ok "已解封 IP：$1"
    else
        dm_ui_kv '处理状态' '解封命令已执行'
        dm_ok "已执行 IP $1 的解封请求。"
    fi
}

dm_fail2ban_uninstall_locked() {
    local file id dir="${DM_ROOT:-}/etc/fail2ban"
    local -a files=()
    for file in "$(dm_fail2ban_ssh_jail_file)" "$dir/fail2ban.d/99-debian-mgr-ipv6.local"; do
        if [[ -f $file && ! -L $file ]] && grep -Fxq '# 由 Debian Manager 管理。' "$file"; then files+=("$file"); fi
    done
    dm_tx_begin '卸载 Fail2Ban' "${files[@]}" || return 1
    id=$DM_TX_ID
    for file in "${files[@]}"; do if ! rm -f -- "$file"; then dm_tx_fail "$id"; return 1; fi; done
    if ! dm_exec_close_lock_fd apt-get -y remove fail2ban || ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    dm_ui_section 'Fail2Ban 卸载结果'
    dm_ui_kv '软件包' 'fail2ban 已移除'
    dm_ui_kv '受管配置' "已清理 ${#files[@]} 个文件"
    dm_ui_kv '备份事务' "$id"
    dm_ok 'Fail2Ban 已卸载。'
}

dm_fail2ban_uninstall() {
    dm_require_root && dm_require_supported_debian || return 1
    dm_confirm '卸载 Fail2Ban 软件包并清除脚本受管配置？' REMOVE-FAIL2BAN || { dm_ui_cancel 1; return; }
    dm_with_lock dm_fail2ban_uninstall_locked
}

dm_security_menu() {
    local selection port protocol value retries period duration ufw ufw_disp f2b_disp f2b_installed sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    while :; do
        if ! command -v ufw >/dev/null; then
            ufw_disp="${DM_C_DIM:-}未安装${DM_C_RESET:-}"
        else
            ufw=$(dm_ufw_runtime 2>/dev/null) || ufw=unknown
            case $ufw in
                active) ufw_disp="${DM_C_GREEN:-}已启用${DM_C_RESET:-}" ;;
                inactive) ufw_disp="${DM_C_YELLOW:-}已关闭${DM_C_RESET:-}" ;;
                *) ufw_disp="${DM_C_DIM:-}未知${DM_C_RESET:-}" ;;
            esac
        fi
        f2b_disp=$(dm_menu_f2b_summary)
        f2b_installed=no
        if command -v fail2ban-client >/dev/null; then f2b_installed=yes; fi

        dm_ui_banner '防火墙与 Fail2Ban' 'Debian Manager'
        dm_ui_status_strip "UFW: ${ufw_disp}${sep}Fail2Ban: ${f2b_disp}"
        printf '\n'
        dm_ui_item 1 'UFW 封禁 SMTP 25' '阻断入站与出站 25 端口'
        dm_ui_item 2 'UFW 放行端口' '添加入站 TCP / UDP 放行规则'
        dm_ui_item 3 'UFW 删除放行规则' '移除指定端口放行规则'
        dm_ui_item 4 '查看 UFW 状态' '显示当前防火墙详细规则'
        if [[ $f2b_installed == yes ]]; then
            dm_ui_item 5 '更新 Fail2Ban 配置' '重新配置 SSH 防爆破并同步端口'
            dm_ui_item 6 '查看 Fail2Ban 状态' '查看 sshd jail 与封禁列表'
            dm_ui_item 7 '解封指定 IP' '从 sshd jail 中解除来源 IP'
            dm_ui_item 8 '卸载 Fail2Ban' '移除软件包及本脚本受管配置'
            dm_ui_exit_item '返回主菜单'
            dm_ui_select selection '0-8' || return 0
        else
            dm_ui_item 5 '安装并配置 Fail2Ban' '部署 SSH 防爆破并自动同步端口'
            dm_ui_exit_item '返回主菜单'
            dm_ui_select selection '0-5' || return 0
        fi
        case $selection in
            0) return 0 ;;
            1) dm_ui_run '操作未完成。' dm_ufw_block_smtp25 ;;
            2|3)
                dm_prompt port '端口（留空取消）：' && [[ -n $port ]] || continue
                dm_prompt protocol '协议 [tcp/udp，默认 tcp]：' || continue
                value=allow; if [[ $selection == 3 ]]; then value=delete; fi
                dm_ui_run '规则未修改。' dm_ufw_manage_port "$value" "$port" "${protocol:-tcp}" ;;
            4)
                dm_ui_banner 'UFW 防火墙状态' 'Debian Manager'
                dm_ufw_show_status || dm_warn '无法读取 UFW 状态。'
                dm_ui_page_end; dm_pause ;;
            5)
                dm_prompt retries '最大失败次数 [5]：' && dm_prompt period '统计窗口，分钟 [10]：' && dm_prompt duration '初次封禁时间，分钟 [60]：' || continue
                dm_ui_run '配置未完成。' dm_fail2ban_install_and_configure "${retries:-5}" "${period:-10}" "${duration:-60}" ;;
            6)
                dm_ui_banner 'Fail2Ban 状态' 'Debian Manager'
                dm_fail2ban_status || dm_warn '无法读取 Fail2Ban 状态。'
                dm_ui_page_end; dm_pause ;;
            7)
                dm_prompt value '要解除封禁的 IP（留空取消）：' && [[ -n $value ]] || continue
                dm_ui_run '未能解除封禁。' dm_fail2ban_unban_ip "$value" ;;
            8) dm_ui_run '卸载未完成。' dm_fail2ban_uninstall ;;
        esac || { local rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
    done
}

# 模块 60_system
# 系统维护：BBR、Swap、主机名、时区与 NTP，以及独立的可选维护项。

dm_bbr_file() { printf '%s/etc/sysctl.d/99-debian-mgr-bbr.conf\n' "${DM_ROOT:-}"; }

dm_bbr_config_lines() {
    local style=$1 file=$2
    awk -v style="$style" '
        /^[[:space:]]*([#;]|$)/ { if (style=="comment") print; next }
        {
            assignment=$0; sub(/^[[:space:]]*-?[[:space:]]*/, "", assignment)
            equals=index(assignment,"="); key=equals ? substr(assignment,1,equals-1) : assignment
            sub(/[[:space:]]+$/, "", key)
            if (match(key,/[.\/]/) && substr(key,RSTART,1)=="/") gsub(/\//, ".", key)
            is_bbr=(key=="net.core.default_qdisc" || key=="net.ipv4.tcp_congestion_control")
            if (style=="other") { if (!is_bbr || !equals) print FNR; next }
            if (equals && is_bbr) {
                value=substr(assignment,equals+1); gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
                if (style=="scan") {
                    if (value ~ /[#;]/) value="<含行尾注释>"
                    print FILENAME "\t" FNR "\t" key "\t" (value=="" ? "<空>" : value) "\t" $0; next
                }
                printf "# DEBIAN-MANAGER BBR replaced: "
            }
            if (style=="comment") print
        }' "$file"
}

dm_bbr_scan_configs() {
    local file actual files
    files=$(dm_sysctl_effective_files --scan-legacy) || return 1
    while IFS= read -r file; do
        [[ -n $file ]] || continue
        actual=$(realpath -e -- "$file") || return 1
        # 只有 /etc 中生效的条目及其 /etc 内目标才允许被自动清理。
        if [[ $file == "${DM_ROOT:-}/etc/"* && $actual == "${DM_ROOT:-}/etc/"* ]]; then
            dm_bbr_config_lines scan "$actual" || return 1
        else
            dm_bbr_config_lines scan "$file" || return 1
        fi
    done <<< "$files"
}

dm_c_lt() { local LC_ALL=C; [[ $1 < $2 ]]; }

dm_bbr_review() {
    local listing=$1 managed=$2 file line key value text expected base managed_base=${2##*/} vendor_overrode=no source_file
    DM_BBR_VALID=no DM_BBR_READONLY=no DM_BBR_EDIT=() DM_BBR_SOURCE= DM_BBR_HAS_USER=no
    local -A affected=() total=() correct=() files_seen=()
    while IFS=$'\t' read -r file line key value text; do
        [[ -n $file ]] || continue
        printf '%s:%s: %s\n' "$file" "$line" "$text"
        case $key in net.core.default_qdisc) expected=fq ;; net.ipv4.tcp_congestion_control) expected=bbr ;; *) return 1 ;; esac
        base=${file##*/}
        if [[ $file == "${DM_ROOT:-}/usr/lib/sysctl.d/"*.conf || $file == "${DM_ROOT:-}/lib/sysctl.d/"*.conf ]] && dm_c_lt "$base" "$managed_base"; then
            if (( ${#files_seen[@]} > 0 )); then vendor_overrode=yes; fi
            continue
        fi
        DM_BBR_HAS_USER=yes
        total[$key]=$(( ${total[$key]:-0} + 1 ))
        if [[ $file == "${DM_ROOT:-}/etc/sysctl.d/"*.conf && ! -L $file && $value == "$expected" ]]; then
            correct[$key]=1
            files_seen[$file]=1
        fi
        if [[ $file == "$managed" ]]; then continue; fi
        case $file in
            "${DM_ROOT:-}/etc/sysctl.conf"|"${DM_ROOT:-}/etc/sysctl.d/"*.conf)
                if [[ -L $file ]]; then
                    dm_warn "检测到脚本无法清理的系统配置：$file:$line"; DM_BBR_READONLY=yes
                elif [[ ! ${affected[$file]+yes} ]]; then DM_BBR_EDIT+=("$file"); affected[$file]=yes; fi ;;
            *) dm_warn "检测到脚本无法清理的系统配置：$file:$line"; DM_BBR_READONLY=yes ;;
        esac
    done <<< "$listing"
    if [[ $vendor_overrode != yes && ${total[net.core.default_qdisc]:-0} == 1 && ${total[net.ipv4.tcp_congestion_control]:-0} == 1 &&
          ${correct[net.core.default_qdisc]:-0} == 1 && ${correct[net.ipv4.tcp_congestion_control]:-0} == 1 &&
          ${#files_seen[@]} == 1 ]]; then
        source_file="${!files_seen[*]}"
        DM_BBR_VALID=yes
        DM_BBR_SOURCE="$source_file"
        DM_BBR_EDIT=()
    fi
}

dm_bbr_runtime_matches() {
    local cc qdisc
    cc=$(sysctl -n net.ipv4.tcp_congestion_control) && qdisc=$(sysctl -n net.core.default_qdisc) || return 1
    [[ $cc == bbr && $qdisc == fq ]]
}

dm_bbr_status() {
    local listing managed cc qdisc rt_disp persist_disp f l k v t
    local DM_BBR_VALID= DM_BBR_READONLY= DM_BBR_SOURCE= DM_BBR_HAS_USER=no
    local -a DM_BBR_EDIT=()
    if [[ ${DM_BBR_STATUS_READY+yes} ]]; then DM_BBR_STATUS_READY=no; fi
    cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null) || cc='未知'
    qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null) || qdisc='未知'
    managed=$(dm_bbr_file) && listing=$(dm_bbr_scan_configs) || return 1
    dm_bbr_review "$listing" "$managed" >/dev/null || return 1
    if [[ $cc == bbr && $qdisc == fq ]]; then
        rt_disp="${DM_C_GREEN:-}fq + bbr${DM_C_RESET:-}"
    else
        rt_disp="${DM_C_YELLOW:-}${qdisc} + ${cc}${DM_C_RESET:-}"
    fi
    if [[ $DM_BBR_VALID == yes ]]; then
        persist_disp="${DM_C_GREEN:-}已唯一规范${DM_C_RESET:-} ${DM_C_DIM:-}(${DM_BBR_SOURCE:-$managed})${DM_C_RESET:-}"
        if [[ $cc == bbr && $qdisc == fq && ${DM_BBR_STATUS_READY+yes} ]]; then DM_BBR_STATUS_READY=yes; fi
    elif [[ $DM_BBR_HAS_USER != yes ]]; then
        persist_disp="${DM_C_DIM:-}未配置持久化${DM_C_RESET:-}"
    else
        persist_disp="${DM_C_YELLOW:-}未规范（存在重复或冲突项，应仅保留唯一一组 fq + bbr）${DM_C_RESET:-}"
    fi
    dm_ui_section 'BBR 持久化检查'
    dm_ui_kv '当前运行态' "$rt_disp"
    dm_ui_kv '持久化状态' "$persist_disp"
    if [[ -n $listing ]]; then
        dm_ui_section '已扫描到的配置项'
        while IFS=$'\t' read -r f l k v t; do
            [[ -n $f ]] && printf '    %s%s:%s: %s%s\n' "${DM_C_DIM:-}" "$f" "$l" "$t" "${DM_C_RESET:-}"
        done <<< "$listing"
    fi
}

dm_bbr_manage() {
    local selection action_label action_desc bbr_default DM_BBR_STATUS_READY=no
    while :; do
        DM_BBR_STATUS_READY=no
        dm_ui_banner 'BBR 拥塞控制' 'Debian Manager'
        dm_bbr_status || dm_warn '状态读取不完整。'
        if [[ $DM_BBR_STATUS_READY == yes ]]; then
            action_label='复核 BBR 配置'
            action_desc='当前已规范启用，再次核对运行态与持久项'
            bbr_default=0
        else
            action_label='启用并规范 BBR'
            action_desc='清理冲突项并写入唯一 fq + bbr 持久配置'
            bbr_default=1
        fi
        printf '\n'
        dm_ui_item 1 "$action_label" "$action_desc"
        dm_ui_exit_item '返回'
        dm_ui_select selection '0-1' "$bbr_default" || { local rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
        case $selection in
            0) return 0 ;;
            1) dm_ui_run 'BBR 操作未完成。' dm_bbr_enable ;;
        esac || { local rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
    done
}

dm_bbr_result() {
    local source=$1 cleaned=$2 id=${3:-}
    dm_ui_section 'BBR 配置结果'
    dm_ui_kv '当前运行态' "${DM_C_GREEN:-}fq + bbr${DM_C_RESET:-}"
    dm_ui_kv '持久配置' "$source"
    dm_ui_kv '清理冲突项' "${cleaned:-无}"
    if [[ -n $id ]]; then
        dm_ui_kv '备份事务' "$id"
        dm_ok 'BBR 已启用并唯一持久化。'
    else
        dm_ok 'BBR 已唯一持久化且运行态正确，无需重复写入。'
    fi
}

dm_bbr_enable_locked() {
    local managed listing available cc qdisc id file content other cleaned=
    local DM_BBR_VALID= DM_BBR_READONLY= DM_BBR_SOURCE= DM_BBR_HAS_USER=
    local -a DM_BBR_EDIT=()
    managed=$(dm_bbr_file) && listing=$(dm_bbr_scan_configs) || return 1
    if [[ ${DM_UI_TTY:-no} == yes ]]; then
        dm_bbr_review "$listing" "$managed" >/dev/null || return 1
    else
        dm_bbr_review "$listing" "$managed" || return 1
    fi
    if [[ $DM_BBR_READONLY == yes || -L $managed || ( -e $managed && ! -f $managed ) ]]; then
        dm_err '存在无法自动清理的 BBR 重复或冲突项。先处理上列路径，再重试。'
        return 1
    fi
    if [[ -f $managed ]]; then
        other=$(dm_bbr_config_lines other "$managed") || return 1
        [[ -z $other ]] || { dm_err "$managed 含非受管配置，请先移出行号 ${other//$'\n'/, }。"; return 1; }
    fi
    if [[ $DM_BBR_VALID == yes ]] && dm_bbr_runtime_matches; then
        dm_bbr_result "${DM_BBR_SOURCE:-$managed}" ''
        return 0
    fi
    dm_tx_no_pending || return 1
    available=$(sysctl -n net.ipv4.tcp_available_congestion_control) || return 1
    if [[ " $available " != *' bbr '* ]]; then
        dm_run_quiet modprobe tcp_bbr || { dm_err '内核无法加载 tcp_bbr。'; return 1; }
        available=$(sysctl -n net.ipv4.tcp_available_congestion_control) || return 1
        [[ " $available " == *' bbr '* ]] || { dm_err '当前内核未提供 BBR 算法。'; return 1; }
    fi
    cc=$(sysctl -n net.ipv4.tcp_congestion_control) && qdisc=$(sysctl -n net.core.default_qdisc) || return 1
    dm_tx_begin 'BBR 唯一持久化' "$managed" "${DM_BBR_EDIT[@]}" || return 1
    id=$DM_TX_ID
    if ! dm_tx_add_callback sysctl -w "net.core.default_qdisc=$qdisc" "net.ipv4.tcp_congestion_control=$cc"; then dm_tx_discard "$id"; return 1; fi
    for file in "${DM_BBR_EDIT[@]}"; do
        if ! content=$(dm_bbr_config_lines comment "$file") || ! printf '%s\n' "$content" | dm_atomic_write "$file"; then dm_tx_fail "$id"; return 1; fi
        cleaned+="${cleaned:+, }$file"
    done
    if [[ $DM_BBR_VALID != yes ]]; then
        local had_managed=no
        if [[ -f $managed ]]; then had_managed=yes; fi
        if ! mkdir -p -- "${managed%/*}" || ! {
            printf '# 由 Debian Manager 管理。\nnet.core.default_qdisc = fq\nnet.ipv4.tcp_congestion_control = bbr\n'
        } | dm_atomic_write "$managed"; then dm_tx_fail "$id"; return 1; fi
        if [[ $had_managed == yes ]]; then cleaned+="${cleaned:+, }$managed"; fi
    fi
    # 重新扫描全部优先级目录，确认全局加载时没有其它赋值，并仅应用本次的两个网络参数。
    if ! listing=$(dm_bbr_scan_configs) || ! dm_bbr_review "$listing" "$managed" >/dev/null || [[ $DM_BBR_VALID != yes ]] ||
        ! dm_run_quiet sysctl -w net.core.default_qdisc=fq net.ipv4.tcp_congestion_control=bbr || ! dm_bbr_runtime_matches || ! dm_tx_commit "$id"; then
        dm_err 'BBR 持久配置或内核运行态复验失败。'; dm_tx_fail "$id"; return 1
    fi
    dm_bbr_result "${DM_BBR_SOURCE:-$managed}" "$cleaned" "$id"
}

dm_bbr_enable() { dm_require_root && dm_require_supported_debian && dm_with_lock dm_bbr_enable_locked; }

dm_swap_size_mib() {
    local size=${1:-auto} memory
    if [[ $size == auto ]]; then
        memory=$(awk '$1=="MemTotal:" && $2>0 {print int(($2+1023)/1024); found=1} END {exit !found}' "${DM_ROOT:-}/proc/meminfo") || return 1
        if (( memory < 512 )); then size=512; elif (( memory > 4096 )); then size=4096; else size=$memory; fi
    fi
    dm_parse_uint "$size" 1 1048576 || { dm_err 'Swap 大小须为 1 到 1048576 MiB 的十进制整数。'; return 1; }
}

dm_swap_space_check() {
    local mb=$1 free parsed
    free=$(LC_ALL=C df -Pm -- "${DM_ROOT:-}/") || return 1
    parsed=$(awk 'NR==2 && $4 ~ /^[0-9]+$/ { print $4; found=1 } END {exit !found}' <<< "$free") || return 1
    if (( 10#$parsed < mb + 512 )); then
        dm_err "可用 ${parsed} MiB。建立 ${mb} MiB 新文件并保留旧 Swap，需要至少 $((mb + 512)) MiB。"
        return 1
    fi
}

dm_swap_names() { swapon --show=NAME --noheadings --raw; }

dm_swap_fstab() {
    local mode=$1 file="${DM_ROOT:-}/etc/fstab" content=
    if [[ -f $file ]]; then
        content=$(awk '$1=="/swapfile" && $3=="swap" {next} {print}' "$file") || return 1
    fi
    {
        if [[ -n $content ]]; then printf '%s\n' "$content"; fi
        if [[ $mode == set ]]; then printf '/swapfile none swap sw 0 0\n'; fi
    } | dm_atomic_write "$file"
}

dm_swap_allocate() {
    local path=$1 mb=$2 fs=$3 allocator=$4
    chmod 600 -- "$path" || return 1
    if [[ $fs == btrfs ]]; then truncate -s 0 -- "$path" && chattr +C -- "$path" || return 1; fi
    if [[ $allocator == fallocate ]]; then fallocate -l "${mb}M" -- "$path" || return 1
    else dd if=/dev/zero "of=$path" bs=1M "count=$mb" status=none || return 1; fi
    dm_run_quiet mkswap "$path"
}

dm_swap_restore() {
    local swap=$1 previous=$2 previous_mb=$3 previous_active=$4 fs=$5 names temporary
    [[ ! -L $swap && ! -L $previous && ( ! -e $swap || -f $swap ) ]] || return 1
    if [[ ! -f $previous && -f $DM_TX_DIR/swap-replaced ]] && (( previous_mb > 0 )); then
        dm_swap_space_check "$previous_mb" || return 1
    fi
    names=$(dm_swap_names) || return 1
    if grep -Fxq "$swap" <<< "$names"; then swapoff "$swap" || return 1; fi
    if [[ -f $previous ]]; then
        mv -fT -- "$previous" "$swap" || return 1
    elif [[ -f $DM_TX_DIR/swap-replaced ]]; then
        if (( previous_mb == 0 )); then rm -f -- "$swap" || return 1
        else
            temporary=$(mktemp -- "${swap%/*}/.debian-manager-swap.XXXXXXXX") || return 1
            if ! dm_swap_allocate "$temporary" "$previous_mb" "$fs" dd || ! mv -fT -- "$temporary" "$swap"; then
                rm -f -- "$temporary"; return 1
            fi
        fi
    fi
    if [[ $previous_active == yes ]]; then swapon "$swap" || return 1; fi
}

dm_swap_change_locked() {
    local operation=$1 mb=${2:-0} swap="${DM_ROOT:-}/swapfile" names fs previous_active=no previous_mb=0 bytes id new= previous
    local allocation=fallocate action=停用并删除 state=已停用
    [[ ! -L $swap && ( ! -e $swap || -f $swap ) ]] || { dm_err '/swapfile 不是安全的常规文件。'; return 1; }
    names=$(dm_swap_names) || return 1
    if grep -Fxq "$swap" <<< "$names"; then previous_active=yes; fi
    if [[ -n $(grep -Fxv "$swap" <<< "$names") ]]; then dm_warn '检测到其他 Swap 设备，其运行状态保持不变。'; fi
    if [[ $operation == set ]]; then dm_swap_space_check "$mb" || return 1; fi
    if [[ -f $swap ]]; then
        if [[ $previous_active == no && $(blkid -p -o value -s TYPE -- "$swap") != swap ]]; then
            dm_err '/swapfile 未识别为交换文件。'; return 1
        fi
        bytes=$(stat -c '%s' -- "$swap") || return 1
        previous_mb=$(( (bytes+1048575) / 1048576 ))
    fi
    fs=$(findmnt -n -o FSTYPE --target "${DM_ROOT:-}/") || return 1
    dm_tx_begin 'Swap 文件与开机配置' "${DM_ROOT:-}/etc/fstab" || return 1
    id=$DM_TX_ID
    previous="${DM_ROOT:-}/.debian-manager-swap-$id.previous"
    if ! dm_tx_add_callback dm_swap_restore "$swap" "$previous" "$previous_mb" "$previous_active" "$fs"; then dm_tx_discard "$id"; return 1; fi
    if [[ $operation == set ]]; then
        if ! new=$(mktemp -- "${swap%/*}/.debian-manager-swap.XXXXXXXX"); then dm_tx_discard "$id"; return 1; fi
        if [[ $fs == btrfs ]]; then allocation=dd; fi
        if ! dm_swap_allocate "$new" "$mb" "$fs" "$allocation"; then
            if [[ $allocation != fallocate ]] || ! dm_swap_allocate "$new" "$mb" "$fs" dd; then
                rm -f -- "$new"; dm_tx_discard "$id"; return 1
            fi
            allocation=dd
        fi
    fi
    if [[ $previous_active == yes ]] && ! dm_run_quiet swapoff "$swap"; then
        if [[ -n $new ]]; then rm -f -- "$new"; fi
        dm_tx_discard "$id"; return 1
    fi
    if [[ -f $swap ]] && ! mv -T -- "$swap" "$previous"; then
        if [[ -n $new ]]; then rm -f -- "$new"; fi
        dm_tx_fail "$id"; return 1
    fi
    if ! : > "$DM_TX_DIR/swap-replaced"; then if [[ -n $new ]]; then rm -f -- "$new"; fi; dm_tx_fail "$id"; return 1; fi
    if [[ $operation == set ]]; then
        if ! mv -T -- "$new" "$swap"; then rm -f -- "$new"; dm_tx_fail "$id"; return 1; fi
        if ! dm_run_quiet swapon "$swap"; then
            if [[ $allocation != fallocate ]] || ! dm_swap_allocate "$swap" "$mb" "$fs" dd || ! dm_run_quiet swapon "$swap"; then
                dm_tx_fail "$id"; return 1
            fi
        fi
        action=新建/调整
        state="${mb} MiB，已启用"
    fi
    if ! dm_swap_fstab "$operation" || ! dm_atomic_write "$DM_TX_DIR/no-post-commit-rollback" - 0600 </dev/null ||
        ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    if [[ -f $previous ]] && ! rm -f -- "$previous"; then dm_err "Swap 已生效，旧文件仍保留于 $previous。"; return 1; fi
    dm_ui_section 'Swap 配置结果'
    dm_ui_kv '操作' "$action"
    dm_ui_kv '交换文件' '/swapfile'
    dm_ui_kv '当前状态' "$state"
    dm_ui_kv '开机挂载' '/etc/fstab 已同步'
    dm_ui_kv '备份事务' "$id"
    dm_ok 'Swap 状态和开机配置已更新。'
}

dm_swap_swappiness_locked() {
    local value=$1 file="${DM_ROOT:-}/etc/sysctl.d/99-debian-mgr-swap.conf" id previous current
    previous=$(sysctl -n vm.swappiness) && dm_tx_begin 'Swap swappiness' "$file" || return 1
    id=$DM_TX_ID
    if ! dm_tx_add_callback sysctl -w "vm.swappiness=$previous"; then dm_tx_discard "$id"; return 1; fi
    if ! mkdir -p -- "${file%/*}" || ! printf 'vm.swappiness = %s\n' "$value" | dm_atomic_write "$file" ||
        ! dm_run_quiet sysctl --load="$file" || ! current=$(sysctl -n vm.swappiness) || [[ $current != "$value" ]] || ! dm_tx_commit "$id"; then
        dm_tx_fail "$id"; return 1
    fi
    dm_ui_section 'Swappiness 配置结果'
    dm_ui_kv '交换倾向' "$previous → $value"
    dm_ui_kv '配置文件' "$file"
    dm_ui_kv '备份事务' "$id"
    dm_ok "vm.swappiness 已设为 ${value}。"
}

dm_swap_summary() {
    local mode=${1:-full}
    [[ -r ${DM_ROOT:-}/proc/swaps ]] || return 0
    if [[ $mode == short ]]; then
        awk 'NR>1 {sum+=$3} END {if (sum>0) printf "%.0f MiB", sum/1024}' "${DM_ROOT:-}/proc/swaps" 2>/dev/null || :
    else
        awk 'NR>1 {sum+=$3; used+=$4} END {if (sum>0) printf "%.0f MiB (已用 %.0f MiB)", sum/1024, used/1024}' "${DM_ROOT:-}/proc/swaps" 2>/dev/null || :
    fi
}

dm_swap_manage() {
    local action=${1:-} value=${2:-} swap_mb swap_disp swappiness has_swap=no auto_mb= exit_label='返回' sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    local option last_option=2
    if [[ -z $action ]]; then
        swap_mb=$(dm_swap_summary full)
        if [[ -f ${DM_ROOT:-}/swapfile ]] || { [[ -r ${DM_ROOT:-}/proc/swaps ]] && grep -Fq '/swapfile ' "${DM_ROOT:-}/proc/swaps"; }; then
            has_swap=yes
        fi
        if [[ -n $swap_mb ]]; then swap_disp="${DM_C_GREEN:-}${swap_mb}${DM_C_RESET:-}"
        else swap_disp="${DM_C_DIM:-}未配置${DM_C_RESET:-}"; fi
        swappiness=$(sysctl -n vm.swappiness 2>/dev/null) || swappiness='未知'
        auto_mb=$(dm_swap_size_mib auto 2>/dev/null) || auto_mb=
        if [[ ${DM_IN_WIZARD:-no} == yes ]]; then exit_label='跳过此步'; fi

        dm_ui_banner 'Swap 管理' 'Debian Manager'
        dm_ui_status_strip "Swap: ${swap_disp}${sep}vm.swappiness: ${swappiness}"
        printf '\n'
        if [[ $has_swap == yes ]]; then
            dm_ui_item 1 '调整 /swapfile 大小' "自动推荐${auto_mb:+ (${auto_mb} MiB)}或自定义大小"
            dm_ui_item 2 '删除 /swapfile' '停用并同步移除 fstab 条目'
            last_option=3
        else
            dm_ui_item 1 '新建 /swapfile' "推荐 ${auto_mb:+${auto_mb} MiB }(按内存自动计算)"
        fi
        dm_ui_item "$last_option" '设置 vm.swappiness' '调整内存交换倾向 (0-200)'
        dm_ui_exit_item "$exit_label"
        local swap_default=0
        if [[ $has_swap != yes ]]; then swap_default=1; fi
        dm_ui_select option "0-$last_option" "$swap_default" || { dm_ui_cancel "$?"; return; }
        case $option in
            0) dm_ui_cancel; return ;;
            1)
                action=set
                dm_prompt value "大小，MiB [默认 auto${auto_mb:+ = ${auto_mb} MiB}]：" || { dm_ui_cancel 1; return; } ;;
            "$last_option")
                action=swappiness
                dm_prompt value 'vm.swappiness [0-200，留空取消]：' && [[ -n $value ]] || { dm_ui_cancel; return; } ;;
            2) action=delete ;;
        esac
    fi
    if [[ $action == status ]]; then swapon --show; return; fi
    dm_require_root && dm_require_supported_debian || return 1
    case $action in
        set) value=$(dm_swap_size_mib "${value:-auto}") && dm_with_lock dm_swap_change_locked set "$value" ;;
        delete)
            dm_confirm '停用并删除 /swapfile，同时更新 fstab？' DELETE-SWAPFILE || { dm_ui_cancel 1; return; }
            dm_with_lock dm_swap_change_locked delete ;;
        swappiness)
            value=$(dm_parse_uint "$value" 0 200) || { dm_err 'vm.swappiness 须为 0 至 200 的十进制整数。'; return 1; }
            dm_with_lock dm_swap_swappiness_locked "$value" ;;
        *) return 1 ;;
    esac
}

dm_hostname_change_locked() {
    local value=$1 name_file="${DM_ROOT:-}/etc/hostname" hosts="${DM_ROOT:-}/etc/hosts" old id content source=/dev/null
    old=$(hostname) || return 1
    if [[ -f $hosts ]]; then source=$hosts; fi
    content=$(awk -v name="$value" '
        $1=="127.0.1.1" && !hostname {sub(/^[^[:space:]]+[[:space:]]+[^[:space:]#]+/, "127.0.1.1\t" name); hostname=1}
        $1=="::1" {for(i=2;i<=NF && $i !~ /^#/;i++) if($i=="localhost") loopback=1}
        {print}
        END {if(!hostname) print "127.0.1.1\t" name; if(!loopback) print "::1\tlocalhost"}' "$source") || return 1
    dm_tx_begin '主机名与 hosts' "$name_file" "$hosts" || return 1
    id=$DM_TX_ID
    if ! dm_tx_add_callback hostname "$old"; then dm_tx_discard "$id"; return 1; fi
    if ! printf '%s\n' "$value" | dm_atomic_write "$name_file" || ! printf '%s\n' "$content" | dm_atomic_write "$hosts" ||
        ! dm_run_quiet hostname "$value" || [[ $(hostname) != "$value" ]] || ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    dm_ui_section '主机名配置结果'
    dm_ui_kv '原主机名' "$old"
    dm_ui_kv '新主机名' "$value"
    dm_ui_kv '同步文件' '/etc/hostname, /etc/hosts'
    dm_ui_kv '备份事务' "$id"
    dm_ok "主机名已更新为 $value。"
}

dm_hostname_configure() {
    local value=${1:-} config
    dm_require_root && dm_require_supported_debian || return 1
    if [[ -z $value ]]; then dm_prompt value "新主机名 [debian$DM_DEBIAN_VERSION]：" || { dm_ui_cancel 1; return; }; value=${value:-debian$DM_DEBIAN_VERSION}; fi
    [[ $value =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] || { dm_err '主机名须为 1–63 个字母、数字或短横线，首尾须为字母或数字。'; return 1; }
    for config in "${DM_ROOT:-}/etc/cloud/cloud.cfg" "${DM_ROOT:-}"/etc/cloud/cloud.cfg.d/*.cfg; do
        [[ -f $config ]] || continue
        if grep -Eq '^[[:blank:]]*manage_etc_hosts:[[:blank:]]*(true|yes|localhost)([[:blank:]#]|$)' "$config"; then
            dm_warn "cloud-init 可能重写 hosts，配置见 $config。"
        fi
    done
    dm_with_lock dm_hostname_change_locked "$value"
}

dm_system_local_time() {
    local tz=${1:-}
    if [[ $tz == UTC || $tz == Etc/UTC ]]; then
        TZ=UTC0 date '+%Y-%m-%d %H:%M:%S UTC'
    elif [[ -z ${DM_ROOT:-} ]] && dm_valid_zoneinfo "$tz" 2>/dev/null; then
        TZ=":$tz" date '+%Y-%m-%d %H:%M:%S %Z'
    else
        env -u TZ date '+%Y-%m-%d %H:%M:%S %Z'
    fi
}

dm_timezone_set_locked() {
    local zone=$1 id current
    dm_tx_begin '系统时区' "${DM_ROOT:-}/etc/localtime" "${DM_ROOT:-}/etc/timezone" || return 1
    id=$DM_TX_ID
    if ! dm_run_quiet timedatectl set-timezone "$zone" || ! current=$(timedatectl show -p Timezone --value) || [[ -z $current ]] ||
        { [[ -f ${DM_ROOT:-}/etc/timezone ]] && ! printf '%s\n' "$zone" | dm_atomic_write "${DM_ROOT:-}/etc/timezone"; } || ! dm_tx_commit "$id"; then
        dm_tx_fail "$id"; return 1
    fi
    dm_ui_section '时区配置结果'
    dm_ui_kv '当前时区' "$current"
    dm_ui_kv '本地时间' "$(dm_system_local_time "$current")"
    dm_ui_kv '备份事务' "$id"
    dm_ok "时区已设为 $current。"
}

# 读入调用方的局部状态；兼容只提供可读状态的 timedatectl 环境。
dm_ntp_read() {
    local details show_error= key value line result=0
    if ! details=$(LC_ALL=C timedatectl show 2>&1); then show_error=$details; details=; fi
    while IFS='=' read -r key value; do
        case $key in
            Timezone) ntp_zone=$value ;;
            NTP) ntp_enabled=$value ;;
            NTPSynchronized) ntp_sync=$value ;;
            LocalRTC) ntp_local_rtc=$value ;;
        esac
    done <<< "$details"
    if [[ -z $ntp_zone || -z $ntp_enabled || -z $ntp_sync ]]; then
        line=$details
        details=$(LC_ALL=C timedatectl status 2>&1) || result=$?
        if (( result != 0 )); then
            if [[ -n $show_error ]]; then printf '%s\n' "$show_error" >&2; fi
            if [[ -n $details ]]; then printf '%s\n' "$details" >&2; fi
            return "$result"
        fi
        if [[ -z $ntp_zone && $line =~ ^[a-zA-Z0-9_+.-]+(/[a-zA-Z0-9_+.-]+)*$ ]]; then ntp_zone=$line; fi
        while IFS= read -r line; do
            line=${line#"${line%%[![:blank:]]*}"}
            case $line in
                'Time zone: '*) ntp_zone=${line#*: }; ntp_zone=${ntp_zone%% *} ;;
                'NTP service: active') ntp_enabled=yes ;;
                'NTP service: inactive') ntp_enabled=no ;;
                'System clock synchronized: '*) ntp_sync=${line#*: } ;;
                'RTC in local TZ: '*) ntp_local_rtc=${line#*: } ;;
            esac
        done <<< "$details"
    fi
    case $ntp_enabled in yes) ntp_enabled=已开启 ;; no) ntp_enabled=未开启 ;; *) ntp_enabled=未知 ;; esac
    case $ntp_sync in yes) ntp_sync=已同步 ;; no) ntp_sync=尚未同步 ;; *) ntp_sync=未知 ;; esac
    case ${ntp_local_rtc:-} in
        yes) ntp_local_rtc="${DM_C_YELLOW:-}本地时间（建议设为 UTC）${DM_C_RESET:-}" ;;
        no) ntp_local_rtc='UTC' ;;
        *) ntp_local_rtc= ;;
    esac
}

dm_ntp_status() {
    local unit active= ntp_zone= ntp_enabled= ntp_sync= ntp_local_rtc=
    for unit in chrony.service systemd-timesyncd.service ntpsec.service; do
        if dm_service_active "$unit"; then active+="${active:+, }$unit"; fi
    done
    dm_ntp_read || return "$?"
    dm_ui_section '时间同步详情'
    dm_ui_kv '本地时间' "$(dm_system_local_time "$ntp_zone")"
    dm_ui_kv 'UTC 时间' "$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    dm_ui_kv '系统时区' "${ntp_zone:-未知}"
    local svc_disp=${active:-未发现活动服务}
    if [[ -z $active && $ntp_enabled == 已开启 ]]; then svc_disp='服务名称未识别'; fi
    dm_ui_kv '时间服务' "$svc_disp"
    dm_ui_kv 'NTP 开关' "$ntp_enabled"
    dm_ui_kv '时钟同步' "$ntp_sync"
    if [[ -n $ntp_local_rtc ]]; then dm_ui_kv '硬件时钟' "$ntp_local_rtc"; fi
}

dm_ntp_enable_locked() {
    local unit selected= enabled=no id= active=no ntp_zone= ntp_enabled= ntp_sync= ntp_local_rtc=
    dm_tx_no_pending || return 1
    for unit in chrony.service systemd-timesyncd.service ntpsec.service; do
        if dm_service_active "$unit"; then selected=$unit; active=yes; break; fi
        if [[ -z $selected && $(systemctl show -p LoadState --value "$unit") == loaded ]]; then selected=$unit; fi
    done
    [[ -n $selected ]] || { dm_err '未发现已安装的 chrony、systemd-timesyncd 或 ntpsec 服务。'; return 1; }
    if [[ $active == yes ]]; then
        dm_ntp_read || return "$?"
    else
        if systemctl is-enabled --quiet "$selected"; then enabled=yes; fi
        dm_tx_begin '启用 NTP' || return 1
        id=$DM_TX_ID
        if ! dm_tx_add_callback systemctl stop "$selected" || { [[ $enabled == no ]] && ! dm_tx_add_callback systemctl disable "$selected"; }; then
            dm_tx_discard "$id"; return 1
        fi
        if ! dm_run_quiet systemctl enable --now "$selected" || ! dm_service_active "$selected" || ! dm_ntp_read || ! dm_tx_commit "$id"; then
            dm_tx_fail "$id"; return 1
        fi
    fi
    dm_ui_section 'NTP 同步结果'
    dm_ui_kv '时间服务' "$selected"
    dm_ui_kv '运行状态' "${DM_C_GREEN:-}运行中${DM_C_RESET:-}"
    dm_ui_kv '时钟同步' "$ntp_sync"
    dm_ui_kv '当前时区' "${ntp_zone:-未知}"
    if [[ -n $id ]]; then
        dm_ui_kv '备份事务' "$id"
        dm_ok '已启用 NTP 时间服务。'
    else
        dm_ok '时间服务已运行，无需重复启用。'
    fi
}

dm_timezone_and_ntp() {
    local zone=${1:-} selected actual cur_tz ntp_unit= unit ntp_disp rec_tz= tz_note= idx exit_label='返回' sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    local -a base_zones=(Asia/Shanghai UTC Asia/Singapore Asia/Tokyo America/New_York Europe/London)
    local -a base_descs=('中国标准时间 (UTC+8)' '协调世界时 (UTC+0)' '新加坡时间 (UTC+8)' '日本标准时间 (UTC+9)' '美国东部时间' '英国时间')
    local -a zones=() descs=()
    if [[ $zone == status ]]; then dm_ntp_status; return; fi
    dm_require_root && dm_require_supported_debian && dm_has_systemd || return 1
    if [[ -z $zone ]]; then
        dm_probe_ip_geo
        cur_tz=$(timedatectl show -p Timezone --value 2>/dev/null) || cur_tz='未知'
        for unit in chrony.service systemd-timesyncd.service ntpsec.service; do
            if dm_service_active "$unit"; then ntp_unit=${unit%.service}; break; fi
        done
        if [[ -n $ntp_unit ]]; then ntp_disp="${DM_C_GREEN:-}已启用 (${ntp_unit})${DM_C_RESET:-}"
        else ntp_disp="${DM_C_YELLOW:-}未启用${DM_C_RESET:-}"; fi
        if [[ -n ${DM_GEO_TZ:-} ]]; then
            rec_tz=$DM_GEO_TZ
            zones+=("$rec_tz")
            descs+=('推荐 · 当前公网 IP 属地时区')
            if [[ $cur_tz == "$rec_tz" ]]; then tz_note=" ${DM_C_GREEN:-}(已匹配 IP 属地)${DM_C_RESET:-}"; fi
        fi
        for idx in "${!base_zones[@]}"; do
            if [[ ${base_zones[idx]} == "$rec_tz" ]]; then continue; fi
            zones+=("${base_zones[idx]}")
            if [[ -z $rec_tz && ${base_zones[idx]} == Asia/Shanghai ]]; then
                descs+=("${base_descs[idx]} (默认)")
            else
                descs+=("${base_descs[idx]}")
            fi
        done
        local n_zones=${#zones[@]} manual_idx ntp_idx
        manual_idx=$((n_zones + 1))
        ntp_idx=$((n_zones + 2))
        if [[ ${DM_IN_WIZARD:-no} == yes ]]; then exit_label='跳过此步'; fi

        while :; do
            dm_ui_banner '时区与 NTP' 'Debian Manager'
            dm_ui_status_strip "时区: ${cur_tz}${tz_note}${sep}NTP: ${ntp_disp}"
            printf '\n'
            for idx in "${!zones[@]}"; do
                dm_ui_item "$((idx + 1))" "${zones[idx]}" "${descs[idx]}"
            done
            dm_ui_item "$manual_idx" '手动输入时区' '输入完整 IANA 时区名'
            if [[ -n $ntp_unit ]]; then
                dm_ui_item "$ntp_idx" '查看时间同步详情' '查看时间、时区及同步状态'
            else
                dm_ui_item "$ntp_idx" '启用 NTP' '启用系统时间同步服务'
            fi
            dm_ui_exit_item "$exit_label"
            dm_ui_select selected "0-${ntp_idx}" 1 || { dm_ui_cancel "$?"; return; }
            case $selected in
                0) dm_ui_cancel; return ;;
                "$manual_idx")
                    dm_prompt zone '输入时区名称（留空取消）：' && [[ -n $zone ]] || { dm_ui_cancel; return; } ;;
                "$ntp_idx")
                    if [[ -n $ntp_unit ]]; then
                        dm_ui_banner '时间同步详情' 'Debian Manager'
                        dm_ntp_status || dm_warn '无法读取时间同步状态。'
                        dm_ui_page_end
                        dm_pause || return "$?"
                        continue
                    fi
                    zone=ntp ;;
                *) zone=${zones[selected-1]} ;;
            esac
            break
        done
    fi
    if [[ $zone == ntp ]]; then dm_with_lock dm_ntp_enable_locked; return; fi
    [[ $zone =~ ^[a-zA-Z0-9_+.-]+(/[a-zA-Z0-9_+.-]+)*$ ]] || { dm_err '请输入有效的 IANA 时区名称。'; return 1; }
    actual=$(realpath -e -- "${DM_ROOT:-}/usr/share/zoneinfo/$zone") || { dm_err '找不到该时区。'; return 1; }
    [[ $actual == "${DM_ROOT:-}/usr/share/zoneinfo/"* && -f $actual && $(head -c 4 "$actual") == TZif ]] ||
        { dm_err '路径不是有效的时区数据文件。'; return 1; }
    dm_with_lock dm_timezone_set_locked "$zone"
}

dm_balloon_locked() {
    local action=$1 file="${DM_ROOT:-}/etc/modprobe.d/99-debian-mgr-virtio-balloon.conf" id label
    if [[ -e $file || -L $file ]]; then
        [[ ! -L $file ]] && grep -Fxq '# 由 Debian Manager 管理。' "$file" || { dm_err "受管路径已用于其他配置：$file"; return 1; }
    fi
    dm_tx_begin 'KVM virtio_balloon' "$file" || return 1
    id=$DM_TX_ID
    if [[ $action == block ]]; then
        if ! mkdir -p -- "${file%/*}" || ! printf '# 由 Debian Manager 管理。\nblacklist virtio_balloon\n' | dm_atomic_write "$file"; then dm_tx_fail "$id"; return 1; fi
        label='添加黑名单屏蔽'
    else
        if ! rm -f -- "$file"; then dm_tx_fail "$id"; return 1; fi
        label='恢复自动加载'
    fi
    if ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    dm_ui_section 'KVM virtio_balloon 结果'
    dm_ui_kv '操作' "$label"
    dm_ui_kv '配置文件' "$file"
    dm_ui_kv '生效时机' '下次启动，不改变当前模块状态'
    dm_ui_kv '备份事务' "$id"
    dm_ok 'virtio_balloon 自动加载配置已更新。'
}

dm_virtio_balloon_toggle() {
    local action=${1:-} virt file="${DM_ROOT:-}/etc/modprobe.d/99-debian-mgr-virtio-balloon.conf"
    dm_require_root && dm_require_supported_debian || return 1
    virt=$(systemd-detect-virt --vm) && [[ $virt == kvm || $virt == qemu ]] || { dm_err '未检测到 KVM 虚拟机。'; return 1; }
    if [[ -d ${DM_ROOT:-}/sys/module/virtio_balloon ]]; then dm_log 'virtio_balloon 当前已加载。'; else dm_log 'virtio_balloon 当前未加载。'; fi
    if [[ -z $action ]]; then
        if [[ -f $file ]]; then
            dm_confirm '当前已配置屏蔽，是否恢复 virtio_balloon 自动加载？' || { dm_ui_cancel; return; }
            action=restore
        else
            dm_confirm '是否添加黑名单以在下次启动时屏蔽 virtio_balloon？' || { dm_ui_cancel; return; }
            action=block
        fi
    fi
    [[ $action == block || $action == restore ]] && dm_with_lock dm_balloon_locked "$action"
}

dm_shell_color_locked() {
    local file="${DM_ROOT:-}/root/.bashrc" colors="${DM_ROOT:-}/root/.dircolors" id content
    [[ ! -L $file ]] || { dm_err 'root 的 .bashrc 是软链接，请先确认目标文件。'; return 1; }
    content=$(dm_remove_managed_block "$file" 'LS COLOR') || return 1
    dm_tx_begin '终端 ls 配色' "$file" || return 1
    id=$DM_TX_ID
    if ! {
        if [[ -n $content ]]; then printf '%s\n' "$content"; fi
        printf "# BEGIN DEBIAN-MANAGER LS COLOR\nalias ls='ls --color=auto'\n"
        if command -v dircolors >/dev/null && [[ -r $colors ]] && dircolors -b "$colors" >/dev/null; then
            printf '%s\n' 'if command -v dircolors >/dev/null && [ -r "$HOME/.dircolors" ]; then' \
                '    eval "$(dircolors -b "$HOME/.dircolors")"' 'fi'
        fi
        printf '# END DEBIAN-MANAGER LS COLOR\n'
    } | dm_atomic_write "$file" || ! dm_tx_commit "$id"; then dm_tx_fail "$id"; return 1; fi
    dm_ui_section '终端 ls 配色结果'
    dm_ui_kv '配置文件' "$file"
    dm_ui_kv '生效方式' '重新登录或 source /root/.bashrc'
    dm_ui_kv '备份事务' "$id"
    dm_ok '终端 ls 配色已配置。'
}

dm_shell_color_configure() { dm_require_root && dm_require_supported_debian && dm_with_lock dm_shell_color_locked; }

dm_clear_login_logs_locked() {
    local file links output freed
    local -a logs=()
    dm_tx_no_pending && command -v journalctl >/dev/null || return 1
    for file in "${DM_ROOT:-}"/var/log/{auth.log,wtmp,btmp}; do
        if [[ ! -e $file && ! -L $file ]]; then continue; fi
        [[ -f $file && ! -L $file ]] && links=$(stat -c '%h' -- "$file") && [[ $links == 1 ]] ||
            { dm_err "日志路径不是安全的常规文件：$file"; return 1; }
        logs+=("$file")
    done
    dm_warn "将永久清空 ${DM_ROOT:-}/var/log 的现存登录日志和整机 journal 归档。"
    dm_confirm '日志清理不可恢复，继续？' CLEAR-LOGS || { dm_ui_cancel 1; return; }
    for file in "${logs[@]}"; do
        [[ -f $file && ! -L $file && $(stat -c '%h' -- "$file") == 1 ]] && truncate -s 0 -- "$file" ||
            { dm_err "清理中断于 $file，先前已清空的日志无法恢复。"; return 1; }
    done
    if ! output=$(LC_ALL=C journalctl --rotate --vacuum-size=1 2>&1); then
        if [[ -n $output ]]; then printf '%s\n' "$output" >&2; fi
        dm_err 'journal 清理失败，已清空的文本日志无法恢复。'
        return 1
    fi
    freed=$(awk -F 'freed | of archived journals' '/Vacuuming done, freed .* of archived journals/ {
        printf "%s%s", separator, $2; separator=" + "
    }' <<< "$output")
    dm_ui_section '登录日志清理结果'
    dm_ui_kv '已清空日志' "${logs[*]:-无现存文件}"
    if [[ -n $freed ]]; then freed="释放空间 $freed"; else freed='已完成归档清理'; fi
    dm_ui_kv 'Journal 归档' "$freed"
    dm_ok '登录日志与 journal 归档已清空。'
}

dm_clear_login_logs() { dm_require_root && dm_require_supported_debian && dm_with_lock dm_clear_login_logs_locked; }

dm_system_menu() {
    local selection host tz cc cc_disp swap_mb swap_disp balloon_blocked=no sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    while :; do
        host=$(hostname 2>/dev/null) || host='未知'
        tz=$(timedatectl show -p Timezone --value 2>/dev/null) || tz='未知'
        cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null) || cc='未知'
        if [[ $cc == bbr ]]; then cc_disp="${DM_C_GREEN:-}bbr${DM_C_RESET:-}"
        else cc_disp="${DM_C_DIM:-}${cc}${DM_C_RESET:-}"; fi
        swap_mb=$(dm_swap_summary short)
        if [[ -n $swap_mb ]]; then swap_disp="${DM_C_GREEN:-}${swap_mb}${DM_C_RESET:-}"
        else swap_disp="${DM_C_DIM:-}未配置${DM_C_RESET:-}"; fi
        balloon_blocked=no
        if [[ -f ${DM_ROOT:-}/etc/modprobe.d/99-debian-mgr-virtio-balloon.conf ]]; then balloon_blocked=yes; fi

        dm_ui_banner '系统维护' 'Debian Manager'
        dm_ui_status_strip "主机: ${host}${sep}时区: ${tz}${sep}BBR: ${cc_disp}${sep}Swap: ${swap_disp}"
        printf '\n'
        dm_ui_item 1 '主机名与 hosts' '修改主机名并同步 /etc/hosts'
        dm_ui_item 2 '时区与 NTP' '切换系统时区或启用时间同步'
        dm_ui_item 3 'Swap 管理' '新建、调整或删除 /swapfile'
        dm_ui_item 4 'BBR 拥塞控制' '查看状态、清理冲突并启用 fq + bbr'
        if [[ $balloon_blocked == yes ]]; then
            dm_ui_item 5 '恢复 KVM virtio_balloon' '移除黑名单，恢复内存气球驱动'
        else
            dm_ui_item 5 '屏蔽 KVM virtio_balloon' '下次启动起禁用内存气球驱动'
        fi
        dm_ui_item 6 'root 终端配色' '配置 ls 彩色高亮'
        dm_ui_item 7 '清理登录日志' '永久清空登录记录与 journal'
        dm_ui_exit_item '返回主菜单'
        dm_ui_select selection '0-7' || { local rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
        case $selection in
            0) return 0 ;;
            1) dm_ui_run '主机名未修改。' dm_hostname_configure ;;
            2) dm_ui_run '时区与 NTP 操作未完成。' dm_timezone_and_ntp ;;
            3) dm_ui_run 'Swap 操作未完成。' dm_swap_manage ;;
            4) dm_bbr_manage ;;
            5) dm_ui_run 'virtio_balloon 操作未完成。' dm_virtio_balloon_toggle ;;
            6) dm_ui_run '终端配色未配置完成。' dm_shell_color_configure ;;
            7) dm_ui_run '清理未完成。' dm_clear_login_logs ;;
        esac || { local rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
    done
}

# 模块 70_init_menu
# 入口：初始化向导、交互菜单、CLI 路由和事务维护。

dm_usage() {
    cat <<'DM_HELP'
Debian Manager · Debian 11 / 12 / 13

用法：bash Debian_Manager.sh [命令]
  --help | -h                         显示此帮助
  --version | -V                      显示版本
  status | diagnose                   系统总览或网络诊断
  ipv6 status                         查看 IPv6 与联动状态
  ipv6 on|off [--yes] [--timeout 秒]   启用或关闭 IPv6，应用后须确认
  ipv6 confirm 事务编号               保留经过连通性验证的 IPv6 配置
  dns status                          查看 DNS 管理模式、服务器与强制 TCP 策略
  dns force-tcp on|off                开启或关闭静态 resolv.conf 的强制 TCP 解析
  apt mirror 镜像域名 [on|off]        更换镜像，可显式启用 backports
  apt force-ipv4 on|off                设置 APT 的 IPv4 传输策略
  bbr status|enable                   查看或启用并规范 BBR
  ssh status                          查看 SSH 策略
  rollback list|事务编号              查看事务或回滚指定事务

在交互终端以 root 运行且省略命令时，进入中文菜单。
DM_HELP
}

dm_require_menu_root() {
    if dm_require_root; then return 0; fi
    printf '交互菜单入口：sudo -H -E -- bash %q\n' "$0" >&2
    return 1
}

dm_safe_reboot_locked() {
    dm_tx_no_pending && dm_has_systemd || return 1
    dm_confirm '立即重启主机并断开当前连接？' REBOOT || { dm_ui_cancel 1; return; }
    dm_run_quiet systemctl reboot || return "$?"
    dm_ui_section '安全重启结果'
    dm_ui_kv '请求状态' '系统已接受重启请求'
    dm_ok '主机即将重启。'
}

dm_tx_menu() {
    local selection id state name total pending pend_disp sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    while :; do
        total=0 pending=0
        while IFS=$'\t' read -r id state name; do
            [[ -n $id ]] || continue
            total=$((total+1))
            case $state in pending|rollback-failed) pending=$((pending+1)) ;; esac
        done < <(dm_tx_list)
        if (( pending > 0 )); then pend_disp="${DM_C_YELLOW:-}${pending} 条待处理${DM_C_RESET:-}"
        else pend_disp="${DM_C_GREEN:-}无待处理${DM_C_RESET:-}"; fi

        dm_ui_banner '事务历史与安全重启' 'Debian Manager'
        dm_ui_status_strip "历史事务: ${total} 条${sep}${pend_disp}"
        printf '\n'
        dm_ui_item 1 '查看事务列表' '列出已提交、待确认与回滚记录'
        dm_ui_item 2 '回滚指定事务' '恢复事务快照与运行状态'
        dm_ui_item 3 '安全重启' '检查无挂起事务后重启主机'
        dm_ui_exit_item '返回主菜单'
        dm_ui_select selection '0-3' || return 0
        case $selection in
            0) return 0 ;;
            1)
                dm_ui_banner '事务历史列表' 'Debian Manager'
                dm_tx_show_table
                dm_ui_page_end; dm_pause ;;
            2)
                dm_ui_banner '回滚指定事务' 'Debian Manager'
                dm_tx_show_table
                if (( total == 0 )); then
                    dm_ui_page_end; dm_pause
                else
                    printf '\n'
                    dm_prompt id '要回滚的事务编号（留空返回）：' && [[ -n $id ]] || continue
                    if dm_tx_dir "$id" >/dev/null; then
                        dm_confirm "恢复 $id 所记录的配置与运行状态？" "ROLLBACK $id" || continue
                        dm_ui_run '回滚未完成。' dm_tx_rollback "$id"
                    else
                        dm_warn '事务编号格式无效。'
                        dm_pause
                    fi
                fi ;;
            3) dm_ui_run '主机未重启。' dm_with_lock dm_safe_reboot_locked ;;
        esac || { local rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
    done
}

dm_apt_menu() {
    local selection v4_state v4_disp host_disp sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    while :; do
        v4_state=$(dm_apt_force_ipv4_state 2>/dev/null) || v4_state='关闭'
        if [[ $v4_state == 开启 ]]; then v4_disp="${DM_C_GREEN:-}开启${DM_C_RESET:-}"
        else v4_disp="${DM_C_DIM:-}关闭${DM_C_RESET:-}"; fi
        host_disp=$(dm_apt_current_host 2>/dev/null) || host_disp=
        if [[ -z $host_disp ]]; then host_disp="${DM_C_DIM:-}未配置${DM_C_RESET:-}"; fi

        dm_ui_banner 'APT 源与基础工具' 'Debian Manager'
        dm_ui_status_strip "镜像: ${host_disp}${sep}ForceIPv4: ${v4_disp}"
        printf '\n'
        dm_ui_item 1 '切换 APT 镜像' '官方 CDN 或国内主流镜像'
        dm_ui_item 2 '安装基础工具' 'curl、git、vim、htop 等常用包'
        dm_ui_item 3 '安装 Python 3 与 venv' '配置 python3、venv 与 python 命令'
        if [[ $v4_state == 开启 ]]; then
            dm_ui_item 4 '关闭 APT ForceIPv4' '恢复默认双栈连接'
        else
            dm_ui_item 4 '开启 APT ForceIPv4' '强制 APT 仅走 IPv4'
        fi
        dm_ui_item 5 '清理无用软件包' '预览并执行 autoremove'
        dm_ui_exit_item '返回主菜单'
        dm_ui_select selection '0-5' || return 0
        case $selection in
            0) return 0 ;;
            1) dm_ui_run '镜像未切换。' dm_apt_apply_mirror ;;
            2) dm_ui_run '安装未完成。' dm_install_base_tools ;;
            3) dm_ui_run 'Python 环境未配置完成。' dm_install_python_env ;;
            4)
                if [[ $v4_state == 开启 ]]; then dm_ui_run '未能设置传输策略。' dm_apt_set_force_ipv4 off
                else dm_ui_run '未能设置传输策略。' dm_apt_set_force_ipv4 on; fi ;;
            5) dm_ui_run '清理未完成。' dm_apt_cleanup ;;
        esac || { local rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
    done
}

dm_status_menu() {
    local selection sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    while :; do
        dm_ui_banner '系统状态与网络诊断' 'Debian Manager'
        dm_ui_status_strip "Debian ${DM_DEBIAN_VERSION} (${DM_DEBIAN_CODENAME})${sep}内核 $(uname -r)"
        printf '\n'
        dm_ui_item 1 '系统状态总览' '硬件、网络、SSH、防火墙与内核'
        dm_ui_item 2 '网络分层诊断' '路由、DNS 解析与连通性探测'
        dm_ui_exit_item '返回主菜单'
        dm_ui_select selection '0-2' || return 0
        case $selection in
            0) return 0 ;;
            1)
                dm_ui_banner '系统状态总览' 'Debian Manager'
                dm_show_status_overview || dm_warn '总览不完整。'
                dm_ui_page_end; dm_pause ;;
            2)
                dm_ui_banner '网络分层诊断' 'Debian Manager'
                dm_diagnose_network || dm_warn '诊断未完成。'
                dm_ui_page_end; dm_pause ;;
        esac || { local rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
    done
}

dm_init_ipv6() {
    local option v6_on=no r6 iface val exit_label='返回' target=on state
    r6=$(dm_default_ifaces 6 2>/dev/null) || r6=
    if [[ -n $r6 ]]; then v6_on=yes
    else
        while IFS= read -r iface; do
            [[ -n $iface ]] || continue
            val=$(<"${DM_ROOT:-}/proc/sys/net/ipv6/conf/$iface/disable_ipv6")
            if [[ $val == 0 ]]; then v6_on=yes; break; fi
        done < <(dm_ipv6_ifaces)
    fi
    if [[ $v6_on == yes ]]; then
        state="${DM_C_GREEN:-}已开启${DM_C_RESET:-}"
        target=off
    else
        state="${DM_C_DIM:-}已关闭${DM_C_RESET:-}"
    fi
    dm_ui_banner '切换 IPv6 策略' 'Debian Manager'
    dm_ui_status_strip "IPv6: $state"
    printf '\n'
    if [[ $v6_on == yes ]]; then
        dm_ui_item 1 '关闭 IPv6' '联动关闭并启用超时自动回滚'
    else
        dm_ui_item 1 '启用 IPv6' '联动网络、DNS、UFW、Fail2Ban 与 APT'
    fi
    if [[ ${DM_IN_WIZARD:-no} == yes ]]; then exit_label='跳过此步'; fi
    dm_ui_exit_item "$exit_label"
    dm_ui_select option '0-1' 0 || { dm_ui_cancel "$?"; return; }
    case $option in
        0) dm_ui_cancel 0; return ;;
        1) dm_ipv6_toggle "$target" ;;
    esac
}

dm_init_wizard() {
    local selection step index result failures=0 step_no=0 total_steps rc
    local DM_IN_WIZARD=no DM_WIZARD_STEP= DM_UI_CANCELLED=no DM_UI_INPUT_CLOSED=no DM_UI_NEEDS_PAUSE=no
    local -a selected=() summary=() choices=() ordered=()
    local -a labels=('APT 换源' '安装基础工具' '时区与 NTP' '开启 BBR' '配置 Swap' 'UFW 封禁 SMTP 25' '配置 DNS' '切换 IPv6 策略')
    local -a descs=('按 IP 属地推荐官方或国内镜像' '安装 curl、git、vim、htop 等常用包' '按公网 IP 自动推荐属地时区与 NTP' '清理冲突并写入唯一 fq + bbr' '按内存自动推荐大小并创建 /swapfile' '阻断入站与出站 25 端口' '按 IP 属地推荐国际或国内 DNS' '切换 IPv6 开关并联动系统配置')
    local -a actions=(dm_apt_apply_mirror dm_install_base_tools dm_timezone_and_ntp dm_bbr_enable dm_swap_manage dm_ufw_block_smtp25 dm_dns_configure dm_init_ipv6)
    local -a has_banner=(yes no yes no yes no yes yes)
    if ! { dm_require_root && dm_require_supported_debian; }; then
        dm_pause || return "$?"
        return 1
    fi
    dm_probe_ip_geo
    dm_ui_banner '新机初始化向导' '勾选任务'
    dm_ui_status_strip "Debian ${DM_DEBIAN_VERSION} (${DM_DEBIAN_CODENAME})  ${DM_C_DIM:-}|${DM_C_RESET:-}  内核 $(uname -r)${DM_GEO_COUNTRY:+  ${DM_C_DIM:-}|${DM_C_RESET:-}  地区 ${DM_GEO_COUNTRY}}"
    printf '\n'
    for index in "${!labels[@]}"; do dm_ui_item "$((index+1))" "${labels[index]}" "${descs[index]}"; done
    dm_ui_exit_item '返回主菜单'
    while :; do
        dm_ui_flush_input
        printf '\n'
        dm_ui_rule
        printf '  %s输入任务编号（空格分隔，默认 1 2 3 4 5；输入 all 全选，输入 0 返回）%s\n' "${DM_C_CYAN:-}" "${DM_C_RESET:-}"
        dm_prompt selection '  > ' || return 0
        IFS=$' \t' read -r -a choices <<< "$selection"
        if (( ${#choices[@]} == 0 )); then choices=(1 2 3 4 5)
        elif [[ ${#choices[@]} == 1 && ${choices[0],,} == all ]]; then choices=(1 2 3 4 5 6 7 8)
        elif [[ ${#choices[@]} == 1 && ${choices[0]} == 0 ]]; then return 0; fi
        selected=()
        for step in "${choices[@]}"; do
            if [[ ! $step =~ ^[1-8]$ ]]; then
                dm_err "任务编号无效：$step"
                dm_pause '按回车重新选择…' || return "$?"
                continue 2
            fi
            selected[step-1]=yes
        done
        break
    done
    for index in "${!selected[@]}"; do ordered+=("$index"); done
    total_steps=${#ordered[@]}
    dm_ui_section '本次执行预览'
    for index in "${ordered[@]}"; do printf '    %s·%s %s\n' "${DM_C_CYAN:-}" "${DM_C_RESET:-}" "${labels[index]}"; done
    dm_confirm '按上述顺序执行？具体参数将在对应步骤中确认。' || return 0
    DM_IN_WIZARD=yes
    for index in "${ordered[@]}"; do
        step_no=$((step_no + 1))
        DM_WIZARD_STEP="新机初始化 (${step_no}/${total_steps})"
        if [[ ${has_banner[index]} != yes ]]; then
            dm_ui_banner "${labels[index]}" "$DM_WIZARD_STEP"
            printf '\n'
        fi
        rc=0
        DM_UI_CANCELLED=no
        DM_UI_NEEDS_PAUSE=no
        "${actions[index]}" || rc=$?
        if (( rc >= 128 )); then return "$rc"; fi
        if [[ $DM_UI_INPUT_CLOSED == yes ]]; then return 1; fi
        if [[ $DM_UI_CANCELLED == yes ]]; then
            result="${DM_C_DIM:-}已跳过${DM_C_RESET:-}"
        elif (( rc == 0 )); then
            result="${DM_C_GREEN:-}已执行${DM_C_RESET:-}"
        else
            result="${DM_C_YELLOW:-}未完成${DM_C_RESET:-}"
            failures=$((failures+1))
            dm_warn "${labels[index]}：操作未完成。"
        fi
        summary[index]=$result
        if [[ $DM_UI_CANCELLED != yes || $DM_UI_NEEDS_PAUSE == yes ]]; then
            dm_ui_page_end
            if (( step_no < total_steps )); then
                dm_pause "按回车进入下一步 (${step_no}/${total_steps})…" || return "$?"
            else
                dm_pause '按回车查看初始化摘要…' || return "$?"
            fi
        fi
    done
    DM_IN_WIZARD=no
    DM_WIZARD_STEP=
    dm_ui_banner '初始化执行摘要' '新机初始化'
    dm_ui_section '执行结果汇总'
    for index in "${ordered[@]}"; do dm_ui_kv "${labels[index]}" "${summary[index]}" 18; done
    if (( failures == 0 )); then dm_ok '初始化向导执行结束。'; fi
    if dm_tx_no_pending; then printf '\n'; dm_log '可在事务历史菜单安全重启，当前初始化不会自行重启。'; fi
    dm_ui_page_end
    dm_pause || return "$?"
    (( failures == 0 ))
}

dm_menu_ssh_summary() {
    local ports= cfg= permit= pw= kbd= methods= auth= color=${DM_C_DIM:-}
    if ! dm_service_active ssh.service && ! dm_service_active ssh.socket; then
        printf '%s未运行%s' "${DM_C_RED:-}" "${DM_C_RESET:-}"
        return 0
    fi
    ports=$(dm_ssh_ports 2>/dev/null | paste -sd ',' -) || ports=
    cfg=$(dm_ssh_effective root 2>/dev/null) || cfg=$(dm_ssh_config 2>/dev/null) || cfg=
    if [[ -z $ports && -n $cfg ]]; then
        ports=$(awk '$1=="port" { print $2 }' <<< "$cfg" | paste -sd ',' -) || ports=
    fi
    if [[ -n $cfg ]]; then
        permit=$(dm_ssh_value permitrootlogin "$cfg")
        pw=$(dm_ssh_value passwordauthentication "$cfg")
        kbd=$(dm_ssh_value kbdinteractiveauthentication "$cfg")
        methods=$(dm_ssh_value authenticationmethods "$cfg")
        if [[ $permit == no ]]; then
            auth='禁 root'
            color=${DM_C_GREEN:-}
        elif [[ $permit == prohibit-password || $permit == without-password || $methods == publickey || ( $pw == no && $kbd == no ) ]]; then
            auth='仅密钥'
            color=${DM_C_GREEN:-}
        elif [[ $permit == yes ]]; then
            auth='允许密码'
            color=${DM_C_YELLOW:-}
        else
            auth=${permit:-策略未知}
        fi
    else
        auth='策略未知'
    fi
    printf '%s%s · %s%s' "$color" "${ports:-?}" "$auth" "${DM_C_RESET:-}"
}

dm_menu_f2b_summary() {
    local out= banned=
    if ! command -v fail2ban-client >/dev/null; then
        printf '%s未安装%s' "${DM_C_DIM:-}" "${DM_C_RESET:-}"
        return 0
    fi
    if ! dm_fail2ban_running; then
        printf '%s已停止%s' "${DM_C_YELLOW:-}" "${DM_C_RESET:-}"
        return 0
    fi
    if out=$(LC_ALL=C dm_exec_close_lock_fd timeout 2 fail2ban-client status sshd 2>/dev/null); then
        banned=$(dm_fail2ban_parse_count 'Currently banned' "$out")
        if [[ -n $banned ]]; then printf '%s运行 · 封禁 %s%s' "${DM_C_GREEN:-}" "$banned" "${DM_C_RESET:-}"
        else printf '%s运行 · sshd%s' "${DM_C_GREEN:-}" "${DM_C_RESET:-}"; fi
    else
        printf '%s运行 · 无 sshd%s' "${DM_C_YELLOW:-}" "${DM_C_RESET:-}"
    fi
}

dm_menu_status() {
    local a4 a6 cc tz swap_mb swap_disp ufw ufw_disp v4_disp v6_disp cc_disp dns_cur dns_disp ssh_disp f2b_disp id state name pending=0
    local sep="${DM_C_DIM:-}  |  ${DM_C_RESET:-}"
    local DM_DNS_MODE DM_DNS_FILE DM_DNS_REASON DM_DNS_FORCE_TCP
    a4=$(dm_default_ifaces 4 2>/dev/null) || a4=
    a6=$(dm_default_ifaces 6 2>/dev/null) || a6=
    if [[ ${DM_CACHE_PUB_LOADED:-no} != yes ]]; then
        dm_probe_public_ips "$a4" "$a6"
        DM_CACHE_PUB_V4=${DM_PUBLIC_IPV4:-}
        DM_CACHE_PUB_V6=${DM_PUBLIC_IPV6:-}
        if [[ -n ${DM_ROOT:-} || ( -z $a4 && -z $a6 ) ]] || command -v curl >/dev/null || command -v wget >/dev/null; then
            DM_CACHE_PUB_LOADED=yes
        fi
    fi
    if [[ -n ${DM_CACHE_PUB_V4:-} ]]; then
        v4_disp="${DM_C_GREEN:-}${DM_CACHE_PUB_V4}${DM_C_RESET:-}"
    elif [[ -n $a4 ]]; then
        if [[ -n ${DM_ROOT:-} ]]; then v4_disp="${DM_C_GREEN:-}正常 (${a4//$'\n'/, })${DM_C_RESET:-}"
        else v4_disp="${DM_C_YELLOW:-}公网不通${DM_C_RESET:-}"; fi
    else
        v4_disp="${DM_C_RED:-}无路由${DM_C_RESET:-}"
    fi
    if [[ -n ${DM_CACHE_PUB_V6:-} ]]; then
        v6_disp="${DM_C_GREEN:-}${DM_CACHE_PUB_V6}${DM_C_RESET:-}"
    elif [[ -n $a6 ]]; then
        if [[ -n ${DM_ROOT:-} ]]; then v6_disp="${DM_C_GREEN:-}开启 (${a6//$'\n'/, })${DM_C_RESET:-}"
        else v6_disp="${DM_C_YELLOW:-}公网不通${DM_C_RESET:-}"; fi
    else
        v6_disp="${DM_C_DIM:-}已关闭${DM_C_RESET:-}"
    fi
    dns_cur=$(dm_current_dns_summary)
    if [[ -n $dns_cur ]]; then dns_disp=$dns_cur
    else dns_disp="${DM_C_DIM:-}未配置${DM_C_RESET:-}"; fi
    dm_resolv_use_vc_inspect
    if [[ $DM_DNS_FORCE_TCP == on ]]; then dns_disp+="${sep}${DM_C_GREEN:-}强制 TCP${DM_C_RESET:-}"; fi
    cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null) || cc=未知
    if [[ $cc == bbr ]]; then cc_disp="${DM_C_GREEN:-}${cc}${DM_C_RESET:-}"
    else cc_disp="${DM_C_DIM:-}${cc}${DM_C_RESET:-}"; fi
    tz=$(timedatectl show -p Timezone --value 2>/dev/null) || tz=
    if [[ -z $tz && -r ${DM_ROOT:-}/etc/timezone ]]; then tz=$(<"${DM_ROOT:-}/etc/timezone"); fi
    tz=${tz:-未知}
    swap_mb=$(dm_swap_summary full)
    if [[ -n $swap_mb ]]; then swap_disp="${DM_C_GREEN:-}${swap_mb}${DM_C_RESET:-}"
    else swap_disp="${DM_C_DIM:-}未配置${DM_C_RESET:-}"; fi
    ssh_disp=$(dm_menu_ssh_summary)
    if ! command -v ufw >/dev/null; then
        ufw_disp="${DM_C_DIM:-}未安装${DM_C_RESET:-}"
    else
        ufw=$(dm_ufw_runtime 2>/dev/null) || ufw=unknown
        case $ufw in
            active) ufw_disp="${DM_C_GREEN:-}已启用${DM_C_RESET:-}" ;;
            inactive) ufw_disp="${DM_C_YELLOW:-}已关闭${DM_C_RESET:-}" ;;
            *) ufw_disp="${DM_C_DIM:-}未知${DM_C_RESET:-}" ;;
        esac
    fi
    f2b_disp=$(dm_menu_f2b_summary)
    while IFS=$'\t' read -r id state name; do
        case $state in pending|rollback-failed) pending=$((pending+1)) ;; esac
    done < <(dm_tx_list)
    printf '  %s系统%s  Debian %s (%s) · 内核 %s · BBR: %s\n' \
        "${DM_C_DIM:-}" "${DM_C_RESET:-}" "$DM_DEBIAN_VERSION" "$DM_DEBIAN_CODENAME" "$(uname -r)" "$cc_disp"
    printf '  %s环境%s  时区: %s%sSwap: %s\n' \
        "${DM_C_DIM:-}" "${DM_C_RESET:-}" "$tz" "$sep" "$swap_disp"
    printf '  %s网络%s  IPv4: %s%sIPv6: %s\n' \
        "${DM_C_DIM:-}" "${DM_C_RESET:-}" "$v4_disp" "$sep" "$v6_disp"
    printf '  %sDNS%s   %s\n' \
        "${DM_C_DIM:-}" "${DM_C_RESET:-}" "$dns_disp"
    printf '  %s安全%s  SSH: %s%sUFW: %s%sFail2Ban: %s\n' \
        "${DM_C_DIM:-}" "${DM_C_RESET:-}" "$ssh_disp" "$sep" "$ufw_disp" "$sep" "$f2b_disp"
    if (( pending > 0 )); then
        printf '  %s事务%s  %s存在 %s 个待确认或回滚失败事务（进入 [8] 查看）%s\n' \
            "${DM_C_YELLOW:-}" "${DM_C_RESET:-}" "${DM_C_YELLOW:-}" "$pending" "${DM_C_RESET:-}"
    fi
}

dm_main_menu() {
    local selection rc=0
    while :; do
        dm_ui_banner "Debian Manager  v${DM_VERSION}" 'Debian 11 / 12 / 13'
        dm_menu_status
        dm_ui_rule
        printf '\n'
        dm_ui_item 1 '系统状态与网络诊断' '查看总览与分层连通性诊断'
        dm_ui_item 2 '新机初始化向导' '勾选并按序执行常用配置'
        dm_ui_item 3 'IPv6 与网络管理' '总开关联动、DNS 与优先级'
        dm_ui_item 4 'APT 源与基础工具' '换源、工具包、Python 与清理'
        dm_ui_item 5 'SSH 登录与安全加固' '换钥、密码策略与端口'
        dm_ui_item 6 '防火墙与 Fail2Ban' 'UFW 规则与 SSH 防爆破'
        dm_ui_item 7 '系统维护' '主机名、时区、Swap 与 BBR'
        dm_ui_item 8 '事务回滚与安全重启' '查看历史、一键回滚与重启'
        dm_ui_exit_item '退出'
        rc=0
        dm_ui_select selection '0-8' || { rc=$?; if (( rc == 130 )); then return 130; fi; return 0; }
        rc=0
        case $selection in
            0) return 0 ;;
            1) dm_status_menu || rc=$?; DM_CACHE_PUB_LOADED=no ;;
            2) dm_init_wizard || rc=$?; DM_CACHE_PUB_LOADED=no ;;
            3) dm_ipv6_menu || rc=$?; DM_CACHE_PUB_LOADED=no ;;
            4) dm_apt_menu || rc=$? ;;
            5) dm_ssh_menu || rc=$? ;;
            6) dm_security_menu || rc=$? ;;
            7) dm_system_menu || rc=$? ;;
            8) dm_tx_menu || rc=$?; DM_CACHE_PUB_LOADED=no ;;
        esac
        if (( rc == 130 )); then return 130; fi
    done
}

dm_invalid_usage() { dm_err '命令或参数无效。'; dm_usage >&2; return 1; }

dm_main() {
    dm_init || return 1
    case ${1:-} in
        --help|-h) [[ $# == 1 ]] && dm_usage || dm_invalid_usage; return ;;
        --version|-V) [[ $# == 1 ]] && printf '%s\n' "$DM_VERSION" || dm_invalid_usage; return ;;
        '')
            if [[ $# == 0 ]] && dm_is_interactive; then
                dm_require_supported_debian && dm_require_menu_root && dm_main_menu
            else dm_invalid_usage; fi
            return ;;
    esac
    dm_require_supported_debian || return 1
    case "$1/${2:-}" in
        status/) [[ $# == 1 ]] && dm_show_status_overview || { if [[ $# != 1 ]]; then dm_invalid_usage; else return 1; fi; } ;;
        diagnose/) [[ $# == 1 ]] && dm_diagnose_network || { if [[ $# != 1 ]]; then dm_invalid_usage; else return 1; fi; } ;;
        ipv6/status) [[ $# == 2 ]] || { dm_invalid_usage; return 1; }; dm_detect_ipv6_state ;;
        ipv6/on|ipv6/off) shift; dm_ipv6_toggle "$@" ;;
        ipv6/confirm) [[ $# == 3 ]] || { dm_invalid_usage; return 1; }; dm_ipv6_confirm "$3" ;;
        dns/status) [[ $# == 2 ]] || { dm_invalid_usage; return 1; }; dm_dns_status_show ;;
        dns/force-tcp)
            [[ $# == 3 && ( $3 == on || $3 == off ) ]] || { dm_invalid_usage; return 1; }
            dm_dns_set_force_tcp "$3" ;;
        apt/mirror) [[ $# == 3 || $# == 4 ]] && [[ -n $3 ]] || { dm_invalid_usage; return 1; }; dm_apt_apply_mirror "$3" "${4:-off}" ;;
        apt/force-ipv4) [[ $# == 3 ]] || { dm_invalid_usage; return 1; }; dm_apt_set_force_ipv4 "$3" ;;
        bbr/status) [[ $# == 2 ]] || { dm_invalid_usage; return 1; }; dm_bbr_status ;;
        bbr/enable) [[ $# == 2 ]] || { dm_invalid_usage; return 1; }; dm_bbr_enable ;;
        ssh/status) [[ $# == 2 ]] || { dm_invalid_usage; return 1; }; dm_ssh_show_policy ;;
        rollback/list) [[ $# == 2 ]] || { dm_invalid_usage; return 1; }; dm_tx_list ;;
        rollback/*)
            [[ $# == 2 ]] && dm_tx_dir "$2" >/dev/null || { dm_invalid_usage; return 1; }
            dm_require_root && dm_tx_rollback "$2" ;;
        *) dm_invalid_usage ;;
    esac
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    dm_main "$@"
fi
