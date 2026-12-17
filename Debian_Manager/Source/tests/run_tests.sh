#!/usr/bin/env bash
# Git Bash / Linux 离线回归。所有改动和替身命令限定在本次创建的测试目录。
set -Eeuo pipefail
if [[ $OSTYPE == msys* || $OSTYPE == cygwin* ]]; then export MSYS=winsymlinks:sys; fi

test_dir=$(cd -- "${BASH_SOURCE[0]%/*}" && pwd -P)
project_dir=${test_dir%/*}
bundle="${project_dir%/*}/Debian_Manager.sh"
test_script="$test_dir/run_tests.sh"
if [[ ${1:-} != --case ]]; then DM_TEST_REAL_FLOCK=$(type -P flock) || DM_TEST_REAL_FLOCK=; fi

write_mock_commands() {
    local bin=$1 command_name
    cat > "$bin/.mock-command" <<'DM_MOCK'
#!/usr/bin/env bash
set -euo pipefail
name=${0##*/}
[[ -n ${DM_ROOT:-} && -f $DM_ROOT/.dm-test-root ]] || exit 90
printf '%s %s\n' "$name" "$*" >> "$DM_ROOT/mock.log"

write_sysctl() {
    local assignment=$1 key=${1%%=*} path value
    value=${assignment#*=}
    key=${key//[[:blank:]]/}; value=${value//[[:blank:]]/}
    key=${key//./:}; key=${key//\//.}; key=${key//:/\/}
    path="$DM_ROOT/proc/sys/$key"
    mkdir -p -- "${path%/*}"
    printf '%s\n' "$value" > "$path"
}

ssh_bindings() {
    awk -v override="${1:-}" '
        BEGIN {split("",ports); split("",addresses)}
        tolower($1)=="port" {ports[$2]=1}
        tolower($1)=="listenaddress" {addresses[$2]=1}
        END {
            if (override!="") {delete ports; ports[override]=1}
            if (!length(ports)) ports[2222]=1
            if (!length(addresses)) addresses["0.0.0.0"]=1
            for (address in addresses) {
                if (address ~ /:[0-9]+$/) print address
                else for (port in ports) print address ":" port
            }
        }
    ' "$DM_ROOT/etc/ssh/sshd_config"
}

ssh_socket_bindings() {
    local dropin="$DM_ROOT/etc/systemd/system/ssh.socket.d/99-debian-mgr-port.conf"
    if [[ -f $dropin ]]; then awk -F= '$1=="ListenStream" && $2!="" {print $2}' "$dropin"
    else printf '[::]:2222\n'; fi
}

case $name in
    flock)
        if [[ -n ${DM_TEST_REAL_FLOCK:-} ]]; then exec "$DM_TEST_REAL_FLOCK" "$@"; fi ;;
    modprobe|mkswap|hostnamectl|journalctl|nft|iptables|sync) ;;
    mkdir)
        if [[ ${1:-} == -m ]]; then shift 2; fi
        /usr/bin/mkdir "$@" ;;
    chown|chmod) ;;
    lsattr)
        [[ -f $DM_ROOT/mock-immutable && $(<"$DM_ROOT/mock-immutable") == "${!#}" ]] || exit 1
        printf '%s %s\n' '----i--------' "${!#}" ;;
    chattr)
        if [[ -f $DM_ROOT/mock-chattr-fail-once && $(<"$DM_ROOT/mock-chattr-fail-once") == "$1" ]]; then
            rm -f -- "$DM_ROOT/mock-chattr-fail-once"; exit 1
        fi
        case $1 in
            -i) rm -f -- "$DM_ROOT/mock-immutable" ;;
            +i) printf '%s\n' "${!#}" > "$DM_ROOT/mock-immutable" ;;
        esac ;;
    mv)
        if [[ -f $DM_ROOT/mock-mv-failure && $(<"$DM_ROOT/mock-mv-failure") == "${!#}" ]]; then exit 1; fi
        if [[ -f $DM_ROOT/mock-fstab-fail-once && ${!#} == "$DM_ROOT/etc/fstab" ]]; then
            rm -f -- "$DM_ROOT/mock-fstab-fail-once"; exit 1
        fi
        /usr/bin/mv "$@" ;;
    tty)
        if [[ -f $DM_ROOT/mock-tty ]]; then cat -- "$DM_ROOT/mock-tty"; else exit 1; fi ;;
    apt-get)
        if [[ $* == *'update'* && -e $DM_ROOT/mock-apt-failure ]]; then printf '模拟 APT 刷新失败\n' >&2; exit 100; fi ;;
    apt-config)
        if [[ -f $DM_ROOT/etc/apt/apt.conf.d/99-debian-mgr-ipv4.conf || -f $DM_ROOT/mock-force-ipv4 ]]; then printf "force='1'\n"; fi ;;
    dpkg-query) printf 'install ok installed' ;;
    systemd-run)
        "$BASH" -n "${!#}"
        printf '%s\n' "${!#}" > "$DM_ROOT/mock-rollback-runner" ;;
    systemctl)
        case $1 in
            is-active)
                case ${!#} in
                    ssh.service) [[ ! -f $DM_ROOT/mock-ssh-socket || -f $DM_ROOT/mock-ssh-service-active ]] ;;
                    ssh.socket) [[ -f $DM_ROOT/mock-ssh-socket && ! -f $DM_ROOT/mock-ssh-socket-stopped ]] ;;
                    fail2ban.service) [[ -f $DM_ROOT/mock-f2b-active ]] ;;
                    systemd-journald.service|dm-rollback-*.timer) ;;
                    systemd-timesyncd.service) [[ -f $DM_ROOT/mock-ntp-active ]] ;;
                    systemd-resolved.service) [[ -f $DM_ROOT/mock-resolved ]] ;;
                    *) exit 3 ;;
                esac ;;
            is-enabled) [[ -f $DM_ROOT/mock-f2b-active ]] ;;
            show)
                if [[ $* == *LoadState* ]]; then
                    if [[ ${!#} == systemd-timesyncd.service ]]; then printf 'loaded\n'; else printf 'not-found\n'; fi
                else ssh_socket_bindings | awk '{printf "%s (Stream) ", $0} END {print ""}'; fi ;;
            enable|start)
                case ${!#} in
                    fail2ban.service) : > "$DM_ROOT/mock-f2b-active" ;;
                    systemd-timesyncd.service) : > "$DM_ROOT/mock-ntp-active" ;;
                    ssh.socket)
                        [[ ! -f $DM_ROOT/mock-ssh-service-active ]] || exit 1
                        rm -f -- "$DM_ROOT/mock-ssh-socket-stopped"
                        ssh_socket_bindings > "$DM_ROOT/mock-ssh-socket-listeners" ;;
                esac ;;
            stop|disable)
                for unit in "${@:2}"; do
                    case $unit in
                        fail2ban.service) rm -f -- "$DM_ROOT/mock-f2b-active" ;;
                        ssh.service) rm -f -- "$DM_ROOT/mock-ssh-service-active" ;;
                        ssh.socket) : > "$DM_ROOT/mock-ssh-socket-stopped" ;;
                    esac
                done ;;
            restart)
                if [[ $2 == ssh.socket ]]; then
                    if [[ -f $DM_ROOT/mock-ssh-service-active ]]; then printf 'Device or resource busy\n' >&2; exit 1; fi
                    ssh_socket_bindings > "$DM_ROOT/mock-ssh-socket-listeners"
                fi ;;
            daemon-reload|reload|reboot) ;;
            *) exit 91 ;;
        esac ;;
    sshd)
        if [[ $1 == -t ]]; then [[ ! -f $DM_ROOT/mock-ssh-invalid ]]; exit; fi
        user=root; if [[ $* == *'user=nobody,'* ]]; then user=nobody; fi
        files=("$DM_ROOT/etc/ssh/sshd_config")
        if [[ $user == root ]] && grep -Fq 'Include sshd_config.d/debian-manager/00-debian-mgr-auth.conf' "${files[0]}"; then
            files=("$DM_ROOT/etc/ssh/sshd_config.d/debian-manager/00-debian-mgr-auth.conf" "${files[@]}")
        fi
        awk '
            BEGIN { split("port:2222 pubkeyauthentication:yes passwordauthentication:yes kbdinteractiveauthentication:yes permitrootlogin:prohibit-password authorizedkeysfile:.ssh/authorized_keys authenticationmethods:any", options)
                for (i in options) {split(options[i], pair, ":"); fallback[pair[1]]=pair[2]} }
            $1 ~ /^[[:alpha:]]/ && tolower($1)!="include" && tolower($1)!="match" && tolower($1)!="listenaddress" {
                key=tolower($1); if (seen[key]++) next
                $1=""; sub(/^[[:blank:]]+/, ""); print key " " $0
            }
            END { for (key in fallback) if (!seen[key]) print key " " fallback[key] }' "${files[@]}"
        override=
        while (( $# )); do
            if [[ $1 == -p ]]; then override=$2; break; fi
            shift
        done
        ssh_bindings "$override" | awk '{print "listenaddress " $0}' ;;
    ssh-keygen)
        if [[ $1 == -q ]]; then
            type=ssh-ed25519; if [[ $* == *'-t rsa'* ]]; then type=ssh-rsa; fi
            key_path=${!#}
            printf 'mock private key\n' > "$key_path"
            payload=$(printf '%s' "$key_path" | sha256sum); payload=${payload%% *}
            printf '%s %s %s\n' "$type" "$payload" "${key_path##*/}" > "$key_path.pub"
        else
            awk '$1 ~ /^(ssh-ed25519|ssh-rsa|ecdsa-sha2-)/ && $2 ~ /^[[:alnum:]+\/=]+$/ && $2!="invalid" {
                printf "256 SHA256:%s mock (ED25519)\n", $2; found=1
            } END {exit !found}' "${!#}"
        fi ;;
    passwd) [[ $* == '-S root' ]] && printf 'root P 2026-12-07 0 99999 7 -1\n' ;;
    ss)
        case $* in
            *':53'*) ;;
            *'sport = :'*) ;;
            *)
                if [[ -f $DM_ROOT/mock-ssh-socket ]]; then
                    if [[ -f $DM_ROOT/mock-ssh-socket-stopped ]]; then exit 0; fi
                    if [[ -f $DM_ROOT/mock-ssh-socket-listeners ]]; then cat "$DM_ROOT/mock-ssh-socket-listeners"
                    else printf '[::]:2222\n'; fi | awk '{printf "LISTEN 0 10 %s *:* users:((\"systemd\",pid=1,fd=4))\n", $0}'
                else
                    ssh_bindings | awk '{printf "LISTEN 0 10 %s *:* users:((\"sshd\",pid=10,fd=4))\n", $0}'
                fi ;;
        esac ;;
    ip)
        case $* in
            '-o -4 route show default') if [[ ! -f $DM_ROOT/mock-ipv6-only ]]; then printf 'default via 192.0.2.1 dev eth0.100\n'; fi ;;
            '-o -6 route show default') if [[ $(<"$DM_ROOT/proc/sys/net/ipv6/conf/eth0.100/disable_ipv6") == 0 ]]; then printf 'default via fe80::1 dev eth0.100\n'; fi ;;
            '-o -4 addr show scope global') if [[ ! -f $DM_ROOT/mock-ipv6-only ]]; then printf '2: eth0.100 inet 192.0.2.20/24 scope global eth0.100\n'; fi ;;
            '-o -6 addr show scope global') if [[ $(<"$DM_ROOT/proc/sys/net/ipv6/conf/eth0.100/disable_ipv6") == 0 ]]; then printf '2: eth0.100 inet6 2001:db8::20/64 scope global\n'; fi ;;
            '-o -6 addr show dev lo') printf '1: lo inet6 ::1/128 scope host\n' ;;
            '-o link show'|'-o link show up') printf '1: lo: <UP>\n2: eth0.100: <UP>\n' ;;
            '-6 address save'|'-6 route save table all') printf '模拟 IPv6 运行态快照\n' ;;
            '-6 address restore'|'-6 route restore') cat >/dev/null ;;
            *) exit 92 ;;
        esac ;;
    sysctl)
        case $1 in
            -n) key=${2//./\/}; cat -- "$DM_ROOT/proc/sys/$key" ;;
            -w|-q)
                if [[ $* == '-w net.core.default_qdisc=fq net.ipv4.tcp_congestion_control=bbr' && -f $DM_ROOT/mock-bbr-load-failure ]]; then
                    printf '模拟 sysctl 应用失败\n' >&2; exit 1
                fi
                shift; if [[ ${1:-} == -w ]]; then shift; fi
                if [[ ${1:-} == --load=* ]]; then set -- "${1#--load=}"; file=$1
                else for assignment in "$@"; do write_sysctl "$assignment"; done; exit 0; fi
                while IFS= read -r assignment; do
                    if [[ $assignment == \#* || $assignment != *=* ]]; then continue; fi
                    write_sysctl "$assignment"
                done < "$file" ;;
            --load=*)
                if [[ -f $DM_ROOT/mock-bbr-load-failure ]]; then printf '模拟 sysctl 应用失败\n' >&2; exit 1; fi
                while IFS= read -r assignment; do
                    if [[ $assignment == \#* || $assignment != *=* ]]; then continue; fi
                    write_sysctl "$assignment"
                done < "${1#--load=}" ;;
            *) exit 93 ;;
        esac ;;
    dig)
        if [[ -f $DM_ROOT/mock-dns-failure ]]; then exit 1; fi
        if [[ " $* " == *' +tcp '* ]]; then
            [[ ! -f $DM_ROOT/mock-dns-tcp-failure ]] || exit 1
        else
            [[ ! -f $DM_ROOT/mock-dns-udp-failure ]] || exit 1
        fi
        if [[ -f $DM_ROOT/mock-dns-cname-only ]]; then printf 'deb.debian.org. 300 IN CNAME example.org.\n'; exit 0; fi
        if [[ ${!#} == AAAA ]]; then printf 'deb.debian.org. 300 IN AAAA 2001:db8::10\n'; else printf 'deb.debian.org. 300 IN A 192.0.2.10\n'; fi ;;
    getent)
        [[ $# == 4 && $1 == -s && $2 == hosts:dns && ! -v RES_OPTIONS && ! -f $DM_ROOT/mock-dns-failure ]] || exit 1
        case $3 in
            ahostsv4) printf '192.0.2.10 STREAM %s\n' "$4" ;;
            ahostsv6)
                case $(cat "$DM_ROOT/mock-getent-ipv6" 2>/dev/null || :) in
                    fail) exit 2 ;;
                    mapped) printf '::ffff:192.0.2.10 STREAM %s\n' "$4" ;;
                    *) printf '2001:db8::10 STREAM %s\n' "$4" ;;
                esac ;;
            hosts)
                printf '192.0.2.10 %s\n' "$4"
                if [[ ! -f $DM_ROOT/mock-getent-hosts-v4-only ]]; then printf '2001:db8::10 %s\n' "$4"; fi ;;
            *) exit 2 ;;
        esac ;;
    curl)
        [[ ${!#} == https://deb.debian.org && ! -f $DM_ROOT/mock-curl-failure ]] ;;
    ufw)
        file="$DM_ROOT/etc/ufw/user.rules"
        file6="$DM_ROOT/etc/ufw/user6.rules"
        case $* in
            status*)
                if [[ -f $DM_ROOT/mock-ufw-inactive ]]; then printf 'Status: inactive\n'; exit 0; fi
                printf 'Status: active\n'
                if [[ $* == 'status numbered' && -r $DM_ROOT/mock-ufw-numbered ]]; then
                    cat -- "$DM_ROOT/mock-ufw-numbered"; exit 0
                fi
                if [[ -r $file && -r $file6 ]]; then
                    awk -v numbered="$([[ $* == 'status numbered' ]] && printf yes || printf no)" '
                        /^### tuple ### / {
                            dest=($7=="0.0.0.0/0" || $7=="::/0" ? "" : $7 " ")
                            dest=dest ($6=="any" ? (dest=="" ? "Anywhere" : "") : $6 ($5=="any" ? "" : "/" $5))
                            src=($9=="0.0.0.0/0" || $9=="::/0" ? "Anywhere" : $9)
                            if (FILENAME==ARGV[2]) {
                                if ($7=="::/0" && $9=="::/0") dest=dest " (v6)"
                                if ($9=="::/0") src=src " (v6)"
                            }
                            action=toupper($4); direction=toupper($10)
                            if (numbered=="yes") printf "[%2d] ", ++number
                            printf "%-26s %-12s%s\n", dest, action " " direction, src
                        }' "$file" "$file6"
                fi ;;
            'insert 1 '*)
                if [[ ! -s $file ]]; then printf "Invalid position '1'\n" >&2; exit 1; fi
                exit 94 ;;
            prepend*)
                for rule_file in "$file" "$file6"; do
                    suffix= address=0.0.0.0/0
                    if [[ $rule_file == "$file6" ]]; then
                        grep -q '^IPV6=yes' "$DM_ROOT/etc/default/ufw" || continue
                        suffix=' (v6)' address=::/0
                    fi
                    rule="### tuple ### $2 ${4#*/} ${4%/*} $address any $address $3"
                    if grep -Fxq -- "$rule" "$rule_file"; then
                        printf 'Skipping inserting existing rule%s\n' "$suffix"
                    else
                        { printf '%s\n' "$rule"; cat -- "$rule_file"; } > "$rule_file.new"
                        mv -- "$rule_file.new" "$rule_file"
                        printf 'Rule added%s\n' "$suffix"
                    fi
                done ;;
            '--force enable') rm -f -- "$DM_ROOT/mock-ufw-inactive" ;;
            '--force disable') : > "$DM_ROOT/mock-ufw-inactive" ;;
            *'allow in '*|reload) ;;
            *) exit 94 ;;
        esac ;;
    fail2ban-client)
        case $* in
            ping) [[ -f $DM_ROOT/mock-f2b-active ]] ;;
            *' -t') [[ ! -f $DM_ROOT/mock-f2b-invalid ]] ;;
            reload)
                if [[ -f $DM_ROOT/mock-f2b-reload-fail-once ]]; then rm -f -- "$DM_ROOT/mock-f2b-reload-fail-once"; exit 1; fi ;;
            'status sshd')
                [[ -f $DM_ROOT/mock-f2b-active && ( -f $DM_ROOT/etc/fail2ban/jail.d/99-debian-mgr-sshd.local ||
                    -f $DM_ROOT/etc/fail2ban/jail.d/defaults-debian.conf ) ]] ;;
            'get sshd actions') printf 'The jail sshd has the following actions:\n%s\n' "$(<"$DM_ROOT/mock-f2b-action")" ;;
            'get sshd action '*\ type) cat -- "$DM_ROOT/mock-f2b-type" ;;
            'get sshd action '*\ port) cat -- "$DM_ROOT/mock-f2b-port" ;;
            status) ;;
            *) exit 95 ;;
        esac ;;
    ifquery) [[ $* == --list ]] && printf 'eth0.100\n' ;;
    ifup)
        if [[ -n ${DM_TEST_LOCK_FD:-} ]]; then
            "$BASH" --noprofile --norc -c '
                if ( : >&"$DM_TEST_LOCK_FD" ) 2>/dev/null; then state=open; else state=closed; fi
                printf "%s\n" "$state" > "$DM_ROOT/mock-ifup-daemon-fd"
                exec sleep 45
            ' </dev/null >/dev/null 2>&1 &
            printf '%s\n' "$!" > "$DM_ROOT/mock-ifup-daemon-pid"
        fi
        iface=${!#}; iface=${iface%=*}
        /usr/bin/mkdir -p -- "$DM_ROOT/proc/601"
        printf '%s\0' /sbin/dhclient -6 -pf "/run/dhclient6.$iface.pid" "$iface" > "$DM_ROOT/proc/601/cmdline"
        awk 'BEGIN {printf "601 (dhclient) S"; for(i=0;i<18;i++) printf " 0"; print " 321"}' > "$DM_ROOT/proc/601/stat"
        printf '601\n' > "$DM_ROOT/run/dhclient6.$iface.pid" ;;
    dhclient)
        [[ $1 == -6 && $2 == -x && $3 == -pf && $4 == "$DM_ROOT/run/dhclient6.$5.pid" ]] || exit 97
        rm -f -- "$4" ;;
    resolvectl)
        case $* in
            dns) printf '%s\n' 'Global: 192.0.2.53 2001:db8::53' 'Link 2 (eth0): 192.0.2.54' 'Link 9 (wg0): fe80::53%wg0 [2001:db8::53]:853#resolver' ;;
            'query --type=A '*) [[ ! -f $DM_ROOT/mock-dns-failure ]] && printf '%s IN A 192.0.2.10\n' "$3" ;;
            'query --type=AAAA '*) [[ ! -f $DM_ROOT/mock-dns-failure ]] && printf '%s IN AAAA 2001:db8::10\n' "$3" ;;
            *) exit 98 ;;
        esac ;;
    nmcli)
        case $* in
            '-t -e no -f UUID,DEVICE connection show --active') printf '11111111-1111-1111-1111-111111111111:eth0.100\n' ;;
            '-t -e no -f UUID,FILENAME connection show')
                printf '%s\n' '11111111-1111-1111-1111-111111111111:/etc/NetworkManager/system-connections/main.nmconnection' \
                    '22222222-2222-2222-2222-222222222222:/etc/NetworkManager/system-connections/vpn.nmconnection' \
                    '33333333-3333-3333-3333-333333333333:/etc/NetworkManager/system-connections/off.nmconnection' ;;
            *' -g ipv6.method '*33333333-3333-3333-3333-333333333333) printf 'disabled\n' ;;
            *' -g ipv6.method '*) printf 'auto\n' ;;
            *' -g connection.id '*) printf '备用 VPN\n' ;;
            *' -g ipv6.'*) ;;
            *) exit 98 ;;
        esac ;;
    df)
        free=8192; if [[ -f $DM_ROOT/mock-low-space ]]; then free=520; fi
        printf 'Filesystem 1048576-blocks Used Available Capacity Mounted on\nmock 10000 100 %s 1%% /\n' "$free" ;;
    findmnt) printf 'ext4\n' ;;
    blkid) printf '%s\n' swap ;;
    fallocate) truncate -s "$2" -- "${!#}" ;;
    dd)
        for arg; do case $arg in of=*) output=${arg#of=} ;; count=*) count=${arg#count=} ;; esac; done
        truncate -s "${count}M" -- "$output" ;;
    swapon)
        if [[ ${1:-} == --show=NAME || ${1:-} == --show ]]; then
            if [[ -f $DM_ROOT/mock-swap-active ]]; then printf '%s/swapfile\n' "$DM_ROOT"; fi
        elif [[ -f $DM_ROOT/mock-swapon-once ]]; then
            rm -f -- "$DM_ROOT/mock-swapon-once"; printf '模拟 fallocate Swap 无法启用\n' >&2; exit 1
        else : > "$DM_ROOT/mock-swap-active"; fi ;;
    swapoff) rm -f -- "$DM_ROOT/mock-swap-active" ;;
    hostname)
        if [[ $# == 0 ]]; then cat -- "$DM_ROOT/mock-hostname"; else printf '%s\n' "$1" > "$DM_ROOT/mock-hostname"; fi ;;
    timedatectl)
        case $1 in
            set-timezone) printf '%s\n' "$2" > "$DM_ROOT/mock-timezone" ;;
            show) cat -- "$DM_ROOT/mock-timezone" ;;
            status|set-ntp) ;;
            *) exit 96 ;;
        esac ;;
    *) exit 99 ;;
