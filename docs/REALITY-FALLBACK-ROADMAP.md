# Reality 回落防护：GDGS 路线图与交接记录

状态：候选开发，未合并、未发布、未部署；独立于其他项目开发 PR。

- 基准：main @ 8da1ed9e07bb9245729856f949839878e15a9b38
- 开发分支：feature/reality-fallback-guard
- 候选版本：v1.9.2-dev2；稳定 v1.9.1 不变。
- 事实源：GitHub 分支/PR、当前文档、测试证据；不保存任何 VPS 地址、凭据或原始服务日志。

| 阶段 | 权重 | PR | 依赖 | 验收项 |
|---|---:|---:|---|---|
| P0 | 15% | 0 | — | 核对基准、固定核心及官方实装 |
| P1 | 55% | 1 | P0 | 回落适配 15%、可选随机监听端口 5%、SNI 风险筛选 15%、隔离回归 10%（各 5%）、安全门禁 5%、独立 CI 5% |
| P2 | 30% | 1 | P1 | 真实核心隔离测试 12%、VPS/客户端验收 12%、正式回归与发布 6% |

P0：100%；P1：90.9%（50/55；内置验收入口、回落三模式、SNI 风险筛选、随机端口、本地隔离回归与安全门禁，独立 CI 待验）；P2：0%（本次完整候选真实核心 A/B 待复验）。整体：65%。上一候选 5a4e935a02c8231516b7db54b153911fcba8cd23 五项 CI、真实严格/均衡/关闭 A/B 全绿；证据见 PR #65。调整 P1 权重但不拆 PR、不改变阶段总权重。上一完整候选 affafcf5f78663f734fa0ccf56a4693b01129d9b 五项 CI 全绿，真实严格回落 8 KiB 上/下行 7.10/7.05 秒且认证前后 0.01/0.01 秒，仅为旧候选证据。新增均衡与随机端口必须复验。

## 官方复用与安全边界

固定的 Xray v26.3.27 的 `infra/conf/transport_internet.go`、`transport/internet/reality/config.proto` 已确认两个字段的构建映射；其 go.mod 固定 REALITY 依赖 9234c772ba8f，tls.go 仅在回落转发路径使用原生限速连接。官方项目文档明确每连接令牌桶和识别特征风险。仅适配现有 Bash/jq 配置与专用服务事务，不另建限速算法、代理程序或防火墙，不扫描公网。

