# Multi-entry acceptance and handoff (GDGS, issue #62 / Draft PR #64)

Scope: opt-in native client group export, existing server routing unchanged. No new server process, dependency at runtime other than Python for the export menu, or extra network hop. The menu stores only existing proxy names and a Mihomo probe timeout; it does not install or enable client rules. Karing remains a manual Custom Auto Select checklist, not an importable profile. Retain existing F50 configuration; do not switch its core automatically.

## Source-confirmed boundaries

- Surge Smart uses actual connection quality and native retries, including a three-second no-response criterion in supported versions; fixed periodic tests are five minutes. Load Balance is random, not round-robin. Fallback selects the first qualifying member; all failed means first member, while Load Balance still tries its members. An empty group may substitute DIRECT. Verify all referenced members are existing actual proxies, and inspect UDP fallback settings separately. Do not merge real profiles into an online validator.
- Mihomo v1.19.34 loadbalance.go (strategyRoundRobin) skips members marked unavailable, but returns the first proxy if every member is unavailable. empty-fallback is for empty groups, not a guaranteed reject-all-unhealthy rule. The default 1000 ms setting (250–3000 ms adjustable) is probe timeout, not failover time. The 30-second health interval and failure-triggered checks are separate. Do not claim 1 s switching or session migration.
- sing-box v1.14.1 URLTest is delay selection, not load balancing. The generated interval is one minute. The URLTest schema has no independent millisecond timeout. The selected outbound can remain stale until refreshed. Existing connections are not explicitly interrupted by this configuration.
- Karing Custom Auto Select uses native candidate selection; do not emit unsupported Clash load-balance/fallback syntax. Verify membership and behavior on the actual app.

## Test gates

1. Source and Python tests, embedded adapter identity, ShellCheck, existing regressions; Gitleaks before submission and full repository/required gate before merge/release.
2. Pinned upstream sing-box 1.13.20 (existing CI asset) config check, sing-box 1.14.1 and Mihomo 1.19.34 config check for both 500/1000 ms input. Both newer assets checksum-pinned from the upstream release API. Run only when relevant changes occur (manual dispatch runs full). No new CI job or runner.
3. Isolated TCP fixture: two native sing-box SOCKS upstreams bind their direct egress to distinct loopback addresses, a local HTTP target identifies the actual source address. Verify healthy traffic, both members for Mihomo, and no direct egress when both are stopped. Record first success after stopping a selected member and after restarting a member. Only the test URL is changed to the loopback target; production interval and strategy remain unchanged. A successful single sample is not a guaranteed SLA; a sample exceeding 1000 ms or not recovering within the observation window explicitly remains a target miss. TCP only, graceful process stop/connection refusal only; no silent drop, UDP, Internet or F50 hardware claim.
4. Surge official beta profile validator receives a fixed synthetic loopback profile only, never user configuration; unavailable service is explicitly pending. Real parser acceptance is not a runtime test. Karing and actual device profiles require device acceptance.
5. Do not merge/release while the required failover target or safety acceptance is unresolved. If user accepts best-effort native behavior instead of strict 1 s switching, update the requirement explicitly first. No production changes or extra service without approval.

## Upstream references

Surge manual: policy-groups/smart.html, policy-groups/load-balance.html, policy-groups/fallback.html, policy-groups/overview.html and tools/profile-validation.html at manual.nssurge.com.
Mihomo: wiki.metacubex.one/en/config/proxy-groups/ and MetaCubeX/mihomo v1.19.34 adapter/outboundgroup/loadbalance.go, groupbase.go.
Sing-box: sing-box.sagernet.org/configuration/outbound/urltest/; SagerNet/sing-box v1.14.1 protocol/group/urltest.go.
Karing: karing.app/en/app-manual/diversion and en/tutorial/custom-diversion.
