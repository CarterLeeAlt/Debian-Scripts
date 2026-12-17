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
