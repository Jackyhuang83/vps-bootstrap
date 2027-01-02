#!/usr/bin/env bash
# MODULE: OFFICIAL_HYSTERIA2_V1
# Hysteria 2 isolated server. Source only; never starts or changes a service at import.
# Requires ss2022.sh helpers and Debian/Ubuntu with systemd.

hy2_managed() {
    [[ -f "$HY2_MANAGED_MARKER" ]]
}

hy2_ownership() {
    hy2_managed && return 0
    if [[ -e "$HY2_BIN" || -e "$HY2_CONF" || -e "$HY2_SERVICE" ]]; then
        echo "[错误] 已有非 vps-bootstrap 管理的 HY2 二进制、配置或服务；拒绝覆盖。"
        return 1
    fi
}

hy2_validate_domain() {
    local domain="$1" tld label
    local -a labels=()
    [[ ${#domain} -le 253 && "$domain" == *.* ]] || return 1
    [[ "$domain" =~ ^[A-Za-z0-9.-]+$ ]] || return 1
    tld="${domain##*.}"
    [[ "$tld" =~ ^[A-Za-z]{2,63}$ ]] || return 1
    IFS=. read -r -a labels <<< "$domain"
    for label in "${labels[@]}"; do
        [[ ${#label} -le 63 && "$label" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]] || return 1
    done
    return 0
}

hy2_prompt_network() {
    local select=""
    echo "HY2 监听地址族（仅改变 HY2，不修改全局 IPv6 / DNS / Keepalive）："
    echo "  1. IPv4    2. IPv6-only    3. 双栈"
    while true; do
        read -rp "请选择 [1-3，默认 3]: " select || return 1
        select=${select:-3}
        case "$select" in
            1) HY2_NETWORK=ipv4; return 0 ;;
            2) HY2_NETWORK=ipv6; return 0 ;;
            3) HY2_NETWORK=dual; return 0 ;;
            *) echo "[错误] 请选择 1-3。" ;;
        esac
    done
}

hy2_listen() {
    local mode="$1" port="$2"
    validate_port_number "$port" || return 1
    case "$mode" in
        ipv4) printf '0.0.0.0:%s' "$port" ;;
        ipv6) printf '[::]:%s' "$port" ;;
        dual) printf ':%s' "$port" ;;
        *) return 1 ;;
    esac
}

hy2_current_port() {
    [[ -f "$HY2_CONF" ]] || return 1
    jq -er '.listen | capture(":(?<port>[0-9]+)$").port' "$HY2_CONF" 2>/dev/null
}

hy2_port_free() {
    local port="$1" previous=""
    validate_port_number "$port" || return 1
    previous=$(hy2_current_port 2>/dev/null || true)
    # Existing HY2 may be listening on its own port; do not reject a safe update.
    [[ "$port" == "$previous" && -n "$previous" ]] && return 0
    command -v ss >/dev/null 2>&1 || { echo "[错误] 缺少 ss，不能检查 UDP 端口。"; return 1; }
    local sockets
    sockets=$(ss -H -lun) || { echo "[错误] UDP 监听端口检查失败。"; return 1; }
    if awk -v p="$port" '{a=$4; sub(/^.*:/,"",a); if(a==p) found=1} END{exit !found}' <<< "$sockets"; then
        echo "[错误] UDP 端口 $port 已被占用（HY2 独立 UDP 监听）。"
        return 1
    fi
    return 0
}

# A nonempty domain selects the existing ACME path. Local TLS uses only
# this project's dedicated directory. Never silently replace a pinned key.
hy2_tls_dir() {
    local file="${1:-$HY2_CONF}"
    if [[ ! -e "$file" ]]; then printf '%s' "$HY2_CONF_DIR/pinned"; return; fi
    jq -er --arg base "$HY2_CONF_DIR" '
        select(.acme == null) | .tls as $tls |
        ($base+"/pinned", $base+"/pinned-alt") |
        select($tls.cert == (. + "/server.crt") and $tls.key == (. + "/server.key"))' "$file"
}