- Xray v26.3.27 及后续数字正式版本可通过版本预检；源码直接证据仅适用于固定版本，未知/更早版本阻止开启。
- 用户选择均衡（新节点菜单默认 1）、严格、关闭三模式：均衡每节点独立随机上行 16–32 KiB/s、下行 32–64 KiB/s，每方向独立 afterBytes 64–128 KiB、burstBytesPerSec 64–128 KiB，写入后保存，重复开启或非目标字段更新不重随机；严格仍上下各 1 KiB/s、afterBytes=0、burstBytesPerSec=1024；关闭移除两字段。旧配置只在显式选择模式后转换。随机化不能保证消除限速特征，并非全局限额；初始 TLS 握手及转发前数据不保证全部限速。
- 用户显式输入 r 时随机挑选 20000–29999（复用 coreutils shuf，无公网扫描）。检查最多 20 个候选，复用现有端口冲突与监听检查，避开系统本地临时端口范围和当前端口；无可用结果或本地检查不可用时要求手动输入，不静默回退。默认监听 443 保持兼容；已有节点只有显式选择并确认后才更改端口，提醒云防火墙及客户端更新。目标 HTTPS 仍为 443；本机检查不能保证云网关放行、端口独占或防止全端口扫描。
- SNI 向导复用 chnnic/Reality-SNI-Check@6508c6262187a99622664cc6c0e86b13b04704de 与 meower1/Reality-SNI-finder@161afb3fd468e818257c3e3a34d690d517b353b7 的公开候选域名事实，不复制无授权代码，不运行第三方脚本。固定最多 10 个候选，另可核对既有或自定义域名。不依据延迟推断安全、不自动切换目标、不新增 Nginx 或后台服务、不扫描公网网段。
- 复用标准库 socket/ipaddress、Cloudflare 官方 IP API、Fastly Public IP List、AWS CloudFront 官方 IP ranges、RIPEstat Network Info、IPinfo 公开自查询数据；IPv4/IPv6 任一命中已知共享 CDN 即排除候选。全部三家网段有效且未命中仅说明三家未命中，不证明其他 CDN 不存在；API/解析失败未知；Python 缺失时明确未知。当前出口 IPinfo 结果与本机已配置地址一致才使用其 ASN；只向 RIPEstat 查询公开目标地址，本机地址不显式发送；多 ASN、部分来源与 NAT 不推断同 ASN。排序同 ASN 优先，其次三家未命中，未知只允许明确确认。没有合格结果不补入未验证站点。DNS 会变动，运行时结果并非永久保证。
- 数据接口：Cloudflare client/v4/ips，Fastly public-ip-list，AWS ip-ranges.json（service=CLOUDFRONT），RIPEstat network-info，IPinfo /json。直接 HTTPS 校验证书，无 API key；外部请求和解析均有上限。
- 防护更新只操作唯一管理入口的两个字段，不调用分流重建、不注册其他服务、不修改节点身份。既有的其他节点更新流程保留防护字段。切换后自动执行内置只读配置/活动状态/主进程 TCP listener 验收及其他字段摘要比对；选项 4、--reality-verify 可独立验收，不重启，不输出私钥，不改变实际随机端口。--reality-check 直接进入同一菜单绕过主菜单的其他兼容迁移。
- 配置候选同目录原子替换，Xray run -test、原文件备份、专用服务重启与活动检查、失败恢复和脱敏输出。期望 SHA 检查降低并行写覆盖风险；不承诺与其他管理工具并行修改时的互斥。
- 旧 sing-box 入口不自动迁移；仅支持管理中的 Xray。
- 不限制已认证正常流量的速率，但尚需真实吞吐对比证明效果；不保证已损失流量追回、DDoS 防护或总流量配额。

## 验证证据与下一步

本地使用从 GitHub 树恢复且按 Git blob SHA 校验的基准；旧基准 Bash -n、ShellCheck error 级别、下列 9 组隔离回归通过：
Reality SNI / fallback，Xray restart，节点标签和客户端导出，HTTPS direct，IP family，IPv6 egress，mktemp，inbound IPv4，sing-box ownership。
新增隔离用例覆盖未知/旧版本、取消、重复入口、软链接、服务不可用、预检失败、重启失败和活动状态失败后恢复、幂等、保留非目标字段及后续节点更新、无保护/有保护的新配置、并发变化 SHA 拒绝。本次追加严格参数精确断言、旧配置显式升级和幂等回归；重新执行 Reality SNI / fallback、Xray restart、节点标签与客户端导出三组测试，以及 Bash -n、ShellCheck error 级别，全部通过。测试使用假核心和模拟服务，不执行真实服务。
Gitleaks v8.30.1 官方归档 SHA256 验证通过；全仓扫描仅两个原有固定 Xray SHA256 被识别为 jfrog-identity-token，逐项比对上游 release assets 的公开 digest 确认为误报；新增内容扫描 0 项命中；两项原有误报仍保留扫描记录，不禁用规则。若发现真实凭据则阻断。
本次重新执行 9 组隔离回归，新增均衡参数六项范围及随机性、保存与幂等、显式切换、失败恢复、已有身份和目标 443 保持、随机端口避开已配置/监听占用/当前端口及失败后不自动切换；ShellCheck、Python 回环 TLS 夹具（8/384 KiB）通过。复用现有 CI 的固定 SHA256 Xray localhost 严格、均衡与关闭 A/B，增加 384 KiB 持续回落与 8 KiB 小请求，临时生成凭证，不打印密钥，不访问生产 VPS。当前最终独立 CI、真实核心新模式、生产 VPS/客户端验收、历史异常根因仍待验。保持 PR 草稿不提前发布。
CI 资源：本地优先，仅复用现有 Reality 测试入口，无新增工作流/额外付费预算；实际 GitHub 计费数据尚未读取，不能虚报。CI 通过后才能安排独立真实核心及 VPS 验收。
