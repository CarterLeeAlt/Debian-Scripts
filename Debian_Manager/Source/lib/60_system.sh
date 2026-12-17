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