hy2_tls_owned() {
    local dir="$1"
    [[ ( "$dir" == "$HY2_CONF_DIR/pinned" || "$dir" == "$HY2_CONF_DIR/pinned-alt" ) &&
       ! -L "$HY2_CONF_DIR" && -d "$dir" && ! -L "$dir" && -f "$dir/.managed" && ! -L "$dir/.managed" ]]
}

hy2_pin() {
    local dir="${1:-}" fp cert_pub key_pub
    [[ -n "$dir" ]] || dir=$(hy2_tls_dir) || return 1
    hy2_tls_owned "$dir" || return 1
    [[ -f "$dir/server.crt" && ! -L "$dir/server.crt" &&
       -f "$dir/server.key" && ! -L "$dir/server.key" ]] || return 1
    openssl x509 -in "$dir/server.crt" -checkend 0 -noout >/dev/null 2>&1 || return 1
    cert_pub=$(openssl x509 -in "$dir/server.crt" -pubkey -noout 2>/dev/null) || return 1
    key_pub=$(openssl pkey -in "$dir/server.key" -passin pass: -pubout 2>/dev/null) || return 1
    [[ -n "$cert_pub" && "$key_pub" == "$cert_pub" ]] || return 1
    fp=$(openssl x509 -in "$dir/server.crt" -noout -fingerprint -sha256 2>/dev/null) || return 1
    fp=${fp#*=}
    fp=${fp//:/}
    [[ "$fp" =~ ^[0-9a-fA-F]{64}$ ]] || return 1
    printf '%s' "${fp,,}"
}

# Use UTC calendar years rather than a fixed 3650 days. GNU date normalises
# Feb 29 to Mar 1 when the tenth year has no Feb 29, so clamp to Feb 28.
hy2_valid_seconds() {
    local day="$1" end start target
    end=$(date -u -d "$day +10 years" +%F) || return 1
    if [[ "$day" == *-02-29 && "$end" == *-03-01 ]]; then end="${end%%-*}-02-28"; fi
    start=$(date -u -d "$day" +%s) && target=$(date -u -d "$end" +%s) || return 1
    printf '%s' "$((target - start))"
}

hy2_remove_slot() {
    local dir="$1"
    hy2_tls_owned "$dir" || return 1
    rm -f -- "$dir/server.crt" "$dir/server.key" "$dir/.managed" && rmdir "$dir"
}

hy2_new_tls() (
    umask 077
    local dir="${2:-$HY2_CONF_DIR/pinned}" tmp duration
    hy2_managed && [[ -d "$HY2_CONF_DIR" && ! -L "$HY2_CONF_DIR" &&
        ( "$dir" == "$HY2_CONF_DIR/pinned" || "$dir" == "$HY2_CONF_DIR/pinned-alt" ) &&
        ! -L "$dir" ]] || return 1
    if [[ -e "$dir" ]]; then
        [[ "${3:-}" == replace-standby ]] && hy2_tls_owned "$dir" || return 1
    fi
    duration=$(hy2_valid_seconds "$(date -u +%F)") || return 1
    tmp=$(mktemp -d "$HY2_CONF_DIR/.hy2-cert.XXXXXX") || return 1
    trap 'rm -rf -- "$tmp"' EXIT
    "$HY2_BIN" cert --host "$1" --cert "$tmp/server.crt" --key "$tmp/server.key" \
        --valid-for "${duration}s" --disable-update-check >/dev/null 2>&1 || return 1
    openssl x509 -in "$tmp/server.crt" -noout -checkend "$((duration - 300))" >/dev/null 2>&1 || return 1
    touch "$tmp/.managed" &&
        chgrp "$HY2_GROUP" "$tmp" "$tmp/server.crt" "$tmp/server.key" &&
        chmod 640 "$tmp/server.crt" "$tmp/server.key" &&
        chmod 750 "$tmp" || return 1
    if [[ -e "$dir" ]]; then
        [[ "${3:-}" == replace-standby ]] || return 1
        local active
        active=$(hy2_tls_dir) && [[ "$dir" != "$active" ]] && hy2_remove_slot "$dir" || return 1
    fi
    mv -T "$tmp" "$dir"
)

hy2_remove_tls() {
    local dir
    for dir in "$HY2_CONF_DIR/pinned" "$HY2_CONF_DIR/pinned-alt"; do
        hy2_remove_slot "$dir" || true
    done
}

hy2_config_domain() {
    if hy2_tls_dir "$1" >/dev/null; then
        printf '%s' ""
    else
        jq -er 'select(.acme.type == "http" and .tls == null) |
            .acme.domains[0] | select(type == "string" and length > 0)' "$1"
    fi
}

hy2_candidate() {
    local dest="$1" network="$2" port="$3" domain="$4" password="$5" listen="" acme_host="" tls_dir=""
    if [[ -n "$domain" ]]; then
        hy2_validate_domain "$domain" || return 1
    else
        tls_dir=$(hy2_tls_dir) || return 1
        hy2_pin "$tls_dir" >/dev/null || { echo "[错误] 无法验证自签证书与私钥，保留原配置。"; return 1; }
    fi
    [[ "$password" =~ ^[A-Za-z0-9_-]{32,128}$ ]] || return 1
    listen=$(hy2_listen "$network" "$port") || return 1
    [[ "$network" != ipv6 ]] || acme_host="::"
    jq -R --arg listen "$listen" --arg domain "$domain" \
        --arg dir "$HY2_CONF_DIR" --arg tls "$tls_dir" --arg acme_host "$acme_host" \
        '{listen:$listen, auth:{type:"password",password:.}} +
         (if $domain == "" then
            {tls:{cert:($tls+"/server.crt"),key:($tls+"/server.key")}}
          else
            {acme:({domains:[$domain],type:"http",dir:($dir+"/acme")} +
              (if $acme_host == "" then {} else {listenHost:$acme_host} end)),
             masquerade:{type:"proxy",proxy:{url:"https://www.wikipedia.org/",rewriteHost:true}}}
          end)' <<<"$password" > "$dest" || return 1
    chmod 600 "$dest"
}

hy2_install_binary() {
    local arch expected path temp file actual url
    [[ "$PLATFORM_INIT" == systemd ]] && ! platform_is_alpine || {
        echo "[提示] HY2 第一阶段仅支持 Debian/Ubuntu + systemd。"
        return 1
    }
    hy2_ownership || return 1
    for path in curl jq sha256sum openssl; do
        command -v "$path" >/dev/null 2>&1 || {
            echo "[错误] 缺少 $path，请先安装基础依赖。"
            return 1
        }
    done
    case "$(uname -m)" in
        x86_64|amd64) arch=amd64; expected="$HY2_SHA256_AMD64" ;;
        aarch64|arm64) arch=arm64; expected="$HY2_SHA256_ARM64" ;;
        *) echo "[错误] HY2 仅支持 x86_64/arm64。"; return 1 ;;
    esac
    if [[ -x "$HY2_BIN" ]] && hy2_managed; then
        echo "HY2 官方核心已安装，保留现有二进制。"
        return 0
    fi
    temp=$(mktemp -d /tmp/ss2022-hy2.XXXXXX) || return 1
    file="$temp/hysteria"
    url="https://github.com/HyNetworks/hysteria/releases/download/app/v$HY2_VERSION/hysteria-linux-$arch"
    echo ">> 下载 Hysteria 官方 v$HY2_VERSION（固定 SHA256）..."
    if ! curl -4 -fL --retry 2 --connect-timeout 15 --max-time 140 -o "$file" "$url"; then
        rm -f "$file"
        if ! curl -6 -fL --retry 2 --connect-timeout 15 --max-time 140 -o "$file" "$url"; then
            rm -rf "$temp"
            echo "[错误] 官方 Hysteria 二进制下载失败。"
            return 1
        fi
    fi
    actual=$(sha256sum "$file" | awk '{print $1}')
    if [[ "$actual" != "$expected" ]]; then
        rm -rf "$temp"
        echo "[错误] Hysteria 官方 SHA256 不匹配，停止安装。"
        return 1
    fi
    chmod 755 "$file"
    if ! "$file" version >/dev/null 2>&1; then
        rm -rf "$temp"
        echo "[错误] HY2 官方二进制运行时检查失败。"
        return 1
    fi
    install -d -m 755 "$(dirname "$HY2_BIN")" || { rm -rf "$temp"; return 1; }
    install -m 755 "$file" "$HY2_BIN" || { rm -rf "$temp"; return 1; }
    touch "$HY2_MANAGED_MARKER" || { rm -rf "$temp"; return 1; }
    chmod 600 "$HY2_MANAGED_MARKER"
    rm -rf "$temp"
    echo "✔ 官方 HY2 核心安装成功；未操作任何旧协议。"
}

