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
