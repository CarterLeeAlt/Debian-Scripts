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