hy2_service_install() {
    [[ "$PLATFORM_INIT" == systemd ]] || return 1
    hy2_ownership || return 1
    ensure_managed_system_user "$HY2_USER" "$HY2_GROUP" \
        "$HY2_USER_MARKER" "$HY2_GROUP_MARKER" || return 1
    ensure_project_config_dir "$HY2_CONF_DIR" "$HY2_GROUP" "$HY2_DIR_MARKER" || return 1
    install -d -o "$HY2_USER" -g "$HY2_GROUP" -m 700 "$HY2_CONF_DIR/acme" || return 1
    cat > "$HY2_SERVICE" <<'SERVICE'
[Unit]
Description=vps-bootstrap official Hysteria 2 isolated QUIC/UDP
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=ss2022-hy2
Group=ss2022-hy2
ExecStart=/usr/local/lib/ss2022/hysteria server -c /etc/ss2022-hy2/config.json
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576
UMask=0077
NoNewPrivileges=true
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
PrivateTmp=true
ProtectHome=true
ProtectSystem=strict
ReadWritePaths=/etc/ss2022-hy2/acme
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX

[Install]
WantedBy=multi-user.target
SERVICE
    service_daemon_reload || return 1
}

hy2_apply() {
    local new="$1" backup="" existed=0
    hy2_managed || { echo "[错误] HY2 未由本工具箱管理。"; return 1; }
    local domain
    domain=$(hy2_config_domain "$new") || return 1
    if [[ -z "$domain" ]]; then
        local tls_dir
        tls_dir=$(hy2_tls_dir "$new") && hy2_pin "$tls_dir" >/dev/null || return 1
    fi
    jq -e '.listen and .auth.type=="password" and .auth.password' "$new" >/dev/null || return 1
    chown root:"$HY2_GROUP" "$new" && chmod 640 "$new" || return 1
    if [[ -f "$HY2_CONF" ]]; then
        existed=1
        backup=$(mktemp "$HY2_CONF_DIR/.ss2022-rollback.XXXXXX") || return 1
        cp -a "$HY2_CONF" "$backup" || { rm -f "$backup"; return 1; }
    fi
    mv -f "$new" "$HY2_CONF" || { rm -f "$backup"; return 1; }
    if service_enable "$HY2_SERVICE_NAME" && service_restart "$HY2_SERVICE_NAME"; then
        sleep 3
        if service_is_active "$HY2_SERVICE_NAME"; then
            rm -f "$backup"
            return 0
        fi
    fi
    echo "[错误] HY2 服务启动失败，正在恢复原配置。"
    if [[ "$existed" == 1 && -f "$backup" ]]; then
        if ! mv -f "$backup" "$HY2_CONF" || ! service_restart "$HY2_SERVICE_NAME" >/dev/null 2>&1; then
            echo "HY2_ROLLBACK=FAILED"
            return 1
        fi
        echo "HY2_ROLLBACK=RESTORED"
    else
        rm -f "$HY2_CONF"
        service_disable_now "$HY2_SERVICE_NAME"
    fi
    rm -f "$backup"
    echo "HY2_APPLY=FAILED"
    return 1
}