esac
DM_MOCK
    local -a commands=(flock modprobe chattr lsattr mv sync tty apt-get apt-config dpkg-query systemd-run systemctl sshd ssh-keygen passwd ss ip sysctl
        dig getent curl ufw fail2ban-client ifquery ifup dhclient resolvectl nmcli df findmnt blkid fallocate dd swapon swapoff mkswap hostname hostnamectl timedatectl journalctl nft iptables)
    # Git Bash 在 Windows 卷上不能可靠模拟 POSIX 模式位和属主写入。
    if [[ $OSTYPE == msys* || $OSTYPE == cygwin* ]]; then commands+=(mkdir chmod chown); fi
    for command_name in "${commands[@]}"; do
        cp -- "$bin/.mock-command" "$bin/$command_name"
        chmod +x -- "$bin/$command_name"
    done
}

os_fixture() { printf 'ID=%s\nVERSION_ID="%s"\nVERSION_CODENAME=%s\n' "${3:-debian}" "$1" "$2" > "$DM_ROOT/etc/os-release"; }

setup_case() {
    local work=$1 name=$2 location forwarding
    [[ -f $work/.dm-test-run ]] || return 1
    export DM_ROOT="$work/$name/root"
    (umask 077; mkdir -p -- "$DM_ROOT"/{etc/apt/apt.conf.d,etc/apt/sources.list.d,etc/sysctl.d,etc/ssh/sshd_config.d,etc/ssl/certs,root/.ssh,run/systemd/system,usr/share/keyrings,sys/class/net/eth0.100/device})
    : > "$DM_ROOT/.dm-test-root"
    export PATH="$work/bin:$PATH"
    unset SSH_CONNECTION SSH_CLIENT SSH_TTY SUDO_USER DM_LOCK_FD DM_APT_UPDATED
    os_fixture 13 trixie
    printf '# mock sshd\n' > "$DM_ROOT/etc/ssh/sshd_config"
    printf 'nameserver 192.0.2.53\nnameserver 2001:db8::53\n' > "$DM_ROOT/etc/resolv.conf"
    printf '::1 localhost\n' > "$DM_ROOT/etc/hosts"
    printf '100.0 0.0\n' > "$DM_ROOT/proc-uptime"
    : > "$DM_ROOT/usr/share/keyrings/debian-archive-keyring.gpg"
    printf 'mock CA bundle\n' > "$DM_ROOT/etc/ssl/certs/ca-certificates.crt"
    for location in all default lo eth0.100; do
        forwarding="$DM_ROOT/proc/sys/net/ipv6/conf/$location"
        mkdir -p -- "$forwarding"
        printf '0\n' > "$forwarding/disable_ipv6"
        printf '0\n' > "$forwarding/forwarding"
        printf '1\n' > "$forwarding/autoconf"
        printf '1\n' > "$forwarding/accept_ra"
    done
    mv -- "$DM_ROOT/proc-uptime" "$DM_ROOT/proc/uptime"
    sysctl -w net.core.default_qdisc=fq_codel net.ipv4.tcp_congestion_control=cubic 'net.ipv4.tcp_available_congestion_control=cubic' >/dev/null
    printf 'cubic reno bbr\n' > "$DM_ROOT/proc/sys/net/ipv4/tcp_available_congestion_control"
    printf 'old-host\n' > "$DM_ROOT/mock-hostname"
    : > "$DM_ROOT/mock.log"
    source "$bundle"
    dm_init
    # Git Bash 的测试用户不要求 Windows 管理权限。根目录路径及工具均在本用例中隔离。
    dm_require_root() { [[ -f $DM_ROOT/.dm-test-root ]]; }
    if [[ $OSTYPE == msys* || $OSTYPE == cygwin* ]]; then
        dm_private_dir() { [[ ! -L $1 ]] && (umask 077; mkdir -p -- "$1") && [[ -O $1 ]]; }
    fi
    dm_tcp_probe_address() {
        printf 'TCP/443 %s\n' "$1" >> "$DM_ROOT/mock.log"
        [[ -r $DM_ROOT/mock-tcp-address && $(<"$DM_ROOT/mock-tcp-address") == "$1" ]]
    }
    if [[ $name != case_cli_routes ]]; then dm_confirm() { return 0; }; fi
    unavailable_commands=()
}

