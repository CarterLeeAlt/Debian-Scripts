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