hy2_details() {
    local host="$1" port="$2" domain="$3" password="$4" name="$5" uri_host auth_enc domain_enc name_enc
    uri_host=$(format_host_for_uri "$host")
    local surge query pin
    validate_node_name "$name" && validate_port_number "$port" && hy2_valid_host "$host" || return 1
    if [[ -n "$domain" ]]; then
        hy2_validate_domain "$domain" || return 1
        domain_enc=$(urlencode "$domain")
        surge="sni=$domain"
        query="sni=$domain_enc"
    else
        pin=$(hy2_pin) || { echo "[错误] 证书过期、缺失或密钥不匹配，拒绝导出。"; return 1; }
        surge="server-cert-fingerprint-sha256=$pin"
        query="insecure=1&pinSHA256=$pin"
    fi
    auth_enc=$(jq -Rr '@uri' <<<"$password") || return 1
    name_enc=$(urlencode "$name")
    echo "════════════ Hysteria 2 (QUIC / UDP) ════════════"
    echo "节点名称 (name): $name"
    echo "协议 (protocol): hysteria2"
    echo "地址 (address): $host"
    echo "端口 (port): $port"
    echo "传输协议 (network): QUIC / UDP"
    if [[ -n "$domain" ]]; then
        echo "TLS 证书域名 (sni): $domain（证书必须由受信任 CA 签发）"
    else
        echo "自签证书 SHA-256: $pin"
        openssl x509 -in "$(hy2_tls_dir)/server.crt" -enddate -noout
    fi
    echo "认证密码 (password): $password"
    echo ""
    echo "【Surge iOS 5.8+ / Mac 5.4+】"
    echo "$name = hysteria2, $host, $port, password=$password, $surge"
    echo ""
    if [[ -z "$domain" ]]; then
        echo "【仅限支持 pinSHA256 的 HY2 客户端，导入后必须核对指纹】"
        echo "[注意] 若客户端丢弃指纹，仅保留 insecure=1，请勿使用。"
    else
        echo "【HY2 URI / 通用导入】"
        echo "[注意] ACME HTTP-01 需要 TCP/80 入站。"
    fi
    echo "hysteria2://$auth_enc@$uri_host:$port?$query#$name_enc"
    echo "[注意] 放行公网 UDP/$port，NAT 请核对面板映射。"
    echo "[注意] 仅显示配置不代表证书签发成功或公网可连。"
}