command() {
    local unavailable
    if [[ ${1:-} == -v ]]; then
        for unavailable in "${unavailable_commands[@]:+${unavailable_commands[@]}}"; do
            if [[ $2 == "$unavailable" ]]; then return 1; fi
        done
    fi
    builtin command "$@"
}

expect_failure() {
    if "$@"; then printf '预期失败，实际成功：%s\n' "$*" >&2; return 1; fi
}

case_os_supported() {
    local pair
    for pair in 11/bullseye 12/bookworm 13/trixie; do
        os_fixture "${pair%/*}" "${pair#*/}"
        dm_detect_os
        [[ "$DM_DEBIAN_VERSION/$DM_DEBIAN_CODENAME" == "$pair" ]]
    done
}

case_os_rejected() {
    os_fixture 12 bookworm ubuntu; expect_failure dm_detect_os
    os_fixture 10 buster; expect_failure dm_detect_os
    os_fixture 13 bookworm; expect_failure dm_detect_os
}

case_apt_bullseye() {
    os_fixture 11 bullseye
    dm_apt_apply_mirror deb.debian.org on
    grep -q bullseye-security "$DM_ROOT/etc/apt/sources.list"
    if grep -Eq 'bullseye-backports|non-free-firmware' "$DM_ROOT/etc/apt/sources.list"; then return 1; fi
}

case_apt_deb822() {
    local pair file="$DM_ROOT/etc/apt/sources.list.d/debian.sources"
    for pair in 12/bookworm 13/trixie; do
        os_fixture "${pair%/*}" "${pair#*/}"
        dm_apt_apply_mirror deb.debian.org on || return 1
        grep -q '^Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg$' "$file" || return 1
        grep -q '^Components: main contrib non-free non-free-firmware$' "$file" || return 1
        grep -q "^Suites: ${pair#*/}-security$" "$file" || return 1
        grep -q "^Suites: ${pair#*/} ${pair#*/}-updates ${pair#*/}-backports$" "$file" || return 1
    done
}

case_apt_rollback() {
    printf 'previous.list\n' > "$DM_ROOT/etc/apt/sources.list"
    printf 'previous.sources\n' > "$DM_ROOT/etc/apt/sources.list.d/debian.sources"
    : > "$DM_ROOT/mock-apt-failure"
    expect_failure dm_apt_apply_mirror deb.debian.org
    [[ $(<"$DM_ROOT/etc/apt/sources.list") == previous.list && $(<"$DM_ROOT/etc/apt/sources.list.d/debian.sources") == previous.sources ]]
    [[ $(dm_tx_list) == *$'\trolled-back\t'* ]]
}

case_apt_https_without_ca() {
    printf 'original\n' > "$DM_ROOT/etc/apt/sources.list"
    : > "$DM_ROOT/etc/ssl/certs/ca-certificates.crt"
    expect_failure dm_apt_apply_mirror deb.debian.org 2> "$DM_ROOT/operation.log"
    grep -Fq 'ca-certificates' "$DM_ROOT/operation.log"
    [[ $(<"$DM_ROOT/etc/apt/sources.list") == original && ! -d $DM_BACKUP_DIR ]]
    if grep -q '^apt-get ' "$DM_ROOT/mock.log"; then return 1; fi
}

install_firewall_fixture() {
    mkdir -p -- "$DM_ROOT/etc/"{default,ufw,fail2ban/fail2ban.d,fail2ban/action.d}
    printf 'IPV6=yes\nDEFAULT_INPUT_POLICY="DROP"\n' > "$DM_ROOT/etc/default/ufw"
    : > "$DM_ROOT/etc/ufw/user.rules"
    : > "$DM_ROOT/etc/ufw/user6.rules"
    printf '# original fail2ban.conf\n' > "$DM_ROOT/etc/fail2ban/fail2ban.conf"
    : > "$DM_ROOT/etc/fail2ban/action.d/nftables-multiport.conf"
    : > "$DM_ROOT/mock-f2b-active"
}

case_ipv6_full_toggle() {
    local f2b="$DM_ROOT/etc/fail2ban/fail2ban.d/99-debian-mgr-ipv6.local"
    install_firewall_fixture
    dm_gai_set_prefer_ipv4 on
    dm_ipv6_toggle off --yes --timeout 090
    [[ $(<"$DM_ROOT/proc/sys/net/ipv6/conf/lo/disable_ipv6") == 0 && $(<"$DM_ROOT/proc/sys/net/ipv6/conf/eth0.100/disable_ipv6") == 1 ]]
    grep -Fq 'net.ipv6.conf.eth0/100.disable_ipv6 = 1' "$(dm_ipv6_sysctl_file)"
    if grep -Eq 'all\.disable_ipv6|^nameserver .*:' <(cat "$(dm_ipv6_sysctl_file)" "$DM_ROOT/etc/resolv.conf"); then return 1; fi
    [[ -f $(dm_apt_force_file) ]]
    if grep -q '^precedence' "$DM_ROOT/etc/gai.conf"; then return 1; fi
    grep -qx IPV6=no "$DM_ROOT/etc/default/ufw"
    grep -qx 'allowipv6 = no' "$f2b"
    grep -q -- '--on-active=90s' "$DM_ROOT/mock.log"
    dm_ipv6_confirm "$DM_IPV6_PENDING_ID"
    dm_ipv6_toggle on --yes
    [[ $(<"$DM_ROOT/proc/sys/net/ipv6/conf/eth0.100/disable_ipv6") == 0 && ! -e $(dm_apt_force_file) ]]
    grep -qx 'nameserver 2001:db8::53' "$DM_ROOT/etc/resolv.conf"
    grep -qx IPV6=yes "$DM_ROOT/etc/default/ufw"
    grep -qx 'allowipv6 = auto' "$f2b"
    dm_ipv6_confirm "$DM_IPV6_PENDING_ID"
}

case_ipv6_no_firewall() {
    dm_ipv6_toggle off --yes
    [[ $DM_IPV6_UFW == 未安装 && $DM_IPV6_F2B == 未安装 ]]
    dm_ipv6_confirm "$DM_IPV6_PENDING_ID"
    dm_ipv6_toggle on --yes
    dm_ipv6_confirm "$DM_IPV6_PENDING_ID"
    [[ ! -e $DM_ROOT/etc/default/ufw && ! -e $DM_ROOT/etc/fail2ban ]]
}

case_ipv6_ssh_and_single_stack() {
    : > "$DM_ROOT/mock-ipv6-only"
    expect_failure dm_ipv6_preflight off
    rm -- "$DM_ROOT/mock-ipv6-only"
    SSH_CONNECTION='2001:db8::123 42000 2001:db8::2 2222' dm_ipv6_preflight off
    [[ $DM_IPV6_HIGH_RISK == yes ]]
    [[ $(SSH_CONNECTION='::ffff:192.0.2.1 00100 ::ffff:192.0.2.2 2222' dm_ssh_session_family) == 4 ]]
    [[ $(dm_sysctl_iface_key eth0.100) == net.ipv6.conf.eth0/100 ]]
}

case_ipv6_sudo_without_ssh_environment() {
    export SUDO_USER=operator
    printf '/dev/pts/5\n' > "$DM_ROOT/mock-tty"
    [[ $(dm_ssh_session_family) == unknown-remote ]]
    dm_ipv6_preflight off
    [[ $DM_IPV6_HIGH_RISK == yes ]]
    expect_failure dm_ipv6_toggle off --yes
    [[ ! -d $DM_BACKUP_DIR ]]
    dm_is_interactive() { [[ ! -f $DM_ROOT/mock-apply-done ]]; }
    dm_confirm() { [[ ${2:-} == CONFIRM-DISABLE-IPV6 ]] && : > "$DM_ROOT/mock-apply-done"; }
    dm_ipv6_toggle off --yes
    [[ -e $DM_TX_DIR/timer ]]
    expect_failure dm_ipv6_confirm "$DM_IPV6_PENDING_ID"
    [[ $(<"$DM_TX_DIR/status") == pending ]]
    SSH_CONNECTION='192.0.2.55 44444 192.0.2.20 2222' dm_ipv6_confirm "$DM_IPV6_PENDING_ID"
    printf '/dev/ttyS0\n' > "$DM_ROOT/mock-tty"
    [[ $(dm_ssh_session_family) == local ]]
}

case_ipv6_residual_firewall() {
    local -a unavailable_commands=(ufw fail2ban-client)
    install_firewall_fixture
    ! command -v ufw >/dev/null && ! command -v fail2ban-client >/dev/null || return 1
    dm_ipv6_toggle off --yes
    [[ $DM_IPV6_UFW == '仅残留配置(未安装)' && $DM_IPV6_F2B == '仅残留配置(未安装)' ]]
    dm_ipv6_confirm "$DM_IPV6_PENDING_ID"
    grep -Fxq IPV6=yes "$DM_ROOT/etc/default/ufw"
    if grep -Eq '^(ufw|fail2ban-client) ' "$DM_ROOT/mock.log"; then return 1; fi
}

case_ipv6_ifupdown_dhcp6_lifecycle() {
    local iface=eth0.100 interfaces="$DM_ROOT/etc/network/interfaces" pidfile="$DM_ROOT/run/dhclient6.eth0.100.pid"
    mkdir -p -- "$DM_ROOT/etc/network" "$DM_ROOT/run/network" "$DM_ROOT/proc/602"
    printf 'iface %s inet dhcp\niface %s inet6 dhcp\n' "$iface" "$iface" > "$interfaces"
    printf '%s=%s\n' "$iface" "$iface" > "$DM_ROOT/run/network/ifstate"
    ifup "$iface=$iface"
    printf '602\n' > "$DM_ROOT/run/dhclient.$iface.pid"
    printf '%s\0' /sbin/dhclient -4 -pf "/run/dhclient.$iface.pid" "$iface" > "$DM_ROOT/proc/602/cmdline"
    dm_ipv6_toggle off --yes
    [[ ! -e $pidfile && -f $DM_ROOT/run/dhclient.$iface.pid ]]
    grep -Fxq "dhclient -6 -x -pf $pidfile $iface" "$DM_ROOT/mock.log"
    dm_tx_rollback "$DM_IPV6_PENDING_ID"
    [[ $(<"$pidfile") == 601 ]]
    dm_ipv6_toggle off --yes
    dm_ipv6_confirm "$DM_IPV6_PENDING_ID"
    dm_ipv6_toggle on --yes
    [[ $(<"$pidfile") == 601 ]]
    dm_tx_rollback "$DM_IPV6_PENDING_ID"
    [[ ! -e $pidfile && $(<"$DM_ROOT/run/dhclient.$iface.pid") == 602 ]]
    printf '602\n' > "$pidfile"
    dm_ipv6_toggle off --yes
    [[ $(<"$pidfile") == 602 ]]
    dm_ipv6_confirm "$DM_IPV6_PENDING_ID"
}

case_ipv6_ifup_daemon_lock_fd() (
    local id daemon attempt
    local parent="$DM_ROOT/etc/hosts" iface=eth0.100
    export DM_TEST_REAL_FLOCK=${DM_TEST_REAL_FLOCK:-}
    trap 'if [[ -s $DM_ROOT/mock-ifup-daemon-pid ]]; then kill "$(<"$DM_ROOT/mock-ifup-daemon-pid")" 2>/dev/null || :; fi' EXIT
    (
        dm_acquire_lock
        export DM_TEST_LOCK_FD=$DM_LOCK_FD
        # 对照组确认当前 Bash 确实会把高号 FD 传给外部进程。
        "$BASH" --noprofile --norc -c ': >&"$DM_TEST_LOCK_FD"'
        dm_tx_begin '测试 ifup 锁继承' "$parent"
        mkdir -p -- "$DM_ROOT/run/network"
        printf '%s=%s\n' "$iface" "$iface" > "$DM_ROOT/run/network/ifstate"
        printf 'iface %s inet6 dhcp\n' "$iface" > "$DM_TX_DIR/ifupdown-ipv6"
        dm_arm_rollback_timer "$DM_TX_ID" 90
        dm_ifupdown_apply on
        ( : >&"$DM_LOCK_FD" )
        if [[ -n $DM_TEST_REAL_FLOCK ]]; then
            expect_failure "$BASH" --noprofile --norc -c 'source "$1"; dm_acquire_lock' bash "$bundle"
        fi
        printf '%s\n' "$DM_TX_ID" > "$DM_ROOT/mock-lock-test-id"
        printf 'temporary network configuration\n' > "$parent"
    )
    id=$(<"$DM_ROOT/mock-lock-test-id")
    daemon=$(<"$DM_ROOT/mock-ifup-daemon-pid")
    for ((attempt=0; attempt<50; attempt++)); do
        [[ ! -s $DM_ROOT/mock-ifup-daemon-fd ]] || break
        sleep 0.1
    done
    [[ $(<"$DM_ROOT/mock-ifup-daemon-fd") == closed ]]
    kill -0 "$daemon"
    # 两个全新的进程在守护进程存活时通过事务的实际加锁入口。
    timeout 15 "$BASH" --noprofile --norc -c 'source "$1"; dm_tx_commit "$2"' bash "$bundle" "$id"
    timeout 15 "$BASH" --noprofile --norc -c 'source "$1"; dm_tx_rollback "$2"' bash "$bundle" "$id"
    [[ $(<"$parent") == '::1 localhost' && $(<"$(dm_tx_dir "$id")/status") == rolled-back ]]
)

