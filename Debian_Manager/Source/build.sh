#!/usr/bin/env bash
# 仅用 Bash 生成并检查 Debian Manager 单文件产物。
set -Eeuo pipefail

source_dir=${BASH_SOURCE[0]%/*}
if [[ $source_dir == "${BASH_SOURCE[0]}" ]]; then source_dir=.; fi
source_dir=$(cd -- "$source_dir" && pwd -P)
output="${source_dir%/*}/Debian_Manager.sh"
modules=(00_core 10_status 20_apt_pkg 30_ipv6_net 40_ssh 50_security 60_system 70_init_menu)

core=$(<"$source_dir/lib/00_core.sh")
if [[ ! $core =~ $'\n'[[:blank:]]*DM_VERSION=([0-9]+\.[0-9]+\.[0-9]+)$'\n' ]]; then
    printf '无法读取核心模块版本号。\n' >&2
    exit 1
fi
version=${BASH_REMATCH[1]}
printf -v bundle '%s\n' '#!/usr/bin/env bash' "# Debian Manager $version · Debian 11 / 12 / 13" \
    '# 从 Source/lib 构建。修改源码后请重新生成。' \
    'if [[ ${BASH_SOURCE[0]} == "$0" ]]; then set -Eeuo pipefail; fi'

for module in "${modules[@]}"; do
    file="$source_dir/lib/$module.sh"
    text=$(<"$file")
    if [[ -z $text || $text == $'\xEF\xBB\xBF'* || $text == *$'\r'* ]]; then
        printf '模块必须采用纯 LF、无 BOM 的非空源码：%s\n' "$file" >&2
        exit 1
    fi
    printf -v bundle '%s\n# 模块 %s\n%s\n' "$bundle" "$module" "$text"
done

"$BASH" -n <<< "$bundle"
if [[ -L $output || ( -e $output && ! -f $output ) ]]; then
    printf '产物路径不是常规文件：%s\n' "$output" >&2
    exit 1
fi
printf '%s' "$bundle" > "$output"
"$BASH" -n "$output"
printf '已构建并通过 Bash 语法与 LF 检查：%s\n' "$output"