view_hy2_config() {
    local port password domain host name public
    [[ -t 1 ]] || { echo "[提示] 请在本机交互终端查看节点。"; return 1; }
    [[ -f "$HY2_CONF" ]] && hy2_managed || { echo "HY2 未部署。"; return 0; }
    port=$(hy2_current_port) || return 1
    password=$(jq -r '.auth.password' "$HY2_CONF")
    domain=$(hy2_config_domain "$HY2_CONF") || return 1
    host=$(get_mode_state_field hy2 host 2>/dev/null || true)
    host=${host:-$domain}
    name=$(get_node_name hy2)
    public=$(get_mode_state_field hy2 public_port 2>/dev/null || true)
    hy2_details "$host" "${public:-$port}" "$domain" "$password" "$name"
}

hy2_prompt_domain() {
    local domain=""
    while true; do
        read -rp "TLS 证书域名（A/AAAA 需指向本 VPS，不可填 IP）: " domain || return 1
        if hy2_validate_domain "$domain"; then
            HY2_DOMAIN="$domain"
            return 0
        fi
        echo "[错误] 请输入格式正确的域名。"
    done
}

hy2_valid_host() {
    hy2_validate_domain "$1" && return 0
    # Numeric literals only. Use glibc's local parser with no DNS lookup.
    [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ||
        ( "$1" == *:* && "$1" =~ ^[0-9a-fA-F:.]+$ ) ]] || return 1
    getent -s files ahosts "$1" >/dev/null 2>&1
}

hy2_prompt_host() {
    local default="$1" entered=""
    while true; do
        read -rp "客户端入口 IP 或主机名（NAT 填面板公网地址）[${default:-必填}]: " entered || return 1
        entered=${entered:-$default}
        if [[ "$entered" == \[*\] ]]; then entered=${entered:1:-1}; fi
        if hy2_valid_host "$entered"; then
            HY2_HOST="$entered"
            return 0
        fi
        echo "[错误] 请输入单独的 IP 或主机名，不带端口。"
    done
}

hy2_prompt_public_port() {
    local port
    while true; do
        read -rp "公网 UDP 端口（NAT 外部端口，同端口直接回车）[$1]: " port || return 1
        port=${port:-$1}
        if [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && validate_port_number "$port"; then
            HY2_PUBLIC_PORT="$port"
            return 0
        fi
        echo "[错误] 请输入 1-65535。"
    done
}

hy2_prompt_tls() {
    local mode
    echo " 1. 10 年自签证书 + SHA-256 指纹（默认，无需域名，适合 NAT）"
    echo " 2. 正式域名 + ACME HTTP-01（需公网 TCP/80）"
    read -rp "TLS 证书模式 [1/2，默认 1]: " mode || return 1
    case "${mode:-1}" in
        1) HY2_DOMAIN="" ;;
        2) hy2_prompt_domain ;;
        *) echo "[错误] 无效的证书模式。"; return 1 ;;
    esac
}