case_dns_immutable_replace_failure() {
    local file="$DM_ROOT/etc/resolv.conf" original lock log="$DM_ROOT/mock.log"
    original=$(<"$file")
    chattr +i -- "$file"
    printf '%s\n' "$file" > "$DM_ROOT/mock-mv-failure"
    expect_failure dm_dns_configure domestic yes
    [[ $(<"$file") == "$original" && $(<"$DM_TX_DIR/status") == rolled-back ]]
    dm_file_immutable "$file"
    awk -v file="$file" '
        $0=="chattr -i -- " file { unlock=NR }
        /^mv -fT -- / && substr($0,length($0)-length(file))==" " file { move=NR; attempts++ }
        $0=="chattr +i -- " file { lock=NR }
        END { exit !(unlock && move==unlock+1 && lock==move+1 && attempts==1) }' "$log"

    # 单独验证回滚入口面对内容一致、仅缺 +i 的文件，可在 mv 仍故障时原地恢复。
    dm_acquire_lock
    dm_tx_begin '测试原地恢复静态 DNS 锁' "$file"
    lock=$DM_TX_ID
    chattr -i -- "$file"
    dm_tx_rollback "$lock"
    dm_file_immutable "$file"
    [[ $(grep -Ec '^mv -fT -- .* /.*etc/resolv\.conf$' "$log") == 1 ]]
    dm_release_lock
}

case_dns_force_tcp_static() {
    local file="$DM_ROOT/etc/resolv.conf" original expected history out="$DM_ROOT/operation.log" option target
    original=$'nameserver 192.0.2.53\n  # options use-vc\n\t; options use-vc\n  options use-vc\noptions edns0 trust-ad timeout:2\nsearch example.org'
    printf '%s' "$original" > "$file"
    dm_resolv_use_vc_inspect
    [[ $DM_DNS_FORCE_TCP == off ]]
    dm_dns_set_force_tcp off
    [[ -z $(dm_tx_list) ]]
    dm_dns_set_force_tcp on > "$out"
    cmp -s -- "$file" <(printf '%s\noptions use-vc\n' "$original")
    grep -Fq 'A (dig +tcp) / AAAA (dig +tcp)' "$out"
    history=$(dm_tx_list)
    dm_dns_set_force_tcp on
    [[ $(dm_tx_list) == "$history" ]]
    ! dm_file_immutable "$file"

    {
        printf '%s\n' "$original"
        printf 'options use-vc \tuse-vc\noptions\tedns0 use-vc trust-ad timeout:2 use-vc\noptions use-vc attempts:3 single-request\n'
        printf '# last line has no newline'
    } > "$file"
    expected="$original"$'\noptions edns0 trust-ad timeout:2\noptions attempts:3 single-request\n# last line has no newline'
    : > "$DM_ROOT/mock.log"
    printf '1\n' > "$DM_ROOT/proc/sys/net/ipv6/conf/eth0.100/disable_ipv6"
    dm_dns_set_force_tcp off > "$out"
    cmp -s -- "$file" <(printf '%s' "$expected")
    [[ $(grep '^dig ' "$DM_ROOT/mock.log") == 'dig -r +time=3 +tries=1 +noall +answer deb.debian.org A' ]]
    grep -Fq 'A (dig)' "$out"

    history=$(dm_tx_list)
    for option in 'use-vc # comment' 'edns0 ; comment' 'edns0 use-vc-extra' '-use-vc' '-use-vc-extra'; do
        printf 'nameserver 192.0.2.53\noptions %s\n' "$option" > "$file"
        dm_resolv_use_vc_inspect
        [[ $DM_DNS_FORCE_TCP == ambiguous ]]
        expect_failure dm_dns_set_force_tcp on 2> "$out"
        grep -Fq "$file:2" "$out"
        expect_failure dm_dns_set_force_tcp off 2> "$out"
        grep -Fq "$file:2" "$out"
        cmp -s -- "$file" <(printf 'nameserver 192.0.2.53\noptions %s\n' "$option")
    done
    printf '%s\n' '# nameserver 192.0.2.53' 'nameserver not-an-ip' 'nameserver 999.0.0.1' > "$file"
    expect_failure dm_dns_set_force_tcp on 2> "$out"
    grep -Fq '没有可用的 nameserver' "$out"
    : > "$file"
    expect_failure dm_dns_set_force_tcp on 2> "$out"
    grep -Fq '没有可用的 nameserver' "$out"
    rm -- "$file"
    expect_failure dm_dns_set_force_tcp on 2> "$out"
    grep -Fq '配置文件不存在' "$out"
    [[ $(dm_tx_list) == "$history" ]]

    target="$DM_ROOT/etc/resolv.static"
    ln -s -- resolv.static "$file"
    printf 'nameserver 2001:db8::53\n\n' > "$target"
    : > "$DM_ROOT/mock-ipv6-only"
    printf '0\n' > "$DM_ROOT/proc/sys/net/ipv6/conf/eth0.100/disable_ipv6"
    : > "$DM_ROOT/mock.log"
    dm_dns_set_force_tcp on > "$out"
    [[ -L $file && $(readlink -- "$file") == resolv.static ]]
    cmp -s -- "$target" <(printf 'nameserver 2001:db8::53\n\noptions use-vc\n')
    [[ $(grep '^dig ' "$DM_ROOT/mock.log") == 'dig -r +tcp +time=3 +tries=1 +noall +answer deb.debian.org AAAA' ]]
    grep -Fq "$file" "$DM_TX_DIR/manifest.tsv"
    grep -Fq "$target" "$DM_TX_DIR/manifest.tsv"
    dm_tx_rollback "$DM_TX_ID"
    [[ -L $file && $(readlink -- "$file") == resolv.static ]]
    cmp -s -- "$target" <(printf 'nameserver 2001:db8::53\n\n')
}

case_dns_force_tcp_lock_and_rollback() {
    local file="$DM_ROOT/etc/resolv.conf" original id out="$DM_ROOT/operation.log" operation
    original=$(<"$file")
    chattr +i -- "$file"
    expect_failure dm_dns_set_force_tcp on 2> "$out"
    grep -Fq '已由管理员锁定' "$out"
    [[ $(<"$file") == "$original" && -z $(dm_tx_list) ]]
    dm_file_immutable "$file"
    (umask 077; mkdir -p -- "$DM_STATE_DIR")
    printf '%s\n' "$file" > "$DM_STATE_DIR/dns-lock"
    : > "$DM_ROOT/mock.log"
    dm_dns_set_force_tcp on > "$out"
    id=$DM_TX_ID
    grep -Fxq "chattr -i -- $file" "$DM_ROOT/mock.log"
    grep -Fxq "chattr +i -- $file" "$DM_ROOT/mock.log"
    grep -Fq '已锁定（脚本管理）' "$out"
    dm_file_immutable "$file"
    dm_tx_rollback "$id"
    [[ $(<"$file") == "$original" && $(<"$(dm_tx_dir "$id")/status") == rolled-back ]]
    dm_file_immutable "$file"

    : > "$DM_ROOT/mock-dns-tcp-failure"
    expect_failure dm_dns_set_force_tcp on 2> "$out"
    grep -Fq 'DNS A 记录解析失败（dig +tcp）' "$out"
    [[ $(<"$file") == "$original" && $(<"$DM_TX_DIR/status") == rolled-back ]]
    dm_file_immutable "$file"
    rm -- "$DM_ROOT/mock-dns-tcp-failure"
    for operation in -i +i; do
        printf '%s\n' "$operation" > "$DM_ROOT/mock-chattr-fail-once"
        expect_failure dm_dns_set_force_tcp on
        [[ $(<"$file") == "$original" && $(<"$DM_TX_DIR/status") == rolled-back ]]
        dm_file_immutable "$file"
    done
    printf '%s\n' "$file" > "$DM_ROOT/mock-mv-failure"
    expect_failure dm_dns_set_force_tcp on
    [[ $(<"$file") == "$original" && $(<"$DM_TX_DIR/status") == rolled-back ]]
    dm_file_immutable "$file"
    rm -- "$DM_ROOT/mock-mv-failure"
    (
        dm_tx_commit() { return 1; }
        expect_failure dm_dns_set_force_tcp on
        [[ $(<"$file") == "$original" && $(<"$DM_TX_DIR/status") == rolled-back ]]
        dm_file_immutable "$file"
    )

    dm_dns_set_force_tcp on
    original=$(<"$file")
    dm_dns_configure domestic no > "$out"
    grep -Fxq 'options use-vc' "$file"
    grep -Eq '强制 TCP 策略 +开启' "$out"
    dm_tx_rollback "$DM_TX_ID"
    [[ $(<"$file") == "$original" ]]
    dm_ipv6_toggle off --yes
    grep -Fxq 'options use-vc' "$file"
    dm_tx_rollback "$DM_IPV6_PENDING_ID"
    [[ $(<"$file") == "$original" ]]
    dm_file_immutable "$file"
    if [[ $OSTYPE != msys* && $OSTYPE != cygwin* && $EUID != 0 ]]; then
        (
            trap 'chmod 700 -- "$DM_STATE_DIR" 2>/dev/null || :' EXIT
            trap 'exit 130' INT
            trap 'exit 143' TERM
            chmod 000 -- "$DM_STATE_DIR"
            dm_dns_status_show > "$out"
        )
        grep -Fq '已锁定（归属需 root 核对）' "$out"
    fi
}

case_dns_force_tcp_unsupported() {
    local file="$DM_ROOT/etc/resolv.conf" out="$DM_ROOT/operation.log"
    mkdir -p -- "$DM_ROOT/run/systemd/resolve" "$DM_ROOT/run/resolvconf"
    printf 'nameserver 127.0.0.53\n' > "$DM_ROOT/run/systemd/resolve/stub-resolv.conf"
    rm -- "$file"
    ln -s -- ../run/systemd/resolve/stub-resolv.conf "$file"
    : > "$DM_ROOT/mock-resolved"
    dm_dns_status_show > "$out"
    grep -Eq '管理模式 +systemd-resolved' "$out"
    grep -Eq '强制 TCP 策略 +不适用' "$out"
    grep -Fq "$DM_ROOT/run/systemd/resolve/stub-resolv.conf" "$out"
    expect_failure dm_dns_set_force_tcp on 2> "$out"
    grep -Fq '没有强制普通上游走明文 TCP 53 的配置项' "$out"
    [[ -L $file ]]
    rm -- "$file"
    printf 'nameserver 127.0.0.53\nnameserver 127.0.0.54\n' > "$file"
    expect_failure dm_dns_set_force_tcp off 2> "$out"
    grep -Fq '当前 DNS 由 systemd-resolved 管理' "$out"
    dm_dns_status_show > "$out"
    grep -Eq '强制 TCP 策略 +不适用' "$out"
    rm -- "$DM_ROOT/mock-resolved"
    expect_failure dm_dns_set_force_tcp on 2> "$out"
    grep -Fq '服务未运行' "$out"
    dm_dns_status_show > "$out"
    grep -Eq '管理模式 +stub-inactive' "$out"
    grep -Eq '强制 TCP 策略 +不适用' "$out"
    rm -- "$file"
    printf 'nameserver 192.0.2.53\n' > "$DM_ROOT/run/resolvconf/resolv.conf"
    ln -s -- ../run/resolvconf/resolv.conf "$file"
    expect_failure dm_dns_set_force_tcp on 2> "$out"
    grep -Fq '由其他服务动态生成' "$out"
    dm_dns_status_show > "$out"
    grep -Eq '管理模式 +动态' "$out"
    grep -Eq '强制 TCP 策略 +不适用' "$out"
    rm -- "$file"
    printf 'nameserver 192.0.2.53\n' > "$file"
    printf 'hosts:          files resolve [!UNAVAIL=return] dns\n' > "$DM_ROOT/etc/nsswitch.conf"
    : > "$DM_ROOT/mock-resolved"
    expect_failure dm_dns_set_force_tcp on 2> "$out"
    grep -Fq '当前 DNS 由 systemd-resolved 管理' "$out"
    dm_dns_status_show > "$out"
    grep -Eq '管理模式 +systemd-resolved' "$out"
    grep -Eq '生效服务器 +未读取到上游 \(resolved\)' "$out"
    if grep -Fq '192.0.2.53' "$out"; then return 1; fi
    grep -Eq '强制 TCP 策略 +不适用' "$out"
    printf 'hosts:          files dns resolve [!UNAVAIL=return]\n' > "$DM_ROOT/etc/nsswitch.conf"
    dm_dns_status_show > "$out"
    grep -Eq '管理模式 +静态' "$out"
    printf 'hosts:          files resolve [!UNAVAIL=return] dns\n' > "$DM_ROOT/etc/nsswitch.conf"
    rm -- "$DM_ROOT/mock-resolved"
    dm_dns_status_show > "$out"
    grep -Eq '管理模式 +静态' "$out"
    rm -- "$DM_ROOT/etc/nsswitch.conf"
    rm -- "$file"
    ln -s -- ../../outside.conf "$file"
    expect_failure dm_dns_set_force_tcp on 2> "$out"
    grep -Fq '超出配置根目录' "$out"
    [[ -z $(dm_tx_list) ]]
}

