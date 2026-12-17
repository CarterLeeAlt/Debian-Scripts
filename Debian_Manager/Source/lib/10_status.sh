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