hy2_prompt_port() {
    local default="$1" port=""
    while true; do
        read -rp "HY2 本机 UDP 监听端口（无重映射时填分配端口）[默认: $default]: " port || return 1
        port=${port:-$default}
        [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] && validate_port_number "$port" || { echo "[错误] 无效端口。"; continue; }
        hy2_port_free "$port" && { HY2_PORT="$port"; return 0; }
    done
}

hy2_save_endpoint() {
    local state
    state=$(jq -n --arg host "$1" --arg network "$2" --arg name "$3" --arg public "$4" \
        '{host:$host,network:$network,name:$name,public_port:$public}') || return 1
    save_mode_state hy2 "$state" || {
        echo "[错误] 入口信息保存失败，请从更新菜单 5 重新保存后再导出。"
        return 1
    }
}

# Show secrets only on the operator's terminal, never in unattended logs.
hy2_offer_export() {
    local answer
    [[ -t 0 && -t 1 ]] || return 0
    read -rp "在本机显示含密码的 Surge 配置及 URI？[Y/n]: " answer || return 0
    [[ "${answer:-y}" =~ ^[Yy]$ ]] || return 0
    view_hy2_config
}

deploy_hy2() {
    local password candidate default_host="" created=0 tool
    if [[ -f "$HY2_CONF" ]]; then
        echo "HY2 已部署，请从更新菜单修改。"; pause; return
    fi
    hy2_ownership || { pause; return; }
    if [[ -L "$HY2_CONF_DIR" || -L "$HY2_CONF" || -L "$HY2_SERVICE" ]]; then
        echo "[错误] 配置路径为符号链接，拒绝覆盖。"; pause; return 1
    fi
    for tool in jq openssl ss curl; do
        if ! command -v "$tool" >/dev/null; then
            echo "安装 HY2 缺少的运行依赖..."
            pkg_update && pkg_install jq openssl iproute2 curl ca-certificates || { pause; return 1; }
            break
        fi
    done
    hy2_prompt_network || return
    hy2_prompt_tls || return
    hy2_prompt_port 34443 || return
    HY2_PUBLIC_PORT="$HY2_PORT"
    if [[ -z "$HY2_DOMAIN" ]]; then
        hy2_prompt_public_port "$HY2_PORT" || return
        if [[ "$HY2_NETWORK" == ipv6 ]]; then
            default_host=$(get_global_ipv6 2>/dev/null || true)
        else
            default_host=$(get_inbound_ipv4 2>/dev/null || true)
        fi
    else
        default_host="$HY2_DOMAIN"
    fi
    hy2_prompt_host "$default_host" || return
    ask_node_name hy2 || return
    password=$(openssl rand -hex 24) || { pause; return; }
    hy2_install_binary || { pause; return; }
    if [[ -z "$HY2_DOMAIN" ]] && ! "$HY2_BIN" cert --help >/dev/null 2>&1; then
        echo "[错误] 已安装核心缺少 cert 命令，保留原安装。"; pause; return 1
    fi
    hy2_service_install || { pause; return; }
    candidate=$(mktemp "$HY2_CONF_DIR/.ss2022-config.XXXXXX") || { pause; return; }
    if [[ -z "$HY2_DOMAIN" ]]; then
        if ! hy2_new_tls "$HY2_HOST"; then
            rm -f "$candidate"
            echo "[错误] 自签失败。请检查官方核心 cert 命令和 pinned 目录，未覆盖旧密钥。"
            pause; return 1
        fi
        created=1
    fi
    if hy2_candidate "$candidate" "$HY2_NETWORK" "$HY2_PORT" "$HY2_DOMAIN" "$password" &&
       hy2_apply "$candidate"; then
        echo "✔ HY2 本机服务已启动，公网 UDP 和客户端认证待确认。"
        if hy2_save_endpoint "$HY2_HOST" "$HY2_NETWORK" "$NODE_NAME" "$HY2_PUBLIC_PORT"; then
            hy2_offer_export
        fi
    else
        rm -f "$candidate"
        if [[ "$created" == 1 && ! -e "$HY2_CONF" ]]; then hy2_remove_tls; fi
        echo "HY2_DEPLOY=FAILED"
    fi
    pause
}