case_dns_query_and_tcp_probe() {
    local file="$DM_ROOT/etc/resolv.conf" log="$DM_ROOT/mock.log" out="$DM_ROOT/operation.log"
    local -a unavailable_commands=()
    : > "$DM_ROOT/mock-dns-udp-failure"
    expect_failure dm_dns_query A
    [[ $DM_DNS_QUERY_METHOD == dig ]]
    printf 'options use-vc\n' >> "$file"
    dm_dns_query A > "$out"
    [[ $DM_DNS_QUERY_METHOD == 'dig +tcp' && $(<"$out") == 192.0.2.10 ]]
    grep -Fxq 'dig -r +tcp +time=3 +tries=1 +noall +answer deb.debian.org A' "$log"
    : > "$DM_ROOT/mock-dns-cname-only"
    expect_failure dm_dns_query A
    rm -- "$DM_ROOT/mock-dns-cname-only"

    unavailable_commands=(dig)
    export RES_OPTIONS='debug timeout:99'
    dm_dns_query A > "$out"
    [[ $DM_DNS_QUERY_METHOD == 'getent (use-vc)' && $(<"$out") == '192.0.2.10 STREAM deb.debian.org' ]]
    grep -Fxq 'getent -s hosts:dns ahostsv4 deb.debian.org' "$log"
    dm_dns_query AAAA > "$out"
    [[ $(<"$out") == 2001:db8::10 ]]
    grep -Fxq 'getent -s hosts:dns ahostsv6 deb.debian.org' "$log"
    printf 'fail\n' > "$DM_ROOT/mock-getent-ipv6"
    dm_dns_query AAAA > "$out"
    [[ $(<"$out") == 2001:db8::10 ]]
    grep -Fxq 'getent -s hosts:dns hosts deb.debian.org' "$log"
    printf 'mapped\n' > "$DM_ROOT/mock-getent-ipv6"
    : > "$DM_ROOT/mock-getent-hosts-v4-only"
    expect_failure dm_dns_query AAAA
    printf 'nameserver 192.0.2.53\n' > "$file"
    dm_dns_query A
    [[ $DM_DNS_QUERY_METHOD == getent ]]

    unavailable_commands=()
    printf 'nameserver 127.0.0.53\n' > "$file"
    : > "$DM_ROOT/mock-resolved"
    dm_dns_query AAAA
    [[ $DM_DNS_QUERY_METHOD == resolvectl ]]
    grep -Fxq 'resolvectl query --type=AAAA deb.debian.org' "$log"
    unavailable_commands=(resolvectl)
    rm -- "$DM_ROOT/mock-dns-udp-failure"
    dm_dns_query A
    [[ $DM_DNS_QUERY_METHOD == dig ]]

    unavailable_commands=()
    dm_tcp_probe 4
    [[ $DM_TCP_PROBE_TARGET == deb.debian.org:443 ]]
    grep -Fxq 'curl -q --noproxy * -4 --connect-timeout 3 --max-time 4 -sI -o /dev/null https://deb.debian.org' "$log"
    unavailable_commands=(curl)
    printf '9.9.9.9\n' > "$DM_ROOT/mock-tcp-address"
    : > "$log"
    dm_tcp_probe 4
    [[ $DM_TCP_PROBE_TARGET == 9.9.9.9:443 && $(<"$log") == $'TCP/443 1.1.1.1\nTCP/443 9.9.9.9' ]]
    unavailable_commands=()
    : > "$DM_ROOT/mock-curl-failure"
    : > "$log"
    expect_failure dm_tcp_probe 6
    [[ $DM_TCP_PROBE_TARGET == '2606:4700:4700::1111 / 2620:fe::fe / 2400:3200::1' ]]
    [[ $(grep '^TCP/443 ' "$log") == $'TCP/443 2606:4700:4700::1111\nTCP/443 2620:fe::fe\nTCP/443 2400:3200::1' ]]
    dm_diagnose_network > "$out"
    grep -Fq 'TCP/443 通过 (9.9.9.9:443)' "$out"
    grep -Fq 'TCP/443 失败 (2606:4700:4700::1111 / 2620:fe::fe / 2400:3200::1)' "$out"
    grep -Fq '强制 TCP：不适用' "$out"
    grep -Fq 'AAAA 通过 (resolvectl)' "$out"
    printf '2620:fe::fe\n' > "$DM_ROOT/mock-tcp-address"
    dm_tcp_probe 6
    [[ $DM_TCP_PROBE_TARGET == '[2620:fe::fe]:443' ]]
    dm_diagnose_network > "$out"
    grep -Fq 'TCP/443 通过 ([2620:fe::fe]:443)' "$out"
}

case_ipv6_network_warnings() {
    local out="$DM_ROOT/operation.log"
    mkdir -p -- "$DM_ROOT/etc/NetworkManager/system-connections" "$DM_ROOT/run/systemd/resolve"
    printf 'active profile\n' > "$DM_ROOT/etc/NetworkManager/system-connections/main.nmconnection"
    : > "$DM_ROOT/mock-resolved"
    dm_acquire_lock
    dm_tx_begin '测试预警'
    dm_nm_plan off 2> "$out"
    grep -Fq '备用 VPN」(22222222-2222-2222-2222-222222222222)' "$out"
    if grep -Fq '33333333-3333-3333-3333-333333333333' "$out"; then return 1; fi
    DM_DNS_MODE=systemd-resolved DM_DNS_FILE="$DM_ROOT/etc/systemd/resolved.conf.d/test.conf"
    dm_dns_sync_for_ipv6 off inherit 2> "$out"
    grep -Fq 'Link 9 (wg0): fe80::53%wg0 [2001:db8::53]:853#resolver' "$out"
    if grep -Eq 'Link 2|Global:' "$out"; then return 1; fi
    dm_tx_discard "$DM_TX_ID"
    dm_release_lock
}

case_ipv6_linked_rollback() {
    : > "$DM_ROOT/mock-dns-failure"
    expect_failure dm_ipv6_toggle off --yes
    grep -q 'nameserver 2001:db8::53' "$DM_ROOT/etc/resolv.conf"
    [[ $(<"$DM_ROOT/proc/sys/net/ipv6/conf/eth0.100/disable_ipv6") == 0 && ! -e $(dm_ipv6_sysctl_file) ]]
    [[ $(dm_tx_list) == *$'\trolled-back\t'* ]]
}

case_ipv6_apt_conflict_paths() {
    : > "$DM_ROOT/mock-force-ipv4"
    printf 'Acquire::ForceIPv4 "true";\n' > "$DM_ROOT/etc/apt/apt.conf.d/99force-ipv4"
    if dm_ipv6_toggle on --yes > "$DM_ROOT/operation.log" 2>&1; then return 1; fi
    grep -Fq "$DM_ROOT/etc/apt/apt.conf.d/99force-ipv4" "$DM_ROOT/operation.log"
    [[ $(dm_tx_list) == *$'\trolled-back\t'* ]]
}

case_gai_table() {
    local file="$DM_ROOT/etc/gai.conf" row prefix label precedence
    printf '# administrator\nlabel ::1/128 0\n' > "$file"
    expect_failure dm_gai_set_prefer_ipv4 on
    [[ $(<"$file") == $'# administrator\nlabel ::1/128 0' ]]
    printf '# administrator\n' > "$file"
    dm_gai_set_prefer_ipv4 on
    [[ $(grep -c '^label ' "$file") == 9 && $(grep -c '^precedence ' "$file") == 9 ]]
    for row in '::1/128 0 50' '::/0 1 40' '::ffff:0:0/96 4 100' '2002::/16 2 30' '2001::/32 5 5' \
        'fc00::/7 13 3' '::/96 3 1' 'fec0::/10 11 1' '3ffe::/16 12 1'; do
        read -r prefix label precedence <<< "$row"
        awk -v p="$prefix" -v l="$label" -v c="$precedence" '
            $2==p && $1=="label" && $3==l {label=1}
            $2==p && $1=="precedence" && $3==c {precedence=1}
            END {exit !(label && precedence)}' "$file" || return 1
    done
    dm_gai_set_prefer_ipv4 off
    [[ $(<"$file") == '# administrator' ]]
}

case_bbr_unique_noop() {
    local file
    file=$(dm_bbr_file)
    printf 'net.core.default_qdisc=fq\nnet.ipv4.tcp_congestion_control=bbr\n' > "$file"
    sysctl -w net.core.default_qdisc=fq net.ipv4.tcp_congestion_control=bbr
    local original
    original=$(sha256sum "$file")
    dm_bbr_enable
    [[ $(sha256sum "$file") == "$original" && ! -d $DM_BACKUP_DIR ]]
}

case_bbr_duplicate_conflict() {
    printf 'net.core.default_qdisc = fq_codel\nvm.swappiness=60\n' > "$DM_ROOT/etc/sysctl.conf"
    printf '# keep\nnet/ipv4/tcp_congestion_control = cubic\nnet.core.default_qdisc = fq\n' > "$DM_ROOT/etc/sysctl.d/10-old.conf"
    dm_bbr_enable > "$DM_ROOT/operation.log"
    grep -Fq 'sysctl.conf:1:' "$DM_ROOT/operation.log"
    grep -Fq '10-old.conf:2:' "$DM_ROOT/operation.log"
    grep -Fxq 'vm.swappiness=60' "$DM_ROOT/etc/sysctl.conf"
    grep -q '^# DEBIAN-MANAGER BBR replaced:' "$DM_ROOT/etc/sysctl.d/10-old.conf"
    [[ $(dm_bbr_scan_configs | wc -l) == 2 ]]
    dm_bbr_runtime_matches
}

case_bbr_debian13_migrate() {
    printf 'net.ipv4.tcp_congestion_control = bbr\n' > "$DM_ROOT/etc/sysctl.conf"
    dm_bbr_enable
    [[ -f $(dm_bbr_file) ]]
    grep -q '^# DEBIAN-MANAGER BBR replaced:' "$DM_ROOT/etc/sysctl.conf"
}

case_bbr_readonly_conflict() {
    local location
    for location in run usr/local/lib usr/lib lib; do
        mkdir -p -- "$DM_ROOT/$location/sysctl.d"
        printf 'net.core.default_qdisc = fq_codel\n' > "$DM_ROOT/$location/sysctl.d/zz-vendor.conf"
    done
    [[ $(dm_bbr_scan_configs | wc -l) == 1 ]]
    [[ $(dm_sysctl_effective_files) == "$DM_ROOT/run/sysctl.d/zz-vendor.conf" ]]
    expect_failure dm_bbr_enable
    [[ ! -e $(dm_bbr_file) ]]
}

case_bbr_sysctl_masks_and_comments() {
    local file managed overview vendor="${DM_ROOT}/usr/lib/sysctl.d"
    mkdir -p -- "$vendor"
    printf 'net.core.default_qdisc = cake\nnet.ipv6.conf.all.disable_ipv6 = 1\n' > "$vendor/10-vendor.conf"
    printf 'net.ipv4.tcp_congestion_control = cubic\n' > "$vendor/20-empty.conf"
    printf 'net.core.default_qdisc = cake\n' > "$vendor/30-override.conf"
    ln -s -- /dev/null "$DM_ROOT/etc/sysctl.d/10-vendor.conf"
    : > "$DM_ROOT/etc/sysctl.d/20-empty.conf"
    printf 'net.core.default_qdisc = fq # bad\nnet.ipv4.tcp_congestion_control = bbr ; bad\n' > "$DM_ROOT/etc/sysctl.d/30-override.conf"
    [[ -L $DM_ROOT/etc/sysctl.d/10-vendor.conf ]]
    [[ $(dm_sysctl_effective_files) == "$DM_ROOT/etc/sysctl.d/30-override.conf" ]]
    dm_ipv6_check_sysctl_conflicts "$(dm_ipv6_sysctl_file)"
    managed=$(dm_bbr_file)
    printf 'net.core.default_qdisc = fq # bad\nnet.ipv4.tcp_congestion_control = bbr\n' > "$managed"
    file=$(dm_bbr_scan_configs)
    [[ $file == *'含行尾注释'* && $file != *'/usr/lib/'* ]]
    dm_bbr_enable
    grep -Fxq '# DEBIAN-MANAGER BBR replaced: net.core.default_qdisc = fq # bad' "$DM_ROOT/etc/sysctl.d/30-override.conf"
    grep -Fxq 'net.core.default_qdisc = fq' "$managed"
    [[ $(wc -l < "$managed") == 3 ]]
    grep -Fxq 'sysctl -w net.core.default_qdisc=fq net.ipv4.tcp_congestion_control=bbr' "$DM_ROOT/mock.log"
    overview=$(dm_detect_bbr_and_swap_state 2>&1)
    [[ $overview == *"$managed:2:"* && $overview == *'拥塞控制 bbr'* && $overview != *'持久化未规范'* &&
        $overview != *'多处持久设置'* && $overview != *"$vendor/"* && $overview != *'30-override.conf'* ]]
    printf 'vm.swappiness=60\n' >> "$managed"
    expect_failure dm_bbr_enable
    grep -Fxq 'vm.swappiness=60' "$managed"
}

