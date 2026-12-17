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
