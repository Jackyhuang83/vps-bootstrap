# HY2 无域名与 NAT 交接记录

基准为 main @ 27ad3f2eedc26474e86597ea952479f3ae5cf098，开发分支为 feature/hy2-nat-pinned，候选版本为 v1.9.2-dev3。稳定版 v1.9.1 不变。仅 1 个 PR，覆盖全部变更，权重 100%。每阶段沿用同一 PR。

| 阶段 | 新 PR | 权重 | 依赖 | 验收 | 提交前进度 |
|---|---:|---:|---|---|---:|
| P0 | 0 | 10% | main | 对照官方文档、固定版本源码、发布记录与同类方案 | 100% |
| P1 | 1 | 45% | P0 | 首次安装默认自签，保留 ACME，入口及端口映射、导出、清理 | 100% |
| P2 | 0 | 25% | P1 | 回归、真实核心本地握手、错误指纹、回退、敏感信息检查 | 100% |
| P3 | 0 | 20% | P2 | PR CI 10%，开发主线合并及升级入口 5%，真实 NAT 和 Surge 验收 5% | 0% |

提交前快照为 80%。后续状态以关联 PR、相应提交的 Actions 和实机验收记录为准。尚无生产修改或正式发布。

## 复用依据

- HyNetworks/hysteria app/v2.13.0 的 app/cmd/cert.go、server.go、client.go 支持 IP SAN、本地 TLS、客户端固定叶证书 SHA-256。核对官方 TLS 与 URI 规范、上游 issue #1427 和 PR #1589、社区 seagullz4/hysteria2 issue #57。直接调用官方 cert，保留核心版本和下载哈希。没有引入第三方部署器。
- Surge 手册 Hysteria 2 与 TLS Parameters 支持 IP 和 server-cert-fingerprint-sha256。官方客户端 URI 依赖 pinSHA256 校验，不能用于忽略该参数的客户端。不得只关闭证书校验。
- 仅本地自签模式省略外部 masquerade。原有 ACME 配置继续使用 HTTP-01。自签证书与私钥保存在专用目录，默认有效期一年，参数更新沿用证书。不会静默轮换。换证需要重新分发客户端配置。

## 可复现验证与剩余工作

- Bash 语法、ShellCheck 0.10.0 error 级别、20 个 Shell 测试脚本、隔离 root 用户命名空间内 13 个 Python 单测通过。用临时路径、模拟 systemd 跑过新装、删除、ACME 与启动失败清理。未连接真实系统服务。
- 在 amd64 沙盒将已核对发布 SHA-256 的官方核心路径作为 HY2_TEST_CORE 环境变量运行 tests/test-hysteria2.sh，回环 QUIC 认证和 SOCKS5 HTTP 请求成功，错误指纹被拒绝。普通 CI 跑离线 OpenSSL 夹具。运行期密钥仅保存在临时目录。
- Gitleaks 8.30.1 检查新增内容及全仓。基准中两个 jfrog-identity-token 告警均为 XRAY_SHA256_AMD64 和 XRAY_SHA256_ARM64，与官方 v26.3.27 对应 .dgst 匹配，未添加过滤规则。
- 下一步核对 PR 门禁与入口。实际 NAT 需由供方转发 UDP，iOS Surge 私有配置使用导出行完成访问，重启后指纹应不变。只记录通过与否，不上传地址、凭证、URI 或原始日志。无公网与设备验收前不宣称实机通过。
- 回退时仅对本次新建的 HY2 节点使用独立删除菜单，删除自签证书会使其旧指纹失效。原有域名模式无需迁移。若回退工具箱版本，必须使用同一版本主脚本和模块，旧版无法管理自签配置。
