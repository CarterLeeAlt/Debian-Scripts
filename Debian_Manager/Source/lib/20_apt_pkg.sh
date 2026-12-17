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
