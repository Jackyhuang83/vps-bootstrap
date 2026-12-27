# Dev8 network tuning validation

Status: the legacy buffer change was verified on one VPS. Removal of its timer on that host and client performance remain unverified.
The application at the Dev8 baseline is untouched. No persistent HTB installation exists.

## 首轮实机验收和交接（2026-12-27）

测试基准为 `4a586bdc1b0ef61a72881cb0732e0b983afc2c37`，开发分支为 `feature/v1.10.0-network-tuning`。本轮沿用 Draft PR #2，权重 100%，新增 PR 0。下列进度只统计本次验收。阶段内通过全部门槛后才计分。

| 阶段 | 权重 | 依赖 | 交付与通过条件 | 已验收 |
| --- | ---: | --- | --- | ---: |
| P0 | 10% | Dev8 | 固定基准，核查旧 CI，现场只读脚本通过语法、隔离场景及敏感信息检查 | 100% |
| P1 | 20% | P0 | 从测试 VPS 取得脱敏摘要，确认真实带宽、带外救援能力、路由出口、队列、依赖和服务基线 | 0% |
| P2 | 25% | P1 | 在可丢弃的测试 VPS 上验证隔离 veth 回滚，确认可信 iperf3 对端及流量预算后采集 3 档各两轮证据，交给原候选评估器 | 0% |
| P3 | 25% | P2 有候选，带外控制台可用，另获明确授权 | 先核对出口绑定和队列重建，再独立验证临时 HTB、定时恢复、SSH 中断与重启等场景 | 0% |
| P4 | 20% | P3，另行批准长时方案 | 同一视频源、设备与清晰度，基线和试验各做两轮且每轮至少 300 秒，对照网页及聊天。无可重复收益则保持原配置 | 0% |

当前加权 10%。已收到部分实机信息和旧版基础调优回读，尚无终端对照结果。不要合并、发布、替换在用工具箱或开启持久化整形。当前稳定发布为 v1.9.1。检查时 main 位于 `efd7b26dba402e63808e95b80277464905848697`，PR #2 有合并冲突。本次仅更新独立基础调优脚本与验证材料，未解决合并冲突。

### 取消基础调优的定时恢复（2026-12-27）

基准 `0d60872f7590992227596e334d6f8a9dfeaf9a92`，仍在原分支和草稿 PR #2，沿用原阶段权重。P0 已通过，P1 实机摘要缺少依赖清单，带外救援控制台未确认，P2 至 P4 暂停。原计划加权仍为 10%。本次只移除基础 TCP 缓冲调整的 30 分钟定时恢复，保留 HTB 试验的安全回滚。

- 旧脚本已在一台 VPS 回读接收和发送上限，分别从 6 MiB 和 4 MiB 变成 16 MiB。旧脚本结束时启动了恢复定时器。没有测量体验收益。
- `scripts/cancel-tcp-restore.sh` 只处理名称和目标匹配的旧版临时定时器。它不启动恢复服务，也不写 sysctl。取消后核对两个单元的状态，再显示实际缓冲上限。若已到期，保留现值。看到 BLOCKED 时核对状态，不能据此声称取消成功。若旧恢复服务已经执行，不强制中断它。
- `scripts/tcp-basic.sh` 是独立的运行时调整。仅将低于 16 MiB 的 TCP 自动收发缓冲上限提高到该值，沿用 TuneD 的 network-throughput 参考值。维持原来的可用内存保护，会检查旧版定时器，发现仍活动时停止。先把变更前的值以 0600 权限保存到 `/run/vps-tcp-buffer-basic.saved`，再写入、回读。保留异常回退，不创建定时器，也不写入开机配置。仅对本版本保存的快照，可用 `bash scripts/tcp-basic.sh --restore` 手动恢复本次启动内的设置，保留外部改动。取消旧定时器不会为旧试用生成新版快照。
- 沙盒验证使用 Debian 12 组件、6.1.0-50-cloud-amd64、systemd 252 及无网卡 QEMU。测试过原 30 分钟定时器的取消、重复取消、未创建、保留无关定时器、已到期。另将旧版测试副本缩短到 6 秒，取消后等过触发时间，两个值仍为 16 MiB。新版不创建定时器，已验证重复调用、手动恢复、保留更高上限以及外部更改。
- `bash tests/tcp-basic-smoke.sh` 在 Bubblewrap 隔离沙盒通过 14 项检查，含写入失败回退、旧版定时器、身份不符、服务正执行和取消失败。Bash 语法、ShellCheck 和 Gitleaks 检查覆盖本次交付。没有更改工作流、主脚本或正式版，没有手动触发 CI。
- 下一步仅核对 VPS 返回的 `TIMER=OFF` 和实时上限。在收到结果前，不认定真实 VPS 上已取消，不自动重设已恢复的值，也不进行测速、持久化或部署。

