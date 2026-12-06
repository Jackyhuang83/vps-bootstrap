#!/usr/bin/env bash
set -euo pipefail
[[ -z ${HUB_PAT+x}${GH_TOKEN+x}${GITHUB_TOKEN+x}${GH_ENTERPRISE_TOKEN+x}${GITHUB_ENTERPRISE_TOKEN+x} ]] || exit 77
printf 'HUB_PRIVATE_SMOKE_EXECUTED_PASS\n'
