#!/usr/bin/env bash
set +x +v +a
set -euo pipefail
umask 077
ulimit -c 0
unset HUB_PAT GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
fail() { printf 'HUB_BLOCKED: %s\n' "$1" >&2; exit 1; }
[[ $EUID == 0 ]] || fail '请使用 root 终端执行'
[[ -r /dev/tty && -w /dev/tty ]] || fail '需要交互式终端'
for cmd in curl jq openssl sha256sum mktemp env bash cat; do
    command -v "$cmd" >/dev/null || fail "缺少依赖: $cmd"
done
work=$(mktemp -d /tmp/hub-fixed.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
status=$(env -i PATH="$PATH" HOME="$work" curl -q --silent --show-error --proto '=https' --tlsv1.2 --noproxy '*' --connect-timeout 10 --max-time 60 --max-filesize 1048576 --output "$work/bootstrap.sh" --write-out '%{http_code}' 'https://raw.githubusercontent.com/Jackyhuang83/github-hub/ecc1013e7e01239ae31bdfdfcdd9eb04cf2f4c78/bootstrap.sh') || fail '公开入口下载失败'
[[ $status == 200 ]] || fail '公开入口 HTTP 状态异常'
actual=$(sha256sum "$work/bootstrap.sh")
[[ ${actual%% *} == b674183a07cdbd240b4c241c8df988474be2677b2bdb96928a49968db2d1de69 ]] || fail '公开入口校验失败'
cat > "$work/public.pem" <<'PUBLIC_KEY'
-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAmWCqOvJrSPBwZMGzAHSf
z81LFdttP1shaUjmC4aa/PsPTMZRGNkyJ0P4XRBbvRmRudAsCCjbn0nlxz6iPvsu
bLqJLLPT7KFki+ryPrM7/TqcWSRQOSD3gRp+fBQ+z7IuJFPuDDL8Juew+HrjYU3l
KO1vj/eafbypMl03+InzNyhjAaPRX2X45vQ0uewOUR0cZfEN3HuTXtRYrig9wL1C
JB0T/Zf4nCEXqgQJ5/H1ppttbodkpT/LAuv5qHdw7b3JfNw1wWvoz4TTYHHdAD2V
GTCGbC2WcqzbIXXxueo3ft5ldCHgwmMHTeD+X9KtET/zOYlfM+bCY+zQy5Lt3pcJ
vFuZGqIID1t4xD7/RifO/IxpK5ebuQGNz4jKHpRyMT/9Mw8MXvoZvGoI6P0mH6uz
gC874JON6RzelGXftQB1cOtkLaJ8vgL+dRkkd3OQDYG+g/1vUmNf2xHQsdqRPEvJ
MTZqwKpYKyixs30OCa0fZfGDH9VjxvcuabRJlMpky7pFAgMBAAE=
-----END PUBLIC KEY-----
PUBLIC_KEY
actual=$(sha256sum "$work/public.pem")
[[ ${actual%% *} == 133baf073197c4ebf9b4961380e84e5770dd575d9972a020bf340e8bcdaf7b02 ]] || fail '公钥校验失败'
repo=Jackyhuang83/vps-bootstrap
ref=d19cf1e4a64b4c51a8940f9577f0ea6590eee537
prefix=pilot/github-hub/fixed-v1.9.1
env -i PATH="$PATH" HOME="$work" TERM="${TERM:-dumb}" bash --noprofile --norc "$work/bootstrap.sh" "$repo" "$ref" v1.9.1 "$work/public.pem" "$prefix/manifest.json" "$prefix/manifest.sig" --download </dev/tty > "$work/ss2022.sh" || fail '私有脚本授权下载失败'
actual=$(sha256sum "$work/ss2022.sh")
[[ ${actual%% *} == 431083bbca49cb651d78247e880e7b100ce7500dab70e470e6c7495a4611c309 ]] || fail '安装脚本校验失败'
bash -n "$work/ss2022.sh" || fail '安装脚本语法校验失败'
printf 'HUB_FIXED_DOWNLOAD_PASS\n'
env -i PATH="$PATH" HOME="${HOME:-/root}" TERM="${TERM:-dumb}" bash --noprofile --norc "$work/ss2022.sh" </dev/tty