### P1 只读采集方法

在已授权测试机上粘贴 `tests/network-dev8-field-preflight.sh` 的完整内容。它可脱离仓库运行，无需 GitHub 凭据、安装、写配置或上传日志。只返回 `DEV8_BEGIN` 至 `DEV8_END` 的摘要。不要复制终端提示符、地址、凭据和原始路由。服务器带宽必须按套餐确认，不能从网卡协商速率推断。带外控制台由操作者独立确认。

- 直接复用 Dev8 的 `network_tuning_get_iface`、`network_tuning_probe_iface_guard`、`network_tuning_qdisc_audit`，测试时逐一比对函数正文。A / B 仅在同一次输出中标识不同出口。PREFIX 是第一个全局地址的前缀长度，DEFAULTS 统计主路由表默认路由。路由查询无法证明公网、代理或客户端可达。服务状态只查询已知的 systemd 单元。
- `COLLECT=OK` 表示至少查询到一个出口，已观察到的出口均读到根队列并完成查询。另一地址族、依赖项和策略判断须分别核对。`COLLECT=BLOCKED` 时检查缺项和查询错误。`GUARD=ok` 仅覆盖网卡类型与计数器初筛。`AUDIT=inspect_only` 仅供观察，`blocked` 保留保护。任何输出都不授权真实整形。
- 只读脚本独立展示根队列名称，兼容 root 位于行末。Dev8 原审核器保留其严格匹配，可能对这种格式报告 unknown。存在现有队列、外部规则、受管理网卡、缺少恢复证据时禁止直接覆盖。
- 后续阻塞项包括可信测速对端、套餐与流量确认、救援能力、真实独立回滚和长时观测。Dev5 报告只保存套餐与六组样本，未绑定对端、地址族或网卡。Dev7 会重新查询固定目标的路由。在实网写入前必须独立解决并核对出口一致性。60 秒试验不满足 300 秒观察时长。

### P0 验证记录

- 在 Debian 13 沙盒上运行 Bash 语法检查、ShellCheck 0.10.0（含粘贴块内部），并由 `bash tests/network-dev8-field-smoke.sh` 使用 Bubblewrap 和模拟命令完成 20 项测试。覆盖单栈、双栈同出口与不同出口、隧道、外部队列、工具缺失、查询失败、OpenRC 及脱敏。测试根目录里没有真实网络管理工具。真实沙盒受限时预检返回 BLOCKED。
- Dev1 至 Dev8 的 8 个 smoke 脚本通过。Dev7 所需的 loopback ifindex 使用隔离模拟文件。当前沙盒没有真实网卡的 netlink 权限，veth 集成未在本地通过。
- 基准提交的既有 GitHub CI、ShellCheck 和 Alpine 均为 success。CI run 38031928851 的 job 114154505654 中，临时 veth 的直接回滚、外部配置保护和进程终止后的恢复均有 PASS。旧 CI 没有验证本次新增脚本。P0 未手动触发 Actions，无新增 Runner 或付费服务。实际计费未查询。
- Gitleaks 8.30.1 扫描本次交付，无命中。另扫原脚本发现两条旧告警，均核对为上游 Xray v26.3.27 对应平台发布包的公开 SHA-256，未更改扫描规则。没有保存真实主机日志、地址或凭据。

## Kernel integration (automated)

The test file tests/network-htb-veth-integration.sh may be run as root in a
disposable Linux VM with iproute2, jq and CAP_NET_ADMIN. It creates one
unrouted, unaddressed veth pair. It applies real fq_codel/HTB in the kernel
only to that pair; other interfaces, traffic routes and host sysctl are not
changed. The device is deleted on exit.