case_bbr_runtime_rollback() {
    printf 'net.ipv4.tcp_congestion_control = cubic\n' > "$DM_ROOT/etc/sysctl.conf"
    : > "$DM_ROOT/mock-bbr-load-failure"
    expect_failure dm_bbr_enable
    [[ ! -e $(dm_bbr_file) && $(<"$DM_ROOT/etc/sysctl.conf") == 'net.ipv4.tcp_congestion_control = cubic' ]]
    [[ $(dm_tx_list) == *$'\trolled-back\t'* ]]
}

case_ssh_cleanup_and_confirm() {
    local log="$DM_ROOT/ssh-cleanup.log" confirm_calls=0
    expect_failure dm_ssh_rotate_cleanup 2> "$log"
    grep -Fq '请先执行换钥第 1 步。' "$log"
    if grep -Fq 'allowusers' "$log"; then return 1; fi
    dm_ssh_rotate_prepare ed25519
    expect_failure dm_ssh_rotate_cleanup 2> "$log"
    grep -Fq '请先完成换钥第 2 步。' "$log"
    if grep -Fq 'allowusers' "$log"; then return 1; fi
    : > "$DM_ROOT/mock.log"
    dm_confirm() { confirm_calls=$((confirm_calls + 1)); [[ $# == 1 ]]; }
    dm_ssh_rotate_activate
    [[ $confirm_calls == 1 && $(<"$DM_TX_DIR/status") == committed ]]
    if grep -Fq 'systemd-run' "$DM_ROOT/mock.log"; then return 1; fi
    "$BASH" --noprofile --norc -c '
        set -euo pipefail
        source "$1"
        dm_init
        printf "  CONFIRM-TEST \r\n" | dm_confirm "确认" "CONFIRM-TEST" 2>"$2"
        grep -Fxq "  CONFIRM-TEST" "$2"
        printf " y \r\n" | dm_confirm "确认" 2>/dev/null
        DM_UI_NEEDS_PAUSE=no
        rc=0
        dm_confirm "确认" "CONFIRM-TEST" <<< "" 2>"$2" || rc=$?
        [[ $rc == 1 && $(<"$2") == *"已取消操作。"* && $DM_UI_NEEDS_PAUSE == yes ]]
        DM_UI_NEEDS_PAUSE=no
        rc=0
        dm_confirm "确认" "CONFIRM-TEST" <<< "wrong" 2>"$2" || rc=$?
        [[ $rc == 1 && $(<"$2") == *"验证码不匹配，操作已取消。"* && $DM_UI_NEEDS_PAUSE == yes ]]
    ' bash "$bundle" "$log"
}

case_ssh_rotation() {
    local pair public old_public fp
    for pair in 11/bullseye 12/bookworm 13/trixie; do
        os_fixture "${pair%/*}" "${pair#*/}"
        dm_ssh_rotate_prepare ed25519 || return 1
        public=$(dm_ssh_rotation_key) || return 1
        fp=$(dm_ssh_fingerprint "$public") || return 1
        if [[ ${pair%/*} == 11 ]]; then old_public=$public; fi
        [[ -f ${public%.pub} && $fp == SHA256:* ]] || return 1
    done
    printf 'Include sshd_config.d/*.conf\n' >> "$DM_ROOT/etc/ssh/sshd_config"
    printf 'Match User root\n    PasswordAuthentication yes\n' > "$DM_ROOT/etc/ssh/sshd_config.d/cloud.conf"
    : > "$DM_ROOT/mock.log"
    dm_ssh_rotate_activate
    [[ $(<"$DM_TX_DIR/status") == committed ]]
    if grep -Fq 'systemd-run' "$DM_ROOT/mock.log"; then return 1; fi
    grep -q '^AllowUsers root$' "$DM_ROOT/etc/ssh/sshd_config"
    grep -q '^# DEBIAN-MANAGER SSH replaced:' "$DM_ROOT/etc/ssh/sshd_config.d/cloud.conf"
    cmp -s -- "$public" "$DM_ROOT/root/.ssh/authorized_keys"
    dm_ssh_rotate_cleanup
    [[ ! -e $old_public && ! -e ${old_public%.pub} && -f $public ]]
}

case_ssh_password_switch() {
    : > "$DM_ROOT/mock-ssh-socket"
    dm_ssh_rotate_prepare ed25519
    dm_ssh_set_root_password_login on
    local current
    current=$(dm_ssh_effective root)
    dm_ssh_expect "$current" pubkeyauthentication yes
    dm_ssh_expect "$current" passwordauthentication yes
    : > "$DM_ROOT/mock.log"
    dm_ssh_set_root_password_login off
    [[ $(<"$DM_TX_DIR/status") == committed ]]
    if grep -Fq 'systemd-run' "$DM_ROOT/mock.log"; then return 1; fi
    current=$(dm_ssh_effective root)
    dm_ssh_expect "$current" pubkeyauthentication yes
    dm_ssh_expect "$current" passwordauthentication no
    dm_ssh_expect "$current" kbdinteractiveauthentication no
}

case_ssh_password_after_rotation() {
    local main="$DM_ROOT/etc/ssh/sshd_config" public current
    dm_ssh_rotate_prepare ed25519
    public=$(dm_ssh_rotation_key)
    dm_ssh_rotate_activate
    [[ $(<"$DM_TX_DIR/status") == committed ]]
    dm_ssh_set_root_password_login on
    current=$(dm_ssh_effective root)
    dm_ssh_expect "$current" authenticationmethods any
    dm_ssh_expect "$current" passwordauthentication yes
    dm_ssh_expect "$current" permitrootlogin yes
    dm_ssh_expect "$current" pubkeyauthentication yes
    cmp -s -- "$public" "$DM_ROOT/root/.ssh/authorized_keys"
    grep -Fxq 'AllowUsers root' "$main"
    dm_tx_rollback "$DM_TX_ID"
    dm_ssh_verify_only_root
    printf 'AuthenticationMethods publickey\n' > "$main"
    expect_failure dm_ssh_set_root_password_login on
    [[ $(<"$main") == 'AuthenticationMethods publickey' ]]
}

case_ssh_include_cycle() {
    printf 'Include sshd_config.d/cycle.conf\n' >> "$DM_ROOT/etc/ssh/sshd_config"
    printf 'Include sshd_config\n' > "$DM_ROOT/etc/ssh/sshd_config.d/cycle.conf"
    expect_failure dm_ssh_scan_includes
}

case_ssh_port_service() {
    install_firewall_fixture
    : > "$DM_ROOT/mock.log"
    dm_ssh_set_port 002223
    [[ $(<"$DM_TX_DIR/status") == committed ]]
    if grep -Fq 'systemd-run' "$DM_ROOT/mock.log"; then return 1; fi
    local ports
    ports=$(dm_ssh_ports)
    grep -qx 2222 <<< "$ports"
    grep -qx 2223 <<< "$ports"
    grep -Fq 'ufw prepend allow in 2223/tcp' "$DM_ROOT/mock.log"
    grep -Fq 'systemctl reload ssh.service' "$DM_ROOT/mock.log"
}

case_ssh_port_socket() {
    : > "$DM_ROOT/mock-ssh-socket"
    : > "$DM_ROOT/mock-ssh-service-active"
    expect_failure systemctl restart ssh.socket
    : > "$DM_ROOT/mock.log"
    dm_ssh_set_port 2224
    [[ $(<"$DM_TX_DIR/status") == committed ]]
    if grep -Fq 'systemd-run' "$DM_ROOT/mock.log"; then return 1; fi
    local dropin="$DM_ROOT/etc/systemd/system/ssh.socket.d/99-debian-mgr-port.conf"
    grep -Fxq 'ListenStream=[::]:2222' "$dropin"
    grep -Fxq 'ListenStream=[::]:2224' "$dropin"
    awk '
        /systemctl stop ssh.service ssh.socket/ {stop=NR}
        /systemctl start ssh.socket/ {start=NR}
        END {exit !(stop && start>stop)}' "$DM_ROOT/mock.log"
    [[ ! -f $DM_ROOT/mock-ssh-service-active && ! -f $DM_ROOT/mock-ssh-socket-stopped ]]
    grep -Fxq '[::]:2224' "$DM_ROOT/mock-ssh-socket-listeners"
    : > "$DM_ROOT/mock-ssh-service-active"
    dm_tx_rollback "$DM_TX_ID"
    [[ ! -e $dropin && $(dm_ssh_ports) == 2222 ]]
    [[ $(grep -Fxc 'systemctl stop ssh.service ssh.socket' "$DM_ROOT/mock.log") == 2 ]]
}

case_ssh_port_explicit_address() {
    local main="$DM_ROOT/etc/ssh/sshd_config"
    printf 'ListenAddress 0.0.0.0:22\nListenAddress [::]:22\nPort 2223\n' > "$main"
    [[ $(dm_ssh_ports) == 22 ]]
    dm_ssh_set_port 2223
    [[ $(<"$DM_TX_DIR/status") == committed ]]
    grep -Fxq 'ListenAddress 0.0.0.0:2223' "$main"
    grep -Fxq 'ListenAddress [::]:2223' "$main"
    grep -Fxq 'ListenAddress 0.0.0.0:22' "$main"
    grep -Fxq 2223 <<< "$(dm_ssh_ports)"
    dm_ssh_set_port 2224
    [[ $(<"$DM_TX_DIR/status") == committed ]]
    grep -Fxq 'ListenAddress [::]:2223' "$main"
    grep -Fxq 'ListenAddress [::]:2224' "$main"
}

case_ssh_port_fail2ban_sync() {
    local jail original
    install_firewall_fixture
    dm_fail2ban_install_and_configure 5 10 60
    jail=$(dm_fail2ban_ssh_jail_file)
    original=$(<"$jail")
    : > "$DM_ROOT/mock-f2b-reload-fail-once"
    expect_failure dm_ssh_set_port 2223
    [[ $(<"$jail") == "$original" && $(dm_ssh_ports) == 2222 && $(<"$DM_TX_DIR/status") == rolled-back ]]
    : > "$DM_ROOT/mock.log"
    dm_ssh_set_port 2223
    grep -Fxq 'port = 2222,2223' "$jail"
    grep -Fxq 'filter = sshd' "$jail"
    grep -Eq '^fail2ban-client -c .* -t$' "$DM_ROOT/mock.log"
    grep -Fxq 'fail2ban-client reload' "$DM_ROOT/mock.log"
    dm_tx_rollback "$DM_TX_ID"
    [[ $(<"$jail") == "$original" && $(dm_ssh_ports) == 2222 ]]
}

case_ssh_port_external_fail2ban() {
    local jail="$DM_ROOT/etc/fail2ban/jail.d/defaults-debian.conf" log="$DM_ROOT/operation.log" default
    mkdir -p -- "${jail%/*}"
    default=$'[sshd]\nenabled = true'
    printf '%s\n' "$default" > "$jail"
    : > "$DM_ROOT/mock-f2b-active"
    printf 'iptables-multiport\n' > "$DM_ROOT/mock-f2b-action"
    printf 'ssh\n' > "$DM_ROOT/mock-f2b-port"
    dm_ssh_set_port 2223 2> "$log"
    grep -Fq 'iptables-multiport 的端口 ssh' "$log"
    grep -Fq '手动更新其端口以覆盖新端口 2223' "$log"
    awk '/^fail2ban-client get sshd action iptables-multiport port$/ { checked=NR }
        /^systemctl reload ssh.service$/ { reloaded=NR }
        END { exit !(checked && checked<reloaded) }' "$DM_ROOT/mock.log"
    [[ $(<"$jail") == "$default" && ! -e $(dm_fail2ban_ssh_jail_file) && $(dm_ssh_ports) == $'2222\n2223' ]]
    dm_tx_rollback "$DM_TX_ID"

    printf 'ssh,2220:2225\n' > "$DM_ROOT/mock-f2b-port"
    dm_ssh_set_port 2223 2> "$log"
    if grep -Fq '检测到非受管的 Fail2Ban' "$log"; then return 1; fi
    dm_tx_rollback "$DM_TX_ID"

    printf 'nftables\n' > "$DM_ROOT/mock-f2b-action"
    printf 'allports\n' > "$DM_ROOT/mock-f2b-type"
    printf 'ssh\n' > "$DM_ROOT/mock-f2b-port"
    dm_ssh_set_port 2224 2> "$log"
    if grep -Fq '检测到非受管的 Fail2Ban' "$log"; then return 1; fi
    [[ $(<"$DM_TX_DIR/status") == committed ]]
}

case_ufw_incremental() {
    install_firewall_fixture
    : > "$DM_ROOT/mock-ufw-inactive"
    expect_failure ufw insert 1 allow in 2222/tcp
    : > "$DM_ROOT/mock.log"
    dm_ufw_block_smtp25
    grep -Fq 'ufw prepend allow in 2222/tcp' "$DM_ROOT/mock.log"
    grep -Fq 'ufw prepend deny in 25/tcp' "$DM_ROOT/mock.log"
    grep -Fq 'ufw prepend deny out 25/tcp' "$DM_ROOT/mock.log"
    if grep -Eq '^ufw.* reset( |$)|^ufw.* 22/tcp( |$)' "$DM_ROOT/mock.log"; then return 1; fi
    grep -q '^DEFAULT_INPUT_POLICY="DROP"$' "$DM_ROOT/etc/default/ufw"
    dm_ufw_verify_smtp yes
}

case_ufw_ssh_shadowed_before_enable() {
    local file="$DM_ROOT/etc/ufw/user.rules" file6="$DM_ROOT/etc/ufw/user6.rules" original original6 output
    install_firewall_fixture
    : > "$DM_ROOT/mock-ufw-inactive"
    original=$'### tuple ### deny tcp 1:1024 0.0.0.0/0 any 0.0.0.0/0 in\n### tuple ### reject tcp 2000:3000 0.0.0.0/0 any 192.0.2.1 in\n### tuple ### allow tcp 2222 0.0.0.0/0 any 0.0.0.0/0 in'
    original6=$'### tuple ### reject tcp 2222 2001:db8::20 any 2001:db8::55 in\n### tuple ### allow tcp 2222 ::/0 any ::/0 in'
    printf '%s\n' "$original" > "$file"
    printf '%s\n' "$original6" > "$file6"
    export SSH_CONNECTION='192.0.2.55 51234 192.0.2.20 2222'
    expect_failure dm_ufw_block_smtp25 > "$DM_ROOT/operation.log" 2>&1
    output=$(<"$DM_ROOT/operation.log")
    [[ $output == *'Skipping inserting existing rule (v6)'* && $output == *'前置规则 [2]（IPv4 IN）会阻断 SSH TCP 2222'* &&
        $output == *'前置规则 [4]（IPv6 IN）会阻断 SSH TCP 2222'* ]]
    [[ -f $DM_ROOT/mock-ufw-inactive && $(<"$file") == "$original" && $(<"$file6") == "$original6" &&
        $(<"$DM_TX_DIR/status") == rolled-back && ! -e $DM_STATE_DIR/ufw-smtp25 ]]
    if grep -Fxq 'ufw --force enable' "$DM_ROOT/mock.log"; then return 1; fi
}

case_ssh_port_ufw_shadowed() {
    local file="$DM_ROOT/etc/ufw/user.rules" original log="$DM_ROOT/operation.log"
    install_firewall_fixture
    original=$'### tuple ### reject tcp 2223 0.0.0.0/0 any 192.0.2.1 in\n### tuple ### allow tcp 2223 0.0.0.0/0 any 0.0.0.0/0 in'
    printf '%s\n' "$original" > "$file"
    expect_failure dm_ssh_set_port 2223 > "$log" 2>&1
    grep -Fxq 'Skipping inserting existing rule' "$log"
    grep -Fq '前置规则 [1]（IPv4 IN）会阻断 SSH TCP 2223' "$log"
    [[ $(<"$file") == "$original" && ! -s $DM_ROOT/etc/ufw/user6.rules &&
        $(dm_ssh_ports) == 2222 && $(<"$DM_TX_DIR/status") == rolled-back ]]
}

case_ufw_smtp_allow_order() {
    local file="$DM_ROOT/etc/ufw/user.rules" file6="$DM_ROOT/etc/ufw/user6.rules" log="$DM_ROOT/operation.log" blocked blocked6
    install_firewall_fixture
    dm_ufw_smtp_rules
    blocked=$(<"$file")
    blocked6=$(<"$file6")
    printf '### tuple ### allow tcp 25 192.0.2.20 any 192.0.2.1 in\n%s\n' "$blocked" > "$file"
    printf '### tuple ### allow any 25 2001:db8::20 any 2001:db8::55 out\n%s\n' "$blocked6" > "$file6"
    expect_failure dm_ufw_verify_smtp yes 2> "$log"
    grep -Fq '规则 [1] 在 IPv4 IN' "$log"
    grep -Fq '规则 [4] 在 IPv6 OUT' "$log"
    printf '### tuple ### allow udp 25 0.0.0.0/0 any 0.0.0.0/0 in\n%s\n### tuple ### allow any 25 0.0.0.0/0 any 0.0.0.0/0 in\n' "$blocked" > "$file"
    printf '%s\n' "$blocked6" > "$file6"
    dm_ufw_verify_smtp yes
    # 规则编号和行内容采用 ufw status numbered 的真实列格式。
    printf '[%2d] %-26s %-12s%s\n' 1 '1:1024/tcp' 'LIMIT IN' 'Anywhere' \
        2 SMTP 'ALLOW OUT' 'Anywhere' 3 'Anywhere/tcp (v6) on eth0' 'ALLOW IN' 'Anywhere/tcp (v6)' \
        4 '25/tcp' 'ALLOW FWD' 'Anywhere' 5 '25/tcp' 'DENY IN' 'Anywhere' 6 '25/tcp' 'DENY OUT' 'Anywhere (out)' \
        7 '25/tcp (v6)' 'DENY IN' 'Anywhere (v6)' 8 '25/tcp (v6)' 'DENY OUT' 'Anywhere (v6) (out)' > "$DM_ROOT/mock-ufw-numbered"
    expect_failure dm_ufw_verify_smtp yes 2> "$log"
    grep -Fq '规则 [1] 在 IPv4 IN' "$log"
    grep -Fq '规则 [2] 在 IPv4 OUT' "$log"
    grep -Fq '规则 [3] 在 IPv6 IN' "$log"
    if grep -Fq '规则 [4]' "$log"; then return 1; fi

    # 同名应用的多条元组在编号输出中合并。取已保存的端口，避免误报无关应用。
    printf '### tuple ### allow udp 25 0.0.0.0/0 any 0.0.0.0/0 Mail%%20Suite - in\n### tuple ### allow tcp 587 0.0.0.0/0 any 0.0.0.0/0 Mail%%20Suite - in\n%s\n' "$blocked" > "$file"
    printf '[%2d] %-26s %-12s%s\n' 1 'Mail Suite' 'ALLOW IN' 'Anywhere' \
        2 '25/tcp' 'DENY OUT' 'Anywhere (out)' 3 '25/tcp' 'DENY IN' 'Anywhere' \
        4 '25/tcp (v6)' 'DENY OUT' 'Anywhere (v6) (out)' 5 '25/tcp (v6)' 'DENY IN' 'Anywhere (v6)' > "$DM_ROOT/mock-ufw-numbered"
    dm_ufw_verify_smtp yes
    printf '### tuple ### allow udp 25 0.0.0.0/0 any 0.0.0.0/0 Mail%%20Suite - in\n### tuple ### allow tcp 25,587 0.0.0.0/0 any 0.0.0.0/0 Mail%%20Suite - in\n%s\n' "$blocked" > "$file"
    expect_failure dm_ufw_verify_smtp yes 2> "$log"
    grep -Fq '规则 [1] 在 IPv4 IN' "$log"
}

case_fail2ban_generations() {
    local pair file="$DM_ROOT/etc/fail2ban/fail2ban.d/99-debian-mgr-ipv6.local"
    install_firewall_fixture
    for pair in 11/bullseye 12/bookworm 13/trixie; do
        os_fixture "${pair%/*}" "${pair#*/}"
        dm_require_supported_debian
        dm_with_lock apply_fail2ban_fixture off
        if [[ ${pair%/*} == 11 ]]; then [[ ! -e $file ]] || return 1; else grep -qx 'allowipv6 = no' "$file" || return 1; fi
        [[ $(<"$DM_ROOT/etc/fail2ban/fail2ban.conf") == '# original fail2ban.conf' ]] || return 1
    done
    dm_with_lock apply_fail2ban_fixture on
    grep -qx 'allowipv6 = auto' "$file"
}

apply_fail2ban_fixture() {
    dm_tx_begin '测试 Fail2Ban 联动' && dm_fail2ban_sync_ipv6 "$1" && dm_tx_commit "$DM_TX_ID"
}

case_fail2ban_ssh_jail() {
    local jail="$DM_ROOT/etc/fail2ban/jail.d/99-debian-mgr-sshd.local"
    install_firewall_fixture
    SSH_CONNECTION='192.0.2.55 44444 192.0.2.20 2222' dm_fail2ban_install_and_configure 5 10 60
    grep -Fxq 'port = 2222' "$jail"
    grep -Fxq 'banaction = nftables-multiport' "$jail"
    grep -Fxq 'backend = systemd' "$jail"
    grep -Fq '127.0.0.1/8 ::1 192.0.2.55' "$jail"
    if grep -iq journalmatch "$jail"; then return 1; fi
}

case_swap_decimal_and_space() {
    [[ $(dm_swap_size_mib 08) == 8 && $(dm_swap_size_mib 001024) == 1024 ]]
    printf 'keep original swap\n' > "$DM_ROOT/swapfile"
    : > "$DM_ROOT/mock-low-space"
    expect_failure dm_swap_manage set 16
    [[ $(<"$DM_ROOT/swapfile") == 'keep original swap' && ! -d $DM_BACKUP_DIR ]]
}

case_swap_fallocate_fallback() {
    printf '# keep fstab\n' > "$DM_ROOT/etc/fstab"
    : > "$DM_ROOT/mock-swapon-once"
    dm_swap_manage set 08
    [[ $(stat -c '%s' "$DM_ROOT/swapfile") == 8388608 && -f $DM_ROOT/mock-swap-active ]]
    grep -Fq 'count=8' "$DM_ROOT/mock.log"
    grep -Fxq '/swapfile none swap sw 0 0' "$DM_ROOT/etc/fstab"
    dm_swap_manage delete
    [[ ! -e $DM_ROOT/swapfile && $(<"$DM_ROOT/etc/fstab") == '# keep fstab' ]]
}

case_swap_precommit_only() {
    local swap="$DM_ROOT/swapfile" fstab="$DM_ROOT/etc/fstab" id
    printf 'original swap\n' > "$swap"
    printf '# original fstab\n/swapfile none swap sw 0 0\n' > "$fstab"
    : > "$DM_ROOT/mock-swap-active"
    : > "$DM_ROOT/mock-fstab-fail-once"
    expect_failure dm_swap_manage set 8
    [[ $(<"$swap") == 'original swap' && $(<"$DM_TX_DIR/status") == rolled-back && -f $DM_ROOT/mock-swap-active ]]
    grep -Fxq '# original fstab' "$fstab"
    dm_swap_manage set 8
    id=$DM_TX_ID
    [[ -f $DM_TX_DIR/no-post-commit-rollback && ! -e $DM_ROOT/.debian-manager-swap-$id.previous ]]
    dm_tx_list | grep -Fq '仅支持提交前回滚'
    expect_failure dm_tx_rollback "$id" 2> "$DM_ROOT/operation.log"
    grep -Fq '不支持历史还原' "$DM_ROOT/operation.log"
    [[ $(stat -c '%s' "$swap") == 8388608 && $(<"$DM_TX_DIR/status") == committed ]]
}

case_tx_committed_state() {
    local original="$DM_ROOT/etc/hosts" link="$DM_ROOT/etc/link" missing="$DM_ROOT/etc/missing" id record log="$DM_ROOT/operation.log"
    ln -s -- hosts "$link"
    dm_acquire_lock
    dm_tx_begin '测试提交状态' "$original" "$link" "$missing"
    id=$DM_TX_ID
    printf 'changed by manager\n' > "$original"
    ln -sfn -- resolv.conf "$link"
    dm_tx_commit "$id"
    expect_failure dm_tx_commit "$id"
    record="$DM_TX_DIR/committed-state.tsv"
    if [[ $OSTYPE != msys* && $OSTYPE != cygwin* ]]; then [[ $(stat -c '%a' "$record") == 600 ]] || return 1; fi
    grep -Fq "$link"$'\tlink\tresolv.conf' "$record"
    grep -Fq "$missing"$'\tmissing\t-' "$record"
    grep -Eq $'\tfile\t[0-9a-f]{64}\t[0-7]+\t[0-9]+:[0-9]+\tno$' "$record"
    printf 'newer manual configuration\n' > "$original"
    ln -sfn -- hosts "$link"
    : > "$missing"
    expect_failure dm_tx_rollback "$id" 2> "$log"
    [[ $(<"$original") == 'newer manual configuration' && $(readlink -- "$link") == hosts && -f $missing ]]
    grep -Fq "$original" "$log"; grep -Fq "$link" "$log"; grep -Fq "$missing" "$log"
    printf 'changed by manager\n' > "$original"
    ln -sfn -- resolv.conf "$link"
    rm -- "$missing"
    chattr +i -- "$original"
    expect_failure dm_tx_rollback "$id" 2> "$log"
    grep -Fq "$original" "$log"
    chattr -i -- "$original"
    if [[ $OSTYPE != msys* && $OSTYPE != cygwin* ]]; then
        local mode
        mode=$(stat -c '%a' "$original")
        chmod 0600 -- "$original"
        if [[ $mode == 600 ]]; then chmod 0644 -- "$original"; fi
        expect_failure dm_tx_rollback "$id" 2> "$log"
        grep -Fq "$original" "$log"
        chmod -- "$mode" "$original"
        if (( EUID == 0 )); then
            local owner
            owner=$(stat -c '%u:%g' "$original")
            chown 65534:65534 -- "$original"
            expect_failure dm_tx_rollback "$id" 2> "$log"
            grep -Fq "$original" "$log"
            chown -- "$owner" "$original"
        fi
    fi
    dm_tx_rollback "$id"
    [[ $(<"$original") == '::1 localhost' && $(readlink -- "$link") == hosts ]]
    dm_release_lock
}

case_tx_aba_commit_order() {
    local first second third target content log="$DM_ROOT/operation.log" record
    target=$(dm_apt_force_file)
    dm_apt_set_force_ipv4 on
    first=$DM_TX_ID content=$(<"$target")
    dm_apt_set_force_ipv4 off
    second=$DM_TX_ID
    dm_apt_set_force_ipv4 on
    third=$DM_TX_ID
    [[ $(<"$target") == "$content" && $(<"$DM_STATE_DIR/commit-seq") == 3 ]]
    [[ $(<"$DM_BACKUP_DIR/$first/commit-seq") == 1 && $(<"$DM_BACKUP_DIR/$second/commit-seq") == 2 && $(<"$DM_BACKUP_DIR/$third/commit-seq") == 3 ]]
    if [[ $OSTYPE != msys* && $OSTYPE != cygwin* ]]; then
        for record in "$DM_STATE_DIR/commit-seq" "$DM_BACKUP_DIR/"*/commit-seq; do
            [[ $(stat -c '%a' "$record") == 600 ]] || return 1
        done
    fi
    expect_failure dm_tx_rollback "$first" 2> "$log"
    grep -Fq "$target" "$log"
    grep -Fq '请先按提交倒序回滚' "$log"
    [[ $(<"$target") == "$content" && $(<"$DM_BACKUP_DIR/$third/status") == committed ]]
    dm_tx_rollback "$third"
    [[ ! -e $target ]]
    expect_failure dm_tx_rollback "$first" 2> "$log"
    grep -Fq "$second" "$log"
    dm_tx_rollback "$second"
    [[ $(<"$target") == "$content" ]]
    dm_tx_rollback "$first"
    [[ ! -e $target && $(<"$DM_STATE_DIR/commit-seq") == 3 ]]
}

case_tx_immutable_restore_failure() {
    local file="$DM_ROOT/etc/hosts" id
    dm_acquire_lock
    dm_tx_begin '测试不可变文件回滚' "$file"
    id=$DM_TX_ID
    printf 'temporarily changed\n' > "$file"
    chattr +i -- "$file"
    printf '%s\n' "$file" > "$DM_ROOT/mock-mv-failure"
    expect_failure dm_tx_rollback "$id"
    [[ $(<"$file") == 'temporarily changed' && $(<"$DM_TX_DIR/status") == rollback-failed ]]
    dm_file_immutable "$file"
    grep -Fq "chattr -i -- $file" "$DM_ROOT/mock.log"
    [[ $(grep -Fxc "chattr +i -- $file" "$DM_ROOT/mock.log") == 2 ]]
    rm -- "$DM_ROOT/mock-mv-failure"
    dm_tx_rollback "$id"
    [[ $(<"$file") == '::1 localhost' && $(<"$DM_TX_DIR/status") == rolled-back ]]
    dm_release_lock
}

case_tx_independent_runner() {
    local file="$DM_ROOT/etc/hosts" units="$DM_ROOT/etc/systemd/system" phase id boot enable runner
    for phase in pending committed boot; do
        dm_acquire_lock || return 1
        dm_tx_begin '测试独立恢复' "$file" || return 1
        id=$DM_TX_ID runner="$DM_TX_DIR/rollback.sh" boot="$units/dm-rollback-boot-$DM_TX_ID.service"
        enable="$units/multi-user.target.wants/${boot##*/}"
        dm_tx_add_callback hostname "runtime-restored-$phase" && dm_arm_rollback_timer "$id" 90 || return 1
        grep -Fxq "ConditionPathExists=$DM_TX_DIR/status" "$boot" || return 1
        grep -Fxq "ExecStart=/bin/bash --noprofile --norc \"$runner\" --boot" "$boot" || return 1
        grep -Fq 'Before=network-pre.target ssh.service ssh.socket' "$boot" || return 1
        [[ -L $enable && $(readlink -- "$enable") == "../${boot##*/}" ]] || return 1
        printf 'temporary %s\n' "$phase" > "$file"
        if [[ $phase == committed ]]; then
            dm_tx_commit "$id" || return 1
            [[ ! -e $boot && ! -L $enable && ! -e $DM_TX_DIR/timer ]] || return 1
        fi
        dm_release_lock
        if [[ $phase == boot ]]; then
            "$BASH" --noprofile --norc "$runner" --boot || return 1
            [[ $(<"$file") == 'temporary committed' && $(<"$DM_TX_DIR/status") == rolled-back ]] || return 1
        else
            "$BASH" --noprofile --norc "$runner" || return 1
            if [[ $phase == pending ]]; then
                [[ $(<"$file") == '::1 localhost' && $(<"$DM_TX_DIR/status") == rolled-back ]] || return 1
            else
                [[ $(<"$file") == 'temporary committed' && $(<"$DM_TX_DIR/status") == committed ]] || return 1
            fi
        fi
        [[ $(<"$DM_ROOT/mock-hostname") == runtime-restored-pending && ! -e $boot && ! -L $enable ]] || return 1
    done
}

case_hostname_timezone() {
    printf '127.0.1.1 old-host keep-alias # work\n::1 localhost\n' > "$DM_ROOT/etc/hosts"
    dm_hostname_configure debian13-test
    grep -Fxq $'127.0.1.1\tdebian13-test keep-alias # work' "$DM_ROOT/etc/hosts"
    mkdir -p -- "$DM_ROOT/usr/share/zoneinfo"
    printf 'TZif mock\n' > "$DM_ROOT/usr/share/zoneinfo/UTC"
    dm_timezone_and_ntp UTC
    [[ $(<"$DM_ROOT/mock-timezone") == UTC ]]
    dm_timezone_and_ntp ntp
    dm_timezone_and_ntp ntp
    [[ $(grep -Fc 'systemctl enable --now systemd-timesyncd.service' "$DM_ROOT/mock.log") == 1 ]]
}

case_cli_routes() {
    local output file="$DM_ROOT/etc/resolv.conf" menu="$DM_ROOT/menu.log" id
    output=$("$BASH" --noprofile --norc "$bundle" --version)
    [[ $output == 2.0.0 ]]
    output=$("$BASH" --noprofile --norc "$bundle" --help)
    [[ $output == *'ipv6 confirm'* && $output == *'rollback list'* && $output == *'dns status'* && $output == *'dns force-tcp on|off'* ]]
    expect_failure "$BASH" "$bundle" </dev/null
    expect_failure "$BASH" "$bundle" bbr status extra
    "$BASH" "$bundle" rollback list
    "$BASH" "$bundle" ipv6 status
    dm_main apt force-ipv4 on
    [[ -e $(dm_apt_force_file) ]]
    dm_main apt force-ipv4 off
    [[ ! -e $(dm_apt_force_file) ]]
    output=$("$BASH" "$bundle" dns status)
    [[ $output == *静态* && $output == *'192.0.2.53, 2001:db8::53'* && $output == *"$file"* && $output == *默认* && $output == *未锁定* ]]
    (dm_require_root() { return 1; }; dm_main dns status)
    expect_failure "$BASH" "$bundle" dns status extra
    expect_failure "$BASH" "$bundle" dns force-tcp
    expect_failure "$BASH" "$bundle" dns force-tcp invalid
    expect_failure "$BASH" "$bundle" dns force-tcp on extra
    dm_main dns force-tcp on
    output=$("$BASH" "$bundle" dns status)
    [[ $output == *开启* ]]
    output=$(dm_menu_status)
    [[ $output == *'192.0.2.53, 2001:db8::53'*'强制 TCP'* ]]
    dm_main dns force-tcp off
    if grep -Fxq 'options use-vc' "$file"; then return 1; fi

    dm_with_lock dm_tx_begin '普通待确认事务'
    id=$DM_TX_ID
    DM_UI_TTY=yes dm_ipv6_menu > "$menu" 2>&1 <<< 0
    grep -Fq '[5]  开启 DNS 强制 TCP 解析' "$menu"
    grep -Fq '[0-5，默认 0]' "$menu"
    if grep -Fq '[6]' "$menu"; then return 1; fi
    dm_with_lock dm_tx_discard "$id"
    DM_UI_TTY=yes dm_ipv6_menu > "$menu" 2>&1 <<< $'5\nn\n0'
    grep -Fq '当前文件未锁定' "$menu"
    grep -Fq '仅对遵循 resolv.conf 的系统解析生效' "$menu"
    if grep -Fxq 'options use-vc' "$file"; then return 1; fi
    DM_UI_TTY=yes dm_ipv6_menu > "$menu" 2>&1 <<< $'5'
    if grep -Fxq 'options use-vc' "$file"; then return 1; fi
    DM_UI_TTY=yes dm_ipv6_menu > "$menu" 2>&1 <<< $'5\ny\n0'
    grep -Fxq 'options use-vc' "$file"
    grep -Fq '[5]  关闭 DNS 强制 TCP 解析' "$menu"
    grep -Fq '强制 TCP：开启' "$menu"
    DM_UI_TTY=yes dm_ipv6_menu > "$menu" 2>&1 <<< $'5\ny\n0'
    if grep -Fxq 'options use-vc' "$file"; then return 1; fi
    printf 'nameserver 127.0.0.53\n' > "$file"
    DM_UI_TTY=yes dm_ipv6_menu > "$menu" 2>&1 <<< $'5\n0'
    grep -Fq '[5]  DNS 强制 TCP 解析' "$menu"
    grep -Fq '强制 TCP：不适用' "$menu"
    grep -Fq '服务未运行' "$menu"
    printf 'nameserver 192.0.2.53\n' > "$file"

    dm_with_lock dm_tx_begin 'IPv6 待确认事务'
    id=$DM_TX_ID
    printf 'on\n' > "$DM_TX_DIR/ipv6-ready"
    DM_UI_TTY=yes dm_ipv6_menu > "$menu" 2>&1 <<< $'6\n'"$id"$'\n0'
    grep -Fq '[6]  确认已应用的切换' "$menu"
    grep -Fq '[0-6，默认 0]' "$menu"
    [[ $(<"$(dm_tx_dir "$id")/status") == committed ]]
}

case_source_no_effects() {
    "$BASH" --noprofile --norc -c '
        set -euo pipefail
        before_options=$(set +o)
        before_exports=$(export -p)
        before=$(ls -aR "$DM_ROOT")
        source "$1"
        [[ ! -v DM_VERSION && $(set +o) == "$before_options" && $(export -p) == "$before_exports" && $(ls -aR "$DM_ROOT") == "$before" ]]
        declare -F dm_main >/dev/null
    ' bash "$bundle"
}

if [[ ${1:-} == --case ]]; then
    [[ $# == 3 && $3 =~ ^case_[a-z0-9_]+$ ]] || exit 1
    active_case=$3
    trap 'printf "用例 %s 在第 %s 行失败：%s\n" "$active_case" "$LINENO" "$BASH_COMMAND" >&2' ERR
    setup_case "$2" "$3"
    "$3"
    exit
fi

[[ -f $bundle ]] || { printf '未找到构建产物，请先运行 build.sh。\n' >&2; exit 1; }
test_work=$(mktemp -d -- "$test_dir/.dm-test.XXXXXXXX")
cleanup_test_work() {
    if [[ -f $test_work/.dm-test-run && $test_work == "$test_dir/.dm-test."* ]]; then
        chmod -R u+rwx -- "$test_work" 2>/dev/null || :
        rm -rf -- "$test_work"
    fi
}
: > "$test_work/.dm-test-run"
trap cleanup_test_work EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -- "$test_work/bin"
write_mock_commands "$test_work/bin"

export DM_TEST_REAL_FLOCK
test_cases=(case_os_supported case_os_rejected case_apt_bullseye case_apt_deb822 case_apt_rollback case_apt_https_without_ca
    case_ipv6_full_toggle case_ipv6_no_firewall case_ipv6_ssh_and_single_stack case_ipv6_sudo_without_ssh_environment case_ipv6_residual_firewall
    case_ipv6_ifupdown_dhcp6_lifecycle case_ipv6_ifup_daemon_lock_fd case_dns_immutable_replace_failure case_ipv6_network_warnings case_ipv6_linked_rollback case_ipv6_apt_conflict_paths case_gai_table
    case_dns_force_tcp_static case_dns_force_tcp_lock_and_rollback case_dns_force_tcp_unsupported case_dns_query_and_tcp_probe
    case_bbr_unique_noop case_bbr_duplicate_conflict case_bbr_debian13_migrate case_bbr_readonly_conflict case_bbr_sysctl_masks_and_comments case_bbr_runtime_rollback
    case_ssh_cleanup_and_confirm case_ssh_rotation case_ssh_password_switch case_ssh_password_after_rotation case_ssh_include_cycle case_ssh_port_service
    case_ssh_port_socket case_ssh_port_explicit_address case_ssh_port_fail2ban_sync case_ssh_port_external_fail2ban case_ssh_port_ufw_shadowed
    case_ufw_incremental case_ufw_ssh_shadowed_before_enable case_ufw_smtp_allow_order
    case_fail2ban_generations case_fail2ban_ssh_jail case_swap_decimal_and_space case_swap_fallocate_fallback case_swap_precommit_only
    case_tx_committed_state case_tx_aba_commit_order case_tx_immutable_restore_failure case_tx_independent_runner case_hostname_timezone case_cli_routes case_source_no_effects)

pass=0 failed=0
for test_name in "${test_cases[@]}"; do
    if "$BASH" --noprofile --norc "$test_script" --case "$test_work" "$test_name" > "$test_work/$test_name.log" 2>&1; then
        printf 'PASS %s\n' "${test_name#case_}"
        pass=$((pass+1))
    else
        printf 'FAIL %s\n' "${test_name#case_}"
        cat -- "$test_work/$test_name.log"
        failed=$((failed+1))
    fi
done
printf '回归汇总 PASS=%d FAIL=%d\n' "$pass" "$failed"
(( failed == 0 ))