# Switch both files together by committing only the TLS paths through
# hy2_apply. The active pair stays in place for recovery.
hy2_switch_tls() (
    umask 077
    local action="$1" current next host reply candidate
    hy2_managed && [[ -f "$HY2_CONF" && ! -L "$HY2_CONF" && ! -L "$HY2_CONF_DIR" ]] || return 1
    exec 8<"$HY2_CONF_DIR" || return 1
    flock -n 8 || { echo "HY2_TLS=BUSY"; return 1; }
    current=$(hy2_tls_dir) && hy2_tls_owned "$current" || {
        echo "HY2_TLS=NOT_MANAGED_SELF_SIGNED"; return 1;
    }
    next="$HY2_CONF_DIR/pinned-alt"
    [[ "$current" != "$next" ]] || next="$HY2_CONF_DIR/pinned"
    case "$action" in
        renew)
            host=$(get_mode_state_field hy2 host) && hy2_valid_host "$host" || {
                echo "[错误] 请先在更新菜单 5 确认入口地址。"; return 1;
            }
            if openssl x509 -in "$current/server.crt" -noout -checkend 284083200 >/dev/null 2>&1 &&
               hy2_pin "$current" >/dev/null; then
                echo "HY2_TLS=ALREADY_LONG_VALIDITY（剩余至少 9 年，保留现有指纹）"
                return 0
            fi
            echo "签发 10 年自签证书。当前证书将保留供恢复，更早的备份将被替换。"
            ;;
        restore)
            hy2_pin "$next" >/dev/null || { echo "HY2_TLS=NO_VALID_BACKUP"; return 1; }
            echo "切回上一次的证书及指纹。"
            openssl x509 -in "$next/server.crt" -noout -enddate || return 1
            ;;
        *) return 1 ;;
    esac
    echo "仅重启 HY2，连接会短暂中断。客户端必须同步更新指纹，密码与端口不变。"
    read -rp "确认切换证书？[y/N]: " reply || return 1
    [[ "$reply" =~ ^[Yy]$ ]] || { echo "HY2_TLS=CANCELLED"; return 0; }
    if [[ "$action" == renew ]]; then
        hy2_new_tls "$host" "$next" replace-standby || { echo "HY2_TLS=GENERATION_FAILED"; return 1; }
    fi
    hy2_pin "$next" >/dev/null || { echo "HY2_TLS=INVALID_PAIR"; return 1; }
    candidate=$(mktemp "$HY2_CONF_DIR/.ss2022-config.XXXXXX") || return 1
    trap 'rm -f -- "$candidate"' EXIT
    jq --arg dir "$next" '.tls.cert=($dir+"/server.crt") | .tls.key=($dir+"/server.key")' \
        "$HY2_CONF" >"$candidate" || return 1
    hy2_apply "$candidate" || return 1
    echo "HY2_TLS=SWITCHED"
    openssl x509 -in "$next/server.crt" -enddate -noout
    echo "请更新客户端指纹，或用更新菜单 9 切回上一张有效证书。"
    hy2_offer_export
)