Tests: actual HTB-to-fq_codel restoration using the same source-extracted
recovery worker as Dev7, refusal after third-party qdisc substitution, and
recovery after SIGKILL of the launching shell via an independent process.
A CAP_NET_ADMIN failure logs SKIP and does NOT establish kernel validation.
This alone does NOT prove that systemd timers, reboot, SSH loss, Cloud VPS
NIC drivers, v4/v6 routing, or live applications are safe.

## Disposable cloud VPS gate (NOT PERFORMED)

1. Use a TEST VPS with a functioning service-provider web console or
   rescue access, never the only production ingress/egress VPS.
2. Record kernel, Linux distribution, eth/veth driver, netmask, default routes,
   initial qdisc and proxy services. Confirm console-based SSH recovery.
3. Do not touch existing fq, mq, clsact, ingress, HTB, NetworkManager-owned
   or other external qdisc configurations.
4. Confirm original fq_codel options can be reconstructed and 60-second
   independent systemd timer exists BEFORE applying any HTB.
5. Only if dev5 has six valid samples AND dev4 confirms a conservative knee,
   opt in to Dev7 experimental 60-second test using TRIAL confirmation.
6. Independently verify both IPv4 and IPv6 availability, SSH continuity,
   qdisc restoration, service status and whether video playback survived.
7. Perform separate controlled process kill and VM reboot tests, using the
   provider console. A systemd timer is NOT reboot-persistent by design.
   Any unsafe result must block release.
8. Validate the 10, 20, 30, 100, 200, 300 and 500 Mbps plan tiers as suitable.
   Inadequate samples or any regressed chat/video/web -> retain baseline.

## Real client A/B observations (NOT PERFORMED)

Use the same video/live channel and resolution, same client device, same web
pages and chat peer. Baseline versus 60-second HTB trial should be assessed
with comparable traffic/time-of-day. Important: the Dev7 live HTB experiment
lasts only 60 seconds; the required >=300-second A/B observations CANNOT be
fully collected during that short trial. Therefore the read-only A/B gate is
currently for future, separately approved long-duration validation only,
NOT evidence that Dev7 has provided video improvements.

Synthetic JSON example (DEMONSTRATION ONLY, not real data):

    {
      "schema":1,
      "tier_mbps":30,
      "video_source":"same 1080p news stream",
      "video_resolution":"1080p",
      "samples":[
        {"phase":"baseline","round":1,"duration_s":360,"video_stalls":2,"video_buffer_s":15,"video_dropped_frames":0,"web_p95_ms":420,"chat_p95_ms":180,"ping_p95_ms":95,"loss_pct":0},
        {"phase":"trial","round":1,"duration_s":360,"video_stalls":0,"video_buffer_s":0,"video_dropped_frames":0,"web_p95_ms":345,"chat_p95_ms":175,"ping_p95_ms":83,"loss_pct":0},
        {"phase":"baseline","round":2,"duration_s":360,"video_stalls":1,"video_buffer_s":12,"video_dropped_frames":0,"web_p95_ms":405,"chat_p95_ms":185,"ping_p95_ms":98,"loss_pct":0},
        {"phase":"trial","round":2,"duration_s":360,"video_stalls":0,"video_buffer_s":0,"video_dropped_frames":0,"web_p95_ms":338,"chat_p95_ms":171,"ping_p95_ms":85,"loss_pct":0}
      ]
    }

video_stalls counts playback buffering events; video_buffer_s their duration;
dropped frames come from client statistics. web_p95_ms is p95 web loading
response time, chat_p95_ms a controlled roundtrip timing metric; ping_p95_ms
and loss_pct must use the same test endpoint. These are manual measurements,
not authenticated evidence.

Network tuning menu option 14 reviews an A/B JSON file READ-ONLY.
verdict=inconclusive means incomplete or invalid evidence;
verdict=keep_baseline means the evidence does not justify shaping;
verdict=candidate_for_further_field_validation means apparent improvement
in manually entered numbers; the live VPS has NOT been verified.
Every result explicitly sets auto_apply=false and field_verified=false.

Do not enable permanent shaping automatically, even for a positive verdict.
