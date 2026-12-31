# Reality 回落防护：GDGS 路线图与交接记录

状态：候选开发，未合并、未发布、未部署；独立于其他项目开发 PR。

- 基准：main @ 8da1ed9e07bb9245729856f949839878e15a9b38
- 开发分支：feature/reality-fallback-guard
- 候选版本：v1.9.2-dev2；稳定 v1.9.1 不变。
- 事实源：GitHub 分支/PR、当前文档、测试证据；不保存任何 VPS 地址、凭据或原始服务日志。

| 阶段 | 权重 | PR | 依赖 | 验收项 |
|---|---:|---:|---|---|
| P0 | 15% | 0 | — | 核对基准、固定核心及官方实装 |
| P1 | 55% | 1 | P0 | 回落适配 20%、SNI 风险筛选 15%、隔离回归 10%（各 5%）、安全门禁 5%、独立 CI 5% |
| P2 | 30% | 1 | P1 | 真实核心隔离测试 12%、VPS/客户端验收 12%、正式回归与发布 6% |

P0：100%；P1：90.9%（50/55；回落适配、SNI 风险筛选、对应隔离回归及本地安全门禁通过；本次独立 CI 待验）；P2：0%。整体：65%。严格回落配置基准 f371863c1f8b512c954ae12451a703a6691d4dfc 的五项 CI 均已通过，仅为旧候选证据；本次须重新确认完整候选。真实核心试验在本环境无法下载二进制，追加至原 CI 的回环测试，不作为已完成项。

## 官方复用与安全边界

固定的 Xray v26.3.27 的 `infra/conf/transport_internet.go`、`transport/internet/reality/config.proto` 已确认两个字段的构建映射；其 go.mod 固定 REALITY 依赖 9234c772ba8f，tls.go 仅在回落转发路径使用原生限速连接。官方项目文档明确每连接令牌桶和识别特征风险。仅适配现有 Bash/jq 配置与专用服务事务，不另建限速算法、代理程序或防火墙，不扫描公网。

- Xray v26.3.27 及后续数字正式版本可通过版本预检；源码直接证据仅适用于固定版本，未知/更早版本阻止开启。
- 用户指定严格回落防护：默认关闭，确认开启后上/下载各 1 KiB/s（1024 B/s）、afterBytes=0、burstBytesPerSec=1024；旧参数显式开启时升级。固定低速偏离上游随机化建议，可能形成明显协议特征；并非全局流量上限。源码确认桶容量至少等于每秒速率，TLS 握手及进入转发前的数据并非全部受该桶控制。
- SNI 向导复用 chnnic/Reality-SNI-Check@6508c6262187a99622664cc6c0e86b13b04704de 与 meower1/Reality-SNI-finder@161afb3fd468e818257c3e3a34d690d517b353b7 的公开候选域名事实，不复制无授权代码，不运行第三方脚本。固定最多 10 个候选，另可核对既有或自定义域名。不依据延迟推断安全、不自动切换目标、不新增 Nginx 或后台服务、不扫描公网网段。
- 复用标准库 socket/ipaddress、Cloudflare 官方 IP API、Fastly Public IP List、AWS CloudFront 官方 IP ranges、RIPEstat Network Info、IPinfo 公开自查询数据；IPv4/IPv6 任一命中已知共享 CDN 即排除候选。全部三家网段有效且未命中仅说明三家未命中，不证明其他 CDN 不存在；API/解析失败未知；Python 缺失时明确未知。当前出口 IPinfo 结果与本机已配置地址一致才使用其 ASN；只向 RIPEstat 查询公开目标地址，本机地址不显式发送；多 ASN、部分来源与 NAT 不推断同 ASN。排序同 ASN 优先，其次三家未命中，未知只允许明确确认。没有合格结果不补入未验证站点。DNS 会变动，运行时结果并非永久保证。
- 数据接口：Cloudflare client/v4/ips，Fastly public-ip-list，AWS ip-ranges.json（service=CLOUDFRONT），RIPEstat network-info，IPinfo /json。直接 HTTPS 校验证书，无 API key；外部请求和解析均有上限。
- 防护更新只操作唯一管理入口的两个字段，不调用分流重建、不注册其他服务、不修改节点身份。既有的其他节点更新流程保留防护字段。
- 配置候选同目录原子替换，Xray run -test、原文件备份、专用服务重启与活动检查、失败恢复和脱敏输出。期望 SHA 检查降低并行写覆盖风险；不承诺与其他管理工具并行修改时的互斥。
- 旧 sing-box 入口不自动迁移；仅支持管理中的 Xray。
- 不限制已认证正常流量的速率，但尚需真实吞吐对比证明效果；不保证已损失流量追回、DDoS 防护或总流量配额。

## 验证证据与下一步

本地使用从 GitHub 树恢复且按 Git blob SHA 校验的基准；旧基准 Bash -n、ShellCheck error 级别、下列 9 组隔离回归通过：
Reality SNI / fallback，Xray restart，节点标签和客户端导出，HTTPS direct，IP family，IPv6 egress，mktemp，inbound IPv4，sing-box ownership。
新增隔离用例覆盖未知/旧版本、取消、重复入口、软链接、服务不可用、预检失败、重启失败和活动状态失败后恢复、幂等、保留非目标字段及后续节点更新、无保护/有保护的新配置、并发变化 SHA 拒绝。本次追加严格参数精确断言、旧配置显式升级和幂等回归；重新执行 Reality SNI / fallback、Xray restart、节点标签与客户端导出三组测试，以及 Bash -n、ShellCheck error 级别，全部通过。测试使用假核心和模拟服务，不执行真实服务。
Gitleaks v8.30.1 官方归档 SHA256 验证通过；全仓扫描仅两个原有固定 Xray SHA256 被识别为 jfrog-identity-token，逐项比对上游 release assets 的公开 digest 确认为误报；新增内容扫描 0 项命中；两项原有误报仍保留扫描记录，不禁用规则。若发现真实凭据则阻断。
本次重新执行 9 组隔离回归，新增官方数据格式与 IPv4/IPv6 CIDR 边界、混合 DNS、部分数据源失效、ASN 归属与本机出口校验、已知 CDN 排除、同 ASN 优先、未知显式确认、不凑数；ShellCheck 与 Python 回环 TLS 测试夹具通过。隔离沙盒连接官方 release 与 CDN API 超时，未声称线上数据或真实核心验证通过；在既有 CI 中增加仅此开发分支或显式全量验收触发的回环 A/B，用 SHA256 校验的固定 Xray 内核，临时生成凭证，不打印密钥，不访问真实 VPS。真实核心结果、真实 VPS 及客户端 A/B、历史异常流量根因仍待验。保持 PR 草稿直到独立验收。
CI 资源：本地优先，仅复用现有 Reality 测试入口，无新增工作流/额外付费预算；实际 GitHub 计费数据尚未读取，不能虚报。CI 通过后才能安排独立真实核心及 VPS 验收。