update_hy2() {
    local choice port domain password host network name new_port new_domain new_password new_network candidate reply public new_public
    [[ -f "$HY2_CONF" && -x "$HY2_BIN" ]] && hy2_managed || {
        echo "HY2 尚未部署。"; pause; return;
    }
    while true; do
        port=$(hy2_current_port) || return 1
        domain=$(hy2_config_domain "$HY2_CONF") || return 1
        password=$(jq -r '.auth.password' "$HY2_CONF")
        network=$(get_mode_state_field hy2 network 2>/dev/null || true)
        network=${network:-dual}
        host=$(get_mode_state_field hy2 host 2>/dev/null || true)
        host=${host:-$domain}
        name=$(get_node_name hy2)
        echo "════════════ HY2 参数更新 ════════════"
        public=$(get_mode_state_field hy2 public_port 2>/dev/null || true)
        public=${public:-$port}
        echo "网络: $network  本机 UDP: $port  公网 UDP: $public  TLS: ${domain:-自签指纹}"
        echo " 1. 变更监听地址族"
        echo " 2. 变更 UDP 端口"
        if [[ -n "$domain" ]]; then
            echo " 3. 变更 TLS 域名（重新签发证书）"
        else
            echo " 3. 查看自签证书有效期与指纹"
        fi
        echo " 4. 更换认证密码（旧客户端失效）"
        echo " 5. 变更客户端地址和公网 UDP 端口（不重启服务）"
        echo " 6. 修改节点名称（不重启服务）"
        echo " 7. 查看节点配置"
        if [[ -z "$domain" ]]; then
            echo " 8. 换成 10 年自签证书（指纹会改变）"
            echo " 9. 切回上一张自签证书"
        fi
        echo " 0. 返回"
        read -rp "请选择: " choice || return
        new_public="$public"; new_port="$port"; new_domain="$domain"; new_password="$password"; new_network="$network"
        case "$choice" in
            1) hy2_prompt_network || continue; new_network="$HY2_NETWORK" ;;
            2) hy2_prompt_port "$port" || continue; new_port="$HY2_PORT"
               [[ "$public" != "$port" ]] || new_public="$new_port"
               hy2_prompt_public_port "$new_public" || continue
               new_public="$HY2_PUBLIC_PORT" ;;
            3) if [[ -z "$domain" ]]; then
                   openssl x509 -in "$(hy2_tls_dir)/server.crt" -noout -enddate -fingerprint -sha256
                   pause; continue
               fi
               hy2_prompt_domain || continue; new_domain="$HY2_DOMAIN" ;;
            4) read -rp "确认更换密码？[y/N]: " reply
               [[ "$reply" =~ ^[Yy]$ ]] || continue
               new_password=$(openssl rand -hex 24) || continue ;;
            5) hy2_prompt_host "$host" || continue
               hy2_prompt_public_port "$public" || continue
               hy2_save_endpoint "$HY2_HOST" "$network" "$name" "$HY2_PUBLIC_PORT" || { pause; continue; }
               echo "已更新客户端地址和公网端口。"; pause; continue ;;
            6) rename_node_name hy2 "Hysteria 2"; pause; continue ;;
            7) view_hy2_config; pause; continue ;;
            8|9) [[ -z "$domain" ]] || continue
                 if [[ "$choice" == 8 ]]; then hy2_switch_tls renew || echo "HY2_TLS=FAILED"
                 else hy2_switch_tls restore || echo "HY2_TLS=FAILED"; fi
                 pause; continue ;;
            0) return ;;
            *) continue ;;
        esac
        candidate=$(mktemp "$HY2_CONF_DIR/.ss2022-config.XXXXXX") || continue
        hy2_candidate "$candidate" "$new_network" "$new_port" "$new_domain" "$new_password" || {
            rm -f "$candidate"; continue;
        }
        if hy2_apply "$candidate"; then
            if [[ -n "$domain" && "$host" == "$domain" ]]; then host="$new_domain"; fi
            if hy2_save_endpoint "$host" "$new_network" "$name" "$new_public"; then
                hy2_offer_export
            fi
        else
            rm -f "$candidate"
        fi
        pause
    done
}

delete_hy2() {
    local confirm=""
    [[ -f "$HY2_CONF" ]] || { echo "HY2 未部署。"; pause; return; }
    hy2_managed || { echo "[错误] 非本工具箱服务，拒绝删除。"; pause; return; }
    read -rp "删除 HY2 节点、服务及本项目证书和私钥？[y/N]: " confirm || return
    [[ "$confirm" =~ ^[Yy]$ ]] || return
    service_disable_now "$HY2_SERVICE_NAME" || return 1
    rm -f "$HY2_CONF" "$HY2_SERVICE"
    rm -rf "$HY2_CONF_DIR/acme"
    hy2_remove_tls
    service_daemon_reload || true
    remove_mode_state hy2 || true
    echo "✔ HY2 节点已删除；其他协议不受影响。官方 HY2 核心保留。"
    pause
}
