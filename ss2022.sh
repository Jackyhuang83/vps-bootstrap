#!/bin/bash
# ==============================================================================
# 项目名称: vps-bootstrap / ss2022.sh
# 用途    : VPS 代理协议、服务端分流、Realm 端口转发的一体化管理脚本
# 快捷命令: ss2022（proxy 仅在路径未被其它程序占用时创建）
# 当前版本: v1.9.2-dev4
# Reality SNI：TLS 基础兼容不等于 CDN 安全；可选 Xray 原生回落限速，不扫描公网。
# Surge VLESS Reality: 支持官方 [Proxy] 文本格式（Surge iOS 6.0.0+ / Mac 6.12.0+）。
#
# ┌──────────────────────────── 架构总览 ────────────────────────────┐
# │ 用户菜单                                                         │
# │   ├─ 协议管理 ────────────────┬─ sing-box: SS2022 / ShadowTLS   │
# │   │                            ├─ Xray: VLESS Reality             │
# │   │                            └─ snell-server: Snell v5          │
# │   ├─ 分流管理 ────────────────┬─ DIRECT                           │
# │   │                            ├─ WARP Local Proxy / 双栈补全      │
# │   │                            └─ Shadowsocks / SOCKS5 落地   │
# │   ├─ 端口转发 ────────────────── Realm                              │
# │   ├─ 协议运维                                                       │
# │   ├─ 组件版本管理                                                   │
# │   ├─ 脚本自更新
# │   ├─ 服务器管理工具                                                 │
# │   ├─ 服务器测试管理                                                 │
# │   └─ 完全卸载                                                       │
# └───────────────────────────────────────────────────────────────────┘
#
# 核心设计原则:
#   1. Snell 保持官方 snell-server v5，不参与 VPS 服务端分流。
#   2. 分流状态只有一个事实来源: /etc/ss2022/routing.json。
#   3. Realm 转发状态只有一个事实来源: /etc/ss2022/forwarding.json。
#   4. 修改配置先生成候选文件并调用核心自检，通过后才替换正式配置。
#   5. Xray / Realm 使用 ss2022 独立命名空间，不覆盖服务器已有同名服务。
#
# 代码导航（按文件从上到下）:
#   [01] 常量与路径
#   [02] 通用工具与状态面板
#   [03] 系统网络环境（DNS / 时间同步 / IPv4 / IPv6）
#   [04] 状态文件与 sing-box 基础设施
#   [05] 节点参数 / 客户端配置输出
#   [06] 协议更新与删除
#   [07] 协议部署、Xray 与 Snell 基础设施
#   [08] 节点配置查看
#   [09] 服务端分流（WARP / Chain / Rules）
#   [10] Realm L4 端口转发
#   [11] 服务运维与彻底卸载
#   [12] 组件版本管理
#   [13] 脚本自更新
#   [14] 菜单与程序入口（含服务器工具/测试预留入口）
#
# v1.8.0-dev6:
#   - 落地节点支持 Shadowsocks（SS2022 / 标准 SS 自动识别）
#   - 支持标准 ss:// URI 与手动输入
#   - 菜单文案去除不必要的“代理”字样，统一使用“协议 / 落地节点”术语
#   - “服务运维管理”更名为“协议运维管理”，为后续“服务器管理工具”留出独立边界
#   - 标准 SS 仅开放 sing-box / Xray 都兼容的 AEAD 算法，拒绝 SIP003 插件节点
#
# v1.8.0-dev7:
#   - 主菜单新增“服务器管理工具”固定入口
#   - 主菜单新增“服务器测试管理”固定入口
#   - 服务器测试预留 IP质量 / 路由 / 流媒体解锁 / AI工具 四类入口
#   - 修复 Realm 服务管理函数命名残留，避免菜单调用不存在的函数
#
# v1.8.0-dev8:
#   - 主菜单新增“检查脚本更新”
#   - 支持从 GitHub main 检查并自更新 /usr/local/bin/ss2022
#   - 同时比较版本号与 SHA256，开发期同版本内容变化也能识别
#   - 更新前执行 Bash 语法与项目标识检查，并保留最近一次脚本备份
#
# v1.8.0-dev9:
#   - 主菜单按三类重新分组并增加虚线分隔
#   - 服务器管理 / 测试前移为 7 / 8
#   - 脚本自更新移至 9，与完全卸载 / 退出归入脚本自身管理区
#
# v1.8.0-dev10:
#   - 标准 Shadowsocks 扩展至 sing-box 支持的 AEAD / 兼容旧算法
#   - Xray 原生支持的标准 SS 继续直连，避免额外本机转发
#   - Xray 不支持的标准 SS 自动使用 sing-box 本地 SOCKS Bridge
#   - VLESS 已部署且缺少 sing-box 时，先说明原因并征得确认后自动安装
#   - 先添加落地、后部署 VLESS 的场景也会自动补齐 Bridge 依赖
#   - 标准 SS 解析错误提示拆分为“算法不支持 / 密码解析失败”
#
# v1.8.0-dev11:
#   - ss:// 导入自动识别标准 Shadowsocks / SS2022
#
# v1.8.0-dev12:
#   - 落地节点入口合并为 Shadowsocks / SOCKS5
#   - Shadowsocks 粘贴 ss:// 后按 method 自动识别 SS2022 / 标准 SS
#   - 手动输入也统一在一个 Shadowsocks 菜单中选择算法
#   - 内部仍保留真实 method/type，用于 Xray 直连或 sing-box Bridge 自动决策
#
# v1.9.0-dev34:
#   - Realm 单独卸载补齐 OpenRC PID / 日志清理
#   - Realm 组仅在 REALM_GROUP_MARKER 确认由本脚本创建时删除，不再无条件 delete group
#   - 与完全卸载的服务账号 ownership 规则保持一致
#
# v1.9.1 Release:
#   - 正式冻结 v1.9.1 稳定基线，在上一稳定版 v1.9.0 上保留已有协议和平台功能
#   - 日本 IPv6-only VPS 实机验收：SS2022 经 Surge 香港前置链路，双栈域名优先日本原生 IPv6
#   - sing-box 1.13.x direct.domain_strategy=prefer_ipv6 经 A/B 实测，IPv4-only 目标通过现有系统级 WARP IPv4
#   - 分流重新生成时保留已经明确启用的 IPv6 优先设置；其他 VPS 不自动变更
#   - 工具箱菜单直接调用 fscarmen 官方 WARP IPv4 上游安装及管理，先执行网络与冲突检查
#   - 新 VPS 一键启用前经过 sing-box 配置校验、独立端口双栈 / IPv4-only 出口检测，修改前备份，失败回滚
#   - 通过 ShellCheck、通用 CI、Alpine OpenRC、sing-box ownership 和 IPv6-first 专项回归
#   - 验收边界：原有 WARP 的日本 VPS 已完成真实客户端验证；新 VPS 首次调用 fscarmen 安装菜单仅通过自动测试
#   - Snell WARP IPv6 链式和其他尚未实机验收的实验功能仍按各自文档说明，不视为本基线的实机覆盖范围
#
# v1.9.1-dev17:
#   - SS2022 IPv6-first 菜单直接调用 fscarmen 官方 WARP IPv4 安装与管理
#   - 安装前检查原生 IPv6、既有系统 IPv4、其他 WARP 客户端/接口冲突
#   - 仅从作者 GitLab 下载并执行 bash menu.sh 4，保持上游独立维护
#   - 不自动安装/卸载已有 WARP，不修改现有 sing-box/Surge/SSH 配置
#
# v1.9.1-dev16:
#   - SS2022 代理直连出站 IPv6 优先，IPv4-only 通过现有系统 WARP IPv4 补全
#   - 分流管理 → 6 新增一键菜单：状态、只读 A/B 预检、启用、备份恢复
#   - 稳定基线经过日本 IPv6-only VPS / Surge 真实出口验证；新 VPS 需独立通过候选检查
#   - 重建分流配置保留已启用的 direct.domain_strategy=prefer_ipv6，其他 VPS 不自动启用
#
# v1.9.1-dev15:
#   - IPv4-only Snell v5: UID 定向 IPv6 TCP → WARP SOCKS5（多落地）
#   - 独立 TUN 与策略路由，不改全局路由；可一键回滚 Snell 配置
#
# v1.9.1-dev14:
#   - IPv4-only 前置通过 WARP SOCKS5 实现可选的 Snell → SS2022 IPv6 TCP 链式桥接
#   - 桥接独立 systemd/loopback 监听；原 Snell、WARP、SS2022 和系统路由保持不变
#   - Surge 第二跳必须使用 127.0.0.1 桥接端口并设置 underlying-proxy=Snell
#
# v1.9.1-dev13:
#   - 修复 Snell v5/v6 IPv4 入站与 IPv6 目标出站被错误绑定，双栈 VPS 可作为 IPv6 落地的前置
#   - 首次部署检测公网 IPv6 源路由，更新保留已开启的 IPv6 出站能力
#   - SS2022/ShadowTLS、VLESS Reality、HY2 使用已有官方双栈出站，增加统一链式只读诊断和回归测试
#
# v1.9.1-dev12:
#   - 新增 Hysteria 2 v2.13.0 官方独立核心及基于 UDP/QUIC 的监听模式
#   - 增加 ACME HTTP-01 证书、密码认证与 Surge 客户端配置导出
#   - 独立部署、更新、删除、日志及运行状态，不触碰旧协议节点
#
# v1.9.1-dev11:
#   - Surge 官方 Snell v6.0.0 作为选装协议，独立服务，与 v5 并行
#   - 官方安装包及延迟加载模块采用固定 SHA256 校验
#
# v1.9.1-dev10:
#   - Realm 首页仅显示版本号、服务运行状态、转发规则数量
#   - 隐藏 brutal/batched-udp/proxy/balance/transport/multi-thread 编译功能标签，仅改变显示
#   - 保留 Realm 原有诊断命令和服务、规则配置不变
#
# v1.9.1-dev9:
#   - 首页三个核心分别列出 SS2022 / ShadowTLS v3、VLESS Reality、Snell v5 节点部署情况与端口
#   - 仅有程序二进制但无对应配置时显示“仅安装核心”，不再混同服务停止
#   - 保留独立运行状态与原有已部署协议汇总，未修改任何节点、路由和服务配置
#
# v1.9.1-dev8:
#   - Xray 主页状态区分仅安装核心、已部署但停止、服务未注册
#   - 专属重启流程预检 VLESS/配置并在重启后复核服务状态；失败显示状态与日志
#   - 专用服务缺失时仅在用户确认后重新注册，不修改现有节点参数
#   - Snell v5 官方包 IPv4 下载优先、IPv6 备用（前一项修复）
#
# v1.9.1-dev7:
#   - Google 搜索底栏缺失时增加匿名服务 IP 地区查询，按来源分别展示，不依赖单个页面结构
#   - 仅接受明确来自互联网地址的地区，区分部分结果、送中信号、服务冲突与无法判断
#
# v1.9.1-dev6:
#   - 所有 mktemp 模板改为以 XXXXXX 结尾，修复 BusyBox/Alpine 更新、配置与测试临时文件创建失败
#   - 保留原有校验、备份、失败回滚和临时文件清理；新增实际 BusyBox 自更新回归
#
# v1.9.1-dev5:
#   - 服务器测试新增 Google 三项菜单：送中检测、尝试定位澳门、尝试拉回 VPS 所在地
#   - IPv4/IPv6 分开检测；搜索 IP 定位为主，YouTube 为辅助；失败、冲突或缺失明确显示未知
#   - 定位请求仅属实验尝试，可手动执行或每六小时运行，支持停止与卸载；不修改代理分流
#
# v1.9.1-dev4:
#   - 新增 4GTV（台湾四季线上）分流预置，精确覆盖 4gtv.tv 与四个专属 Hinet CDN 主机
#   - 新增规则与应用 IPv4/IPv6 菜单均支持 4GTV，原有出口、规则和排序不变
#   - 不使用 cdn.hinet.net 全域匹配；不自动启用新增规则
#
# v1.9.1-dev3:
#   - 将 Shadowsocks/SS2022 落地出站的 domain_strategy 迁移到 domain_resolver
#   - 正式分流与临时实连测试均接入 local-dns，保留双栈接入优先级与 WARP detour
#   - 兼容 sing-box 1.14+ 的配置校验，不使用废弃功能环境变量
#
# v1.9.1-dev2:
#   - 新增 Gemini / Claude 独立服务端分流规则及应用 IPv4/IPv6 选项
#   - Gemini 优先于通用 Google 规则匹配，不改写用户原有分流顺序
#   - 新增 CI 对预置域名和规则优先级的回归检查
#
# v1.9.0 Release:
#   - 正式支持 Debian / Ubuntu + systemd，并将 Alpine 3.21 + OpenRC 纳入稳定支持范围
#   - Alpine 正式支持 SS2022、SS2022 + ShadowTLS v3、VLESS Reality、Realm、服务器管理工具与服务器测试
#   - Snell v5 在 Debian / Ubuntu 保持官方 snell-server v5；Alpine 因官方 glibc 二进制不兼容而明确关闭，不注入第三方 glibc
#   - Cloudflare WARP 官方 Linux 客户端在 Debian / Ubuntu 保持支持；Alpine 暂不开放
#   - 完成完全卸载闭环：systemd/OpenRC 服务、PID、日志、临时文件、候选/回滚文件、WARP 资产与脚本备份均按 ownership 清理
#   - 完成 sing-box、Snell、proxy 快捷命令、IPv6 Keepalive、ForceIPv6、DNS 备份、WARP APT 仓库与共享配置目录 ownership 保护
#   - 保留用户主动设置的 BBR、DNS、SSH 端口和 IPv4/IPv6 地址优先级，避免卸载时破坏系统网络可达性
#   - GitHub Actions 覆盖 Bash 语法、ShellCheck、关键 ownership 回归保护、Alpine 3.21/OpenRC smoke test 与正式发布版本一致性校验
#
# v1.9.0-dev43:
#   - 首页仅在 /usr/local/bin/proxy 确认属于本项目时显示 proxy 快捷命令
#   - 安装文档不再使用 ln -sf 强制覆盖已有 proxy 路径
#
# v1.9.0-dev42:
#   - sing-box / Snell 配置目录增加独立 dir ownership marker；预先存在目录不再被 chown/chmod 接管
#   - 完全卸载只删除本项目配置与 .ss2022-* 临时文件，不再 rm -rf 整个 /etc/sing-box 或 /etc/snell
#   - sing-box / Snell 配置事务临时文件统一使用 .ss2022-* 前缀
#   - local-dns 自动迁移仅对确认属于 vps-bootstrap 的 sing-box 执行
#
# v1.9.0-dev41:
#   - IPv6-only APT 强制配置改为 99ss2022-force-ipv6，停止创建/删除通用 99force-ipv6
#   - 历史 99force-ipv6 因无法可靠证明 ownership，仅提示人工确认，不自动删除
#   - WARP ownership 拆分为软件包与 APT 仓库两层；已有 Cloudflare 仓库只复用、不接管
#   - 新增 WARP ownership v2 marker，兼容旧版单 marker 的卸载语义
#
# v1.9.0-dev40:
#   - /usr/local/bin/proxy 快捷命令增加 ownership 保护，不再覆盖服务器已有同名文件/链接
#   - 完全卸载仅删除确实指向本项目 /usr/local/bin/ss2022 的 proxy 链接
#
# v1.9.0-dev39:
#   - systemd IPv6 Keepalive unit 改为 ss2022-ipv6-keepalive.service/timer，避免占用通用服务名
#   - 历史 ipv6-keepalive.service/timer 仅在内容签名确认属于旧版 vps-bootstrap 时迁移/清理
#   - 完全卸载不再无条件 stop/delete 通用 ipv6-keepalive unit
#
# v1.9.0-dev38:
#   - Snell 安装候选文件改用 vps-bootstrap 专属隐藏前缀，完全卸载可安全清理中断残留
#   - SSH 新增端口事务在确认新端口监听成功后删除临时回滚备份，失败场景仍保留用于恢复
#
# v1.9.0-dev37:
#   - WARP managed marker 提前到 keyring / apt 源写入之前，覆盖中途安装失败清理路径
#   - IPv6-only DNS 备份改用 vps-bootstrap 专属路径，旧 /root/resolv.conf.orig 仅兼容读取
#   - 所有可识别安装/测试临时目录统一进入 /tmp/ss2022-* 命名空间，完全卸载统一清理
#
# v1.9.0-dev36:
#   - 增加 Snell 安装 ownership 保护，拒绝覆盖服务器预先存在的非 vps-bootstrap Snell
#   - 旧版项目 Snell 通过用户 marker / state.json 自动认领迁移
#   - 完全卸载仅在确认 Snell 属于本项目时停止并删除通用 Snell 二进制、配置和服务
#
# v1.9.0-dev35:
#   - Alpine 3.21 CI 实测确认 Surge 官方 Snell v5.0.1 在 gcompat 下无法启动（Not a valid dynamic program）
#   - Alpine 协议/组件菜单正式关闭 Snell v5，全部组件升级自动跳过 Snell
#   - 坚持仅使用 Surge 官方 snell-server：不注入第三方 glibc、不改用非官方实现
#   - Debian / Ubuntu 的 Snell v5 路径保持不变；完全卸载仍兼容清理早期 dev 版本可能留下的 Alpine Snell 文件
#
# v1.9.0-dev33:
#   - 增加 sing-box 安装 ownership 保护，拒绝覆盖服务器预先存在的非 vps-bootstrap sing-box
#   - 旧版 vps-bootstrap 通过 legacy user marker / 状态 / Alpine runtime 自动认领迁移，不影响升级
#   - 完全卸载只有确认 sing-box 属于本项目时才停止并删除通用 sing-box 二进制、配置和服务
#
# v1.9.0-dev32:
#   - 修复服务账号 ownership：仅本脚本新建的 sing-box / Xray / Realm / Snell 用户与组才写 managed marker
#   - 完全卸载仅删除有对应 managed marker 的用户/组，避免误删服务器预先存在的同名账号
#   - Snell 不再因“用户由脚本创建”而无条件删除可能预先存在的 snell 组
#
# v1.9.0-dev31:
#   - 明确“完全卸载”边界：协议核心/服务/运行文件清零，用户主动系统设置默认保留
#   - 卸载前明确提示 BBR、DNS、SSH 端口、IPv4/IPv6 地址优先级不会自动回滚
#   - 避免卸载脚本自动恢复系统设置导致 SSH 失联、DNS 变化或用户调优被意外撤销
#
# v1.9.0-dev30:
#   - 完全卸载补齐 /usr/local/bin/ss2022.bak、OpenRC PID 与 TG-BOT lockdir 清理
#   - IPv6-only DNS marker 在卸载结束前无条件移除；无法自动恢复 DNS 时给出明确提示
#   - 仅清理脚本自身运行残留，不自动回滚用户主动设置的 BBR / SSH / DNS 管理项
#
# v1.9.0-dev29:
#   - 修复 WARP 中途安装失败后完全卸载可能遗留 Cloudflare apt 源/keyring 的问题
#   - WARP managed marker 成为清理主判断；warp-cli 缺失时仍清理脚本创建的软件源与标记
#   - warp-cli 仅用于可选 disconnect/registration delete，不再阻断卸载闭环
#
# v1.9.0-dev28:
#   - IPv6-only 不再改写 /etc/apt/mirrors/debian.list 与 debian-security.list
#   - APT 仅通过独立 99force-ipv6 配置强制 IPv6，切回 IPv4/双栈时可直接删除
#   - 保留管理员原有 Debian/Ubuntu 镜像选择，消除不可逆镜像修改
#
# v1.9.0-dev27:
#   - 移除 IPv6-only 初始化对 /etc/hosts 中 github / ghproxy / danwin 记录的无条件删除
#   - 避免误删用户自定义 hosts、内网映射或第三方加速记录
#   - IPv6-only 仅检测 DNS/连通性，不再修改非本脚本拥有的 hosts 内容
#
# v1.9.0-dev26:
#   - 修复完全卸载未停用/删除 TG-BOT systemd timer/service 的残留
#   - Debian/Ubuntu 卸载时先 disable --now ss2022-tg-monitor.timer，再删除对应 service/timer 单元
#   - OpenRC crond 路径保持原有仅删除本项目 cron 条目的行为，不影响系统其他 cron 任务
#
# v1.9.0-dev25:
#   - 收口 v1.9 当前状态文案：移除 Alpine “dev1 首批开放”等过期提示
#   - Alpine 启动提示改为当前 OpenRC 支持范围，并明确 Snell 运行时自检与 WARP 官方客户端限制
#   - 不改变协议、路由、服务器工具或测试业务逻辑
#
# v1.9.0-dev24:
#   - 增加 SS2022_LIB_ONLY 测试加载模式，CI 可 source 全部函数而不进入交互主菜单
#   - 新增 Alpine 3.21 / OpenRC smoke test：平台识别、四核心服务生成、runlevel、PID 与完全卸载闭环
#   - 正常交互运行路径保持不变；测试加载模式仅由 CI 显式启用
#   - 修复 Alpine /etc/os-release 缺少 ID_LIKE 时严格模式读取未定义变量的问题
#
# v1.9.0-dev23:
#   - Snell v5 接入 systemd/OpenRC 统一服务抽象，Alpine 菜单正式开放运行时自检入口
#   - Alpine 仅使用系统仓库 gcompat/libstdc++/libgcc 兼容官方 snell-server，不注入第三方 glibc、不改用非官方实现
#   - 官方二进制下载/SHA256 校验后立即运行时自检；兼容失败则拒绝启动并输出 ldd/gcompat 诊断
#   - Snell 用户创建、PID、状态、日志、重启、回滚、删除、组件管理与完全卸载完成 OpenRC 适配
#   - OpenRC Snell 使用 supervise-daemon、独立非 root 用户、独立日志与 ambient CAP_NET_BIND_SERVICE，不修改官方二进制文件 capability
#
# v1.9.0-dev22:
#   - 修复 Alpine/OpenRC 完全卸载未停用 ss2022-ip-family 服务的问题
#   - 完全卸载补齐 Xray / Realm / IP-family 的 OpenRC init.d 服务脚本清理
#   - 保持 TG-BOT 仅删除本项目 crond 任务，不停止或修改系统其他 cron 任务
#
# v1.9.0-dev21:
#   - 修复 Realm 规则测试在 Alpine/OpenRC 下仍直接调用 systemctl 的残留
#   - Realm 服务状态统一使用 service_is_active() 抽象层
#   - Realm 配置页根据当前 init 正确显示 systemd 或 OpenRC 服务信息
#
# v1.9.0-dev20:
#   - 修复 systemd 服务状态抽象递归：service_is_active() 现在正确调用 systemctl is-active
#   - 避免 Debian/Ubuntu 下仪表盘、组件升级与服务状态判断进入递归调用
#
# v1.9.0-dev19:
#   - 服务器测试菜单收敛为三个入口：IP质量、三网逐跳回程、平台流媒体AI通信软件解锁测试
#   - 流媒体 / AI / 通信软件合并为一次测试流程，只选择一次地址族
#   - 流媒体地区选择后依次执行 RegionRestrictionCheck、UnlockTests AI-only 与通信软件可达性检测
#   - 保留三个检测模块各自成熟实现，不强行依赖单一万能上游
#
# v1.9.0-dev18:
#   - 修正回程测试定位：核心改为“逐跳 traceroute”，不再以线路分类汇总表作为主结果
#   - 回程上游切换为 nxtrace/NTrace-core（NextTrace）
#   - 固定测试北京 / 上海 / 广州 × 电信 / 联通 / 移动，共 9 条线路/地址族
#   - 每条线路使用 TCP/80，逐跳显示 IP / ASN / 地区 / 延迟，最大 30 跳
#   - IPv4+IPv6 / 仅 IPv4 / 仅 IPv6 继续独立选择
#   - NextTrace 使用官方 Release tiny 二进制，SHA256 校验后临时执行，用完删除
#
# v1.9.0-dev17:
#   - 回程路由从 backtrace legacy 终端模式切换到 backtrace.routes/v1 结构化报告
#   - 增加 IPv4+IPv6 / 仅 IPv4 / 仅 IPv6 地址族选择，与其他服务器测试保持一致
#   - 每个国内运营商目标默认并发探测 3 次，输出线路分类、确认度与成功次数
#   - 避免 legacy 模式自身 ipinfo.io / PreCheck / BGP 展示逻辑干扰回程结果
#   - 双栈时一次生成结构化报告，再分别渲染 IPv4 / IPv6，避免重复执行整套旧测试
#
# v1.9.0-dev16:
#   - 流媒体检测上游从 oneclickvirt/UnlockTests 切换为 1-stream/RegionRestrictionCheck
#   - 通用流媒体恢复原生 YouTube Premium，并保留 Netflix / Disney+ / Prime Video / Spotify / Google 等
#   - 上游作为临时函数库执行：通用平台只跑一次，再追加所选地区；AI 函数不会在流媒体模块调用
#   - 保留台湾/香港/日本/韩国/北美/南美/欧洲/非洲/东南亚/大洋洲/体育与自定义多地区组合
#   - 上游固定到已验证 commit，并使用 Git blob SHA 校验；执行完成后删除临时文件
#
# v1.9.0-dev15:
#   - 修复通用流媒体整组无输出：白名单误用了 UnlockTests 不存在的 YoutubePremium 检测名
#   - 通用流媒体改用已核对的上游函数短名：Netflix / NetflixCDN / DisneyPlus / PrimeVideo / Youtube / YoutubeCDN / GoogleSearch / GooglePlayStore / Apple
#   - 避免单个无效平台名触发 RunNamedTests 整组失败，恢复 Netflix / Google / Disney+ / Prime Video 等通用检测输出
#
# v1.9.0-dev14:
#   - 流媒体解锁测试增加 IPv4 / IPv6 各自出口 IP 与出口国家/地区显示
#   - 出口地区与平台自身 Region 分开显示：前者表示 VPS 出口地，后者表示平台识别/解锁区服
#   - 通信软件与流媒体复用同一套 Cloudflare trace 出口地区识别逻辑
#
# v1.9.0-dev13:
#   - 通信软件测试增加 IPv4 / IPv6 各自出口 IP 与出口国家/地区显示
#   - 出口地区使用 Cloudflare trace 的 loc 国家代码，不需要 API Token
#   - Telegram / WhatsApp / Signal / Discord 继续只表示网络可达性，不伪装成流媒体“区服解锁”
#
# v1.9.0-dev12:
#   - 流媒体与 AI 检测彻底拆分；不再使用会混入 AI 平台的“跨国平台”作为流媒体默认入口
#   - 流媒体固定增加 Netflix、YouTube、Disney+、Amazon Prime Video、Google、Apple 等通用平台白名单
#   - 选择欧洲/亚洲等地区时，先输出通用平台，再追加所选地区平台；“全部流媒体”明确排除 AI-only
#   - 新增通信软件网络可达性测试：Telegram、WhatsApp、Signal、Discord
#   - 通信软件按 IPv4 / IPv6 分开检测 DNS、TCP、TLS、HTTPS 可达性，不读取账号或凭据
#
# v1.9.0-dev11:
#   - 流媒体 / 区域解锁测试新增地区选择，不再固定扫描“全部平台”
#   - 地区菜单覆盖跨国、台湾、香港、日本、韩国、北美、南美、欧洲、非洲、东南亚、大洋洲、体育与全部平台
#   - 支持自定义多地区组合，并转换为 UnlockTests 官方 -region 参数
#   - 流媒体测试新增地址族选择：IPv4+IPv6 / 仅 IPv4 / 仅 IPv6
#   - AI 测试同样新增地址族选择，便于单独验证 IPv4/IPv6 AI 解锁状态
#   - 默认流媒体范围改为“跨国平台”，避免一次输出所有区域造成结果过长
#
# v1.9.0-dev10:
#   - 服务器测试统一改为跨发行版零依赖 Go 测试组件，Debian/Ubuntu 与 Alpine/OpenRC 共用同一条路径
#   - IP 质量测试替换旧 IP.Check.Place 入口，改用 oneclickvirt/securityCheck，避免旧入口配额/网页异常
#   - 回程路由替换 AutoTrace Shell 依赖，改用 oneclickvirt/backtrace，并自动覆盖可用 IPv4 / IPv6
#   - 流媒体与 AI 测试统一使用 oneclickvirt/UnlockTests；流媒体使用全部平台，AI 使用 AI-only
#   - 第三方测试二进制通过 GitHub Release API 获取官方 asset digest，并在执行前强制 SHA256 校验
#   - 测试组件只落到 /tmp，用后即删；不写系统服务、不修改协议配置、不长期安装第三方测试程序
#
# v1.9.0-dev9:
#   - Alpine / OpenRC 服务器管理工具由精简预览升级为完整菜单
#   - Swap / BBR / DNS / 时区 / SSH / 端口释放 / TG-BOT 流量监控完成 Alpine 适配
#   - IPv4 / IPv6 协议族硬关闭新增 OpenRC+nftables 持久化，保留 SSH 地址族安全保护与回滚
#   - 端口释放支持识别 systemd 或 OpenRC 服务；OpenRC 通过 PID 文件映射服务，无法识别时仍保留安全进程模式
#   - TG-BOT 在 systemd 使用 timer，在 Alpine/OpenRC 使用 root crond 每分钟任务；不停止或接管系统其他 cron 任务
#   - SSH 新端口支持 systemd/OpenRC reload，并兼容没有 sshd_config.d Include 的 Alpine 配置
#   - Alpine/musl 明确禁用无效的 /etc/gai.conf 地址优先级修改，业务地址族仍由现有分流规则控制
#
# v1.9.0-dev8:
#   - Alpine / OpenRC 开放 VLESS Reality（独立 Xray-core）与 Realm 端口转发
#   - Xray 新增 OpenRC 服务、非 root 用户、独立日志、低端口 capability 与安全重启/回滚
#   - Realm 继续使用官方 musl 资产，并新增 OpenRC 服务、非 root 用户、独立日志与低端口 capability
#   - Realm 配置权限统一修正为 root:服务组 0640，避免非 root 服务无法读取 config.json
#   - VLESS / Realm 的状态、日志、启动、停止、重启与卸载统一走 systemd/OpenRC 服务抽象
#   - Alpine 组件版本管理开放 Xray-core 与 Realm；Snell v5 继续暂缓
#
# v1.9.0-dev7:
#   - 修正“IPv4 / 双栈”旧菜单语义：0.0.0.0 只作为 IPv4 入站，不再误标为双栈
#   - SS2022 / ShadowTLS 新增真正的 IPv4 + IPv6 双栈入站模式，监听 :: 并要求 bindv6only=0
#   - 双栈模式部署前同时验证公网 IPv4、公网 IPv6 与内核 IPv4-mapped IPv6 监听能力
#   - 双栈节点自动保存 IPv4 / IPv6 两个服务器地址
#   - SS2022 / ShadowTLS 部署成功和“查看节点配置”时同时输出 IPv4 节点与 IPv6 节点
#   - IPv6 URI 自动使用方括号格式；IPv4/IPv6 两个节点共用同一端口、密钥与服务端实例
#
# v1.9.0-dev6:
#   - 修复 Alpine 3.21 apk-tools v2 无法读取上游 apk mkpkg 生成的 APK v3，导致 IO ERROR
#   - Alpine 改为 gcompat + sing-box 官方标准 Linux release 归档，不混用 Alpine edge 仓库
#   - 完整保留 sing-box 与 libcronet.so，避免仅复制单一二进制破坏官方运行时布局
#   - Alpine 运行时固定在 /usr/local/lib/ss2022/sing-box-runtime，/usr/local/bin/sing-box 仅作为安全包装入口
#   - capability 施加到真实 sing-box 二进制，并在设置前后分别做执行验证
#   - Debian / Ubuntu 安装路径保持不变
#
# v1.9.0-dev5:
#   - Alpine sing-box 安装切换为官方原生 .apk 资产，不再直接复制 Linux tar 包二进制
#   - x86_64 / aarch64 分别固定官方 Alpine APK SHA256，并由 apk 安装其运行依赖
#   - APK 安装成功后先验证 /usr/bin/sing-box，再复制到项目固定路径并设置低端口能力
#   - 新增 Alpine sing-box 包管理标记，后续彻底卸载时只清理由本脚本安装的 sing-box 包
#   - Debian / Ubuntu 继续使用原有 tar.gz + SHA256 安装路径，不受影响
#
# v1.9.0-dev4:
#   - 修复 Alpine 下载了 glibc/通用 Linux sing-box 后无法执行的问题
#   - Alpine x86_64 / arm64 改用 sing-box 官方 musl 构建，并固定对应官方 SHA256
#   - Debian / Ubuntu 继续使用原有 Linux 构建，不改变 v1.8.1 稳定路径
#   - sing-box 安装后执行失败时增加 Alpine ABI 提示，便于区分架构/动态链接器问题
#
# v1.9.0-dev3:
#   - 修复 Alpine/OpenRC 时间同步策略：不再强制以 chronyd 启动成功作为部署前提
#   - 新增 HTTPS Date 时钟偏差校验；当前系统时间已在安全范围内时直接继续部署
#   - Alpine 优先复用现有 chronyd / BusyBox ntpd / openntpd，避免重复安装时间守护进程
#   - 无可用时间服务时优先启用 Alpine 自带 BusyBox ntpd；失败再回退 chrony
#   - 时间同步失败时保留完整 OpenRC / ntpd / chronyd 诊断，不再误判“服务未运行=时钟一定不安全”
#
# v1.9.0-dev2:
#   - 修复 Alpine 部署前置阶段失败后界面立即清屏，导致错误原因不可见的问题
#   - SS2022 / ShadowTLS 增加“环境初始化 / sing-box 核心 / 端口参数”三阶段提示
#   - 环境初始化或核心安装失败时停留在错误页面并显示失败阶段，不再直接返回协议菜单
#   - Alpine chrony 启动/同步失败时追加 OpenRC 服务状态与 chronyc tracking
#   - Alpine setcap / OpenRC 服务注册失败时输出明确错误
#
# v1.9.0-dev1:
#   - 启动 Alpine / OpenRC 适配主线；Debian / Ubuntu + systemd 行为保持兼容
#   - 新增操作系统、init 与包管理器抽象：Debian/Ubuntu + systemd + apt，Alpine + OpenRC + apk
#   - 新增统一服务控制接口，首批覆盖 sing-box 的启动、停止、重启、状态、PID 与日志
#   - SS2022 / SS2022 + ShadowTLS v3 首批接入 OpenRC；Alpine 使用独立 init.d 服务并保持非 root 运行
#   - Alpine 基础依赖、chrony 时间同步、IPv6-only 环境与 IPv6 Keepalive 首批适配
#   - Alpine dev1 暂不开放 VLESS Reality、Snell v5、Realm、WARP 与完整服务器管理，避免未验证功能误操作
#   - 本版本为开发预览，需 Alpine VPS 实机验证后再继续扩大支持范围
#
# v1.8.1 Release:
#   - 正式发布 v1.8.1，基于已实机验证的 v1.8.1-dev10 收口，不引入新的业务逻辑
#   - 修复 sing-box 1.13.20 local DNS / prefer_go 兼容问题，并保留安全迁移与失败回滚
#   - 完善 IPv6-only、双栈与 WARP 补充地址族场景下的落地节点接入和出口测试
#   - 新增 IPv4 / IPv6 全局业务出口、应用级地址族分流以及可逆协议族关闭 / 恢复
#   - 新增应用地址族一键出口测试，已完成 YouTube 指定 IPv6 的实例验证
#   - 候选脚本采用版本化文件名并由 GitHub Actions 自动校验、晋级与清理
#
# v1.8.1-dev10:
#   - 应用 IPv4 / IPv6 分流新增“一键地址族出口测试”，无需手工安装 tcpdump
#   - 测试会读取应用当前规则、全局地址族与实际出口，计算最终生效的 IPv4 / IPv6 策略
#   - DIRECT / WARP / Shadowsocks / SOCKS5 落地均复用现有出口测试链路，直接回显最终出口 IP
#   - 应用固定 IPv4 / IPv6 时验证对应地址族；双栈/默认模式会分别探测 IPv4 与 IPv6 可用性
#   - 落地节点场景验证的是落地后的最终业务出口地址族，不把“主 VPS -> 落地”的接入地址族混为业务出口
#
# v1.8.1-dev9:
#   - 服务器管理新增统一 IPv4 / IPv6 管理：地址优先级、业务出口地址族、应用地址族分流、协议族关闭/恢复
#   - 新增全局业务出口：双栈 / 仅 IPv4 / 仅 IPv6；仅影响 vps-bootstrap 承载的分流业务流量
#   - 应用地址族复用现有 OpenAI / Netflix / YouTube / Google / Telegram / MyTVSuper / Apple TV+ / TikTok 规则库
#   - 应用可独立指定 默认 / 仅 IPv4 / 仅 IPv6；未单独指定时跟随全局业务出口地址族
#   - 新增可逆 IPv4 / IPv6 公网关闭：保留地址配置，以独立 nftables 表阻断指定协议族并通过 systemd 持久化
#   - 关闭当前 SSH 所使用的地址族会被拒绝；恢复双栈只删除本脚本自己的 nftables 规则
#
# v1.8.1-dev8:
#   - 修复 sing-box 1.13.20 local DNS 在部分精简系统中依赖 systemd-resolved / resolve1 导致解析异常
#   - 新生成的 local-dns 默认写入 prefer_go:true，优先使用 Go resolver
#   - 老用户启动新版脚本时自动检测已有 local-dns；缺少 prefer_go:true 时先生成候选配置并执行 sing-box check
#   - 候选配置校验通过后才替换；替换/重启失败自动回滚，且保持升级前服务运行状态
#
# v1.8.1-dev7:
#   - 修复双栈落地服务器域名可能优先拨号 IPv6 导致超时
#   - 双栈落地优先使用 VPS 原生 IPv4，其次原生 IPv6，再考虑 WARP
#   - Xray 使用 sockopt.domainStrategy 控制代理服务器域名地址族
#   - sing-box 使用 domain_strategy 控制代理服务器域名地址族
#   - 测试与正式分流统一使用相同的落地服务器接入地址族
#
# v1.8.1-dev6:
#   - 拆分落地节点地址族识别结果，不再把“双栈”和“无法确定”混为 default
#   - A + AAAA 同时存在时明确显示“IPv4 + IPv6 双栈”
#   - DNS 无法明确判断地址族时显示“地址族无法确定”
#
# v1.8.1-dev5:
#   - Shadowsocks 落地测试增加双检测站容错，避免单一 IP 查询站超时造成假失败
#   - ipify 失败后自动尝试 ident.me；IPv4 / IPv6 分别使用对应专用入口
#
# v1.8.1-dev4:
#   - 修复 dev3 IPv6-only 落地测试请求未进入 Xray SOCKS 入站的问题
#   - curl 仅连接本地 SOCKS；IPv6 目标解析交由 Xray ForceIPv6 / sing-box 处理
#
# v1.8.1-dev3:
#   - 修复“原生 IPv4 + WARP 补 IPv6”环境无法连接 IPv6-only 落地节点
#   - IPv6-only 落地在无原生 IPv6 时自动以 WARP 作为节点接入链路
#   - Xray 使用 dialerProxy，sing-box 使用 detour；测试与正式分流配置保持一致
#   - IPv4-only VPS 通过 WARP IPv6 连接落地后，最终业务出口仍为落地节点
#
# v1.8.1-dev2:
#   - 修复 IPv6-only Shadowsocks 落地节点被“默认地址族”测试误判失败
#   - 落地节点测试会根据节点服务器地址自动识别 IPv4-only / IPv6-only / 双栈
#   - IPv6-only Shadowsocks 测试自动使用 api6.ipify.org + Xray ForceIPv6
#   - 基础出口测试同样按落地节点地址族自动选择测试目标
#
# v1.8.1-dev1:
#   - 修复系统信息无法显示 WARP 补充 IPv6 的问题
#   - IPv6 显示优先使用 VPS 原生 IPv6；无原生 IPv6 时检测 WARP IPv6 出口
#   - WARP IPv6 显示增加“（WARP）”标识，避免与 VPS 原生 IPv6 混淆
#
# v1.8.0 Release:
#   - 正式发布 v1.8.0
#   - 集成 SS2022、SS2022 + ShadowTLS v3、VLESS Reality、Snell v5
#   - 集成 WARP、链式/分流路由、Realm L4 转发、节点管理与组件管理
#   - 集成服务器管理工具、服务器测试工具、TG-BOT 月流量监控与自动关机
#   - 完成端口占用识别与安全释放、自定义 DNS、系统信息增强
#   - 完成脚本自更新版本判断与防降级逻辑
#   - 本正式版基于 v1.8.0-dev29 收口，不再引入新的功能逻辑
#
# v1.8.0-dev29:
#   - 修复脚本自更新检查混用“当前运行脚本”和 /usr/local/bin/ss2022 导致的误判
#   - 更新界面分别显示当前运行版本、系统安装版本、GitHub main 远程版本
#   - 当前运行脚本与远程一致、但系统安装版本落后时，可同步安装到 /usr/local/bin/ss2022
#   - 增加版本新旧比较；GitHub main 比当前运行版本旧时明确提示并拒绝自动降级
#
# v1.8.0-dev28:
#   - “释放指定端口”进入后先显示全部监听端口，便于选择目标端口
#   - 端口输入阶段增加 0=返回，可随时取消释放操作
#
# v1.8.0-dev27:
#   - “查看端口占用”新增“释放指定端口”
#   - 释放前识别监听进程、PID、systemd 服务及 Docker 容器映射
#   - 支持停止服务、停止并禁用服务、停止 Docker 容器、结束监听进程
#   - 当前 SSH 会话所用端口禁止释放，避免远程失联
#   - 直接结束进程优先 SIGTERM；仍未退出时需再次输入 KILL 才执行 SIGKILL
#
# v1.8.0-dev26:
#   - 系统信息内存 / 虚拟内存单位去除 Gi / Mi 中的 i，统一显示 G / M
#   - 系统信息入站 / 出站流量改为按自然月累计
#   - 月流量状态持久化到 /etc/ss2022，VPS 重启后继续累计
#   - 每月 1 日自动进入新的统计周期
#
# v1.8.0-dev25:
#   - 系统信息页面将“主机名”移动到第一行显示
#
# v1.8.0-dev24:
#   - 系统信息运行时间统一改为“X 天”，不再显示 weeks
#   - 系统信息增加公网流量入站 / 出站累计
#   - 系统信息增加 IP 地理位置（国家 / 地区 / 城市）
#   - “根分区”更名为“硬盘占用”，“Swap”更名为“虚拟内存”
#   - TCP 拥塞算法与 qdisc 合并显示为“网络算法”
#   - 系统信息底部增加主机名
#
# v1.8.0-dev23:
#   - 系统信息增加 CPU 当前平均频率显示
#   - 删除“修改主机名”工具项
#   - 服务器重启改为输入 REBOOT 明文确认，避免误触
#   - DNS 管理增加自定义 DNS，支持厂商解锁 DNS 与多个 IPv4/IPv6 地址
#   - TG-BOT 自动关机阈值独立配置，默认 95%，不再写死 100%
#   - AI 工具测试切换到 oneclickvirt/ecs 使用的 UnlockTests AI-only 模块
#   - AI 测试临时下载对应架构二进制，测试后删除，不常驻安装
#
# v1.8.0-dev22:
#   - 服务器管理工具新增 TG-BOT 月流量监控 / 分级预警 / 可选自动关机
#   - 流量统计状态持久化，VPS 重启后累计值不清零；支持自定义每月重置日
#   - 端口占用查看增强：协议 / 监听地址 / PID / 进程，Docker 环境显示容器端口映射
#   - 系统信息新增公网 IPv4 / IPv6、IP 性质、ISP/ASN、IP 危险性评分
#   - IP 性质使用轻量 IP 元数据判断；IP 危险性优先显示 Scamalytics 0-100 风险分
#   - 服务器管理工具菜单重新排序，把日常高频项目放在前面
#
# v1.8.0-dev21:
#   - 完善“服务器管理工具”菜单，参考 kejilion.sh 常用系统工具但按本项目安全策略重写
#   - 新增系统信息、系统更新/清理、Swap、BBR、DNS、IPv4/IPv6 优先级、端口占用
#   - 新增时区、SSH 端口安全新增、主机名修改、服务器重启
#   - DNS 不锁死 resolv.conf；systemd-resolved 使用独立 drop-in，可恢复
#   - Swap 仅管理 /swapfile，不清理服务器已有其他 Swap
#   - BBR 仅启用当前内核已支持的原生 BBR，不自动更换内核
#   - SSH 新端口部署保留现有端口，先 sshd -t 校验，再 reload，降低远程失联风险
#
# v1.8.0-dev20:
#   - 修复服务器测试工具对第三方脚本 exit code 的误判
#   - IP质量 / 流媒体 / AI 测试先下载到临时文件，再执行，下载失败与脚本运行结果分离
#   - 第三方检测脚本完成后即使返回非 0，也不再额外显示“执行失败”
#   - AutoTrace 同步取消对第三方返回码的二次错误判定
#
# v1.8.0-dev19:
#   - 四种协议节点支持自定义节点名称，直接回车使用原默认名称
#   - 节点名称保存到 /etc/ss2022/state.json，并用于 URI / Surge / Loon / Mihomo / 二维码参数
#   - 已部署旧节点可在“查看节点配置 -> 修改节点名称”中直接改名，无需重装
#   - state.json 更新改为字段合并，修改端口/地址/SNI/密钥时不会丢失自定义节点名称
#
# v1.8.0-dev18:
#   - 正式接入服务器测试管理：IP 质量 / 回程路由 / 流媒体解锁 / AI 工具
#   - IP 质量使用 IP.Check.Place
#   - 回程路由使用 Chennhaoo/AutoTrace
#   - 流媒体解锁使用 1-stream/RegionRestrictionCheck
#   - AI 工具使用 adsorgcn/vpscheck，仅运行 AI 服务检测（-r 5）
#
# v1.8.0-dev17:
#   - WARP 出口模式菜单固定提供：仅 IPv4 / 仅 IPv6 / IPv4+IPv6 双栈
#   - IPv4-only VPS 默认推荐“仅 WARP IPv6”，但仍允许用户主动选择“仅 WARP IPv4”
#   - IPv6-only VPS 默认推荐“仅 WARP IPv4”，但仍允许用户主动选择“仅 WARP IPv6”
#   - 双栈 VPS 默认推荐 WARP 双栈；三种模式底层规则、状态页与测试逻辑保持一致
#
# v1.8.0-dev16:
#   - 修正 dev15 仅“推荐”补全地址族但仍同时暴露 WARP IPv4/IPv6 的问题
#   - WARP 安装/配置时明确选择：仅 IPv6 / 仅 IPv4 / 双栈
#   - IPv4-only VPS 默认推荐“仅 WARP IPv6”；IPv6-only VPS默认推荐“仅 WARP IPv4”
#   - 单地址族模式下，分流规则强制使用所选地址族，另一地址族始终保持 DIRECT
#   - 单地址族 WARP 不允许设为全局默认出口，避免未分类流量误走 WARP
#   - 状态页和出口测试只显示/测试当前启用的 WARP 地址族
#
# v1.8.0-dev15:
#   - WARP Local Proxy 增加原生 IPv4 / IPv6 自动检测与双栈补全提示
#   - IPv4-only VPS 推荐 DIRECT 保留原生 IPv4、WARP 补 IPv6
#   - IPv6-only VPS 推荐 DIRECT 保留原生 IPv6、WARP 补 IPv4
#   - 双栈 VPS 将 WARP 作为可选额外出口，不接管系统默认路由
#   - WARP 状态页分别显示 DIRECT/WARP 的 IPv4、IPv6 可用性与出口 IP
#   - 分流规则选择 WARP 时，IP 地址族默认推荐当前缺失的协议族
#   - 若将 WARP 设为全局默认出口，在“补全模式”下增加明确警告确认
#
# v1.8.0-dev14:
# - Shadowsocks 落地导入不再由 Bash 强制校验 SS2022 Key/Base64 长度；保留解析后的原始 password。
# - SS2022 落地在 VLESS/Xray 链路中优先使用 Xray 原生 Shadowsocks outbound。
# - sing-box 本地 Bridge 仅保留给 Xray 不支持、但 sing-box 支持的标准/Legacy Shadowsocks 算法。
# - 落地节点测试与分流出口测试按实际核心能力选择 Xray 或 sing-box。
#
# v1.8.0-dev13:
#   - 修复 SS2022 EIH / 多用户落地密码被误判为 Key 长度非法
#   - 支持 iPSK:uPSK 与多级 iPSK:...:uPSK 组合密码
#   - 每段 PSK 独立校验算法要求的字节长度
#   - 兼容 Base64URL / 缺失 padding，并规范化为标准 Base64 后写入配置
#
# 版本主线:
#   v1.7.0       四协议稳定基线
#   v1.8.0-dev1  服务端分流
#   v1.8.0-dev2  Realm L4 转发
#   v1.8.0-dev3  协议/组件/卸载菜单重构
#   v1.8.0-dev4  代码审计、瘦身与结构化
#   v1.8.0-dev5  标准 Shadowsocks 落地节点
#   v1.8.0-dev6  菜单术语整理 / 协议运维边界
#   v1.8.0-dev7  服务器管理 / 测试菜单定型
#   v1.8.0-dev8  GitHub 脚本自更新
#   v1.8.0-dev9  主菜单三段式定型
#   v1.8.0-dev10 标准 Shadowsocks 扩展算法 + Xray/sing-box 按需 Bridge
#   v1.8.0-dev11 ss:// 导入自动识别标准 SS / SS2022
#   v1.8.0-dev12 落地节点 Shadowsocks 入口合并
#   v1.8.0-dev13 SS2022 EIH 多 PSK 导入兼容
#   v1.8.0-dev14 SS2022 原始密码透传 / Xray 原生直连
#   v1.8.0-dev15 WARP IPv4/IPv6 双栈补全
#   v1.8.0-dev16 WARP 单地址族出口强制（IPv6-only / IPv4-only / 双栈）
#   v1.8.0-dev17 WARP 三种出口模式固定可选 / 按 VPS 网络自动推荐
#   v1.8.0-dev18 服务器测试工具正式接入
#   v1.8.0-dev19 协议节点自定义名称 / 旧节点在线改名
#   v1.8.0-dev20 第三方测试脚本返回码误判修复
#   v1.8.0-dev21 服务器管理工具轻量化完善
#   v1.8.0-dev22 TG-BOT 流量预警 / 端口占用增强 / IP 信息增强
#   v1.8.0-dev23 工具菜单实测收口 / AI 测试替换
#   v1.8.0-dev24 系统信息展示优化
#   v1.8.0-dev25 系统信息主机名置顶
#   v1.8.0-dev26 系统信息月流量统计 / 内存单位优化
#   v1.8.0-dev27 端口占用释放工具
#   v1.8.0-dev28 端口释放交互优化
#   v1.8.0-dev29 脚本自更新版本判断修复
#   v1.8.0 正式发布
#   v1.8.1-dev1 系统信息 WARP IPv6 显示修复
#   v1.8.1-dev2 IPv6-only 落地测试修复
#   v1.8.1-dev3 WARP 接入 IPv6-only 落地修复
#   v1.8.1-dev4 IPv6-only 落地测试 SOCKS 调用修复
#   v1.8.1-dev5 落地测试多检测站容错
#   v1.8.1-dev6 落地地址族识别文案拆分
#   v1.8.1-dev7 双栈落地服务器拨号地址族修复
#   v1.8.1-dev8 sing-box local DNS prefer_go 安全迁移
#   v1.8.1-dev9 IPv4 / IPv6 全局与应用级地址族管理
#   v1.8.1-dev10 应用地址族一键出口测试 / YouTube IPv6 实例验证
#   v1.8.1 正式发布
#   v1.9.0-dev1 Alpine / OpenRC 基础兼容层 / SS2022 + ShadowTLS 首批适配
#   v1.9.0-dev2 Alpine 部署前置阶段诊断增强
#   v1.9.0-dev3 Alpine/OpenRC 时间同步策略修复
#   v1.9.0-dev4 Alpine sing-box musl 构建修复
#   v1.9.0-dev5 Alpine sing-box 原生 APK 安装
#   v1.9.0-dev6 Alpine 3.21 gcompat + 完整 release 归档兼容
#   v1.9.0-dev7 SS2022/ShadowTLS IPv4+IPv6 双栈入站 / 双节点输出
#   v1.9.0-dev8 Alpine VLESS Reality / Realm OpenRC
#   v1.9.0-dev9 Alpine/OpenRC 服务器管理完整适配
#   v1.9.0-dev10 跨发行版服务器测试组件重构
#   v1.9.0-dev11 流媒体地区选择 / IPv4+IPv6 独立检测
#   v1.9.0-dev12 流媒体/AI拆分 / 通用平台 / 通信软件检测
#   v1.9.0-dev13 通信软件出口地区识别
#   v1.9.0-dev14 流媒体出口地区识别
#   v1.9.0-dev15 修复通用流媒体白名单
#   v1.9.0-dev16 流媒体上游切换 RegionRestrictionCheck
#   v1.9.0-dev17 回程路由结构化检测
#   v1.9.0-dev18 三网逐跳回程 NextTrace
#   v1.9.0-dev19 合并平台流媒体AI通信软件解锁测试
#   v1.9.0-dev20 修复 systemd 服务状态递归
#   v1.9.0-dev21 修复 Realm OpenRC 状态残留
#   v1.9.0-dev22 修复 OpenRC 完全卸载残留
#   v1.9.0-dev23 Snell v5 Alpine/OpenRC 运行时自检适配
#   v1.9.0-dev24 Alpine/OpenRC CI smoke test
#   v1.9.0-dev25 v1.9 支持状态文案收口
#   v1.9.0-dev26 修复 TG-BOT systemd 完全卸载残留
#   v1.9.0-dev27 禁止 IPv6-only 误删用户 hosts
#   v1.9.0-dev28 IPv6-only 不再改写 APT 镜像
#   v1.9.0-dev29 修复 WARP 异常安装卸载残留
#   v1.9.0-dev30 完全卸载文件残留收口
#   v1.9.0-dev31 明确完全卸载系统设置保留边界
#   v1.9.0-dev32 服务用户/组 ownership 保护
#   v1.9.0-dev33 sing-box 安装 ownership 保护
#   v1.9.0-dev34 Realm 单独卸载 ownership 收口
#   v1.9.0-dev35 Alpine Snell 官方二进制兼容性结论收口
#   v1.9.0-dev36 Snell 安装 ownership 保护
#   v1.9.0-dev37 完全卸载临时/备份残留与 WARP 失败路径收口
#   v1.9.0-dev38 Snell 候选文件与 SSH 事务备份残留收口
#   v1.9.0-dev39 IPv6 Keepalive systemd ownership 收口
#   v1.9.0-dev40 proxy 快捷命令 ownership 收口
#   v1.9.0-dev41 APT ForceIPv6 / WARP 仓库 ownership 收口
#   v1.9.0-dev42 sing-box / Snell 配置目录 ownership 收口
#   v1.9.0-dev43 proxy 展示与安装文档 ownership 一致性收口
#
# 注意: v1.9.0 为稳定正式版；Alpine 3.21 上 Snell v5 与 Cloudflare WARP 仍受官方组件兼容性限制。
# ==============================================================================
# v1.9.2-dev1:
#   - 集成官方 DDNS-go 到 IPv4/IPv6 管理子菜单；官方 SHA256 验证、服务归属隔离和升级回滚。
#   - 默认管理界面仅监听本机；安装路径独立于工具箱完全卸载清理目录。
#   - 尚未通过 VPS 真实 DNS 记录更新验收；正式稳定版本维持 v1.9.1。
# [01] 常量与路径
# v1.9.2-dev2:
#   - Reality 回落滥用防护候选：原生均衡/严格/关闭三档，均衡随机参数、可选随机高位端口及内置验收，不改变既有节点身份或分流。
#   - SNI 候选复用社区名单、官方 CDN 网段识别与同 ASN 优先；尚待真实 Xray 与 VPS 验收。
# v1.9.2-dev3: HY2 本地证书、SHA-256 指纹及 NAT 公网端口导出。
# v1.9.2-dev4: HY2 新签默认 10 年，旧节点可确认换证并切回上一张证书。
SCRIPT_VERSION="v1.9.2-dev4"
# ----------------------------- 脚本自更新 --------------------------------------
SCRIPT_UPDATE_URL="https://raw.githubusercontent.com/Jackyhuang83/vps-bootstrap/main/ss2022.sh"
SCRIPT_INSTALL_PATH="/usr/local/bin/ss2022"
SCRIPT_PROXY_LINK="/usr/local/bin/proxy"
SCRIPT_BACKUP_PATH="/usr/local/bin/ss2022.bak"
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
PLAIN='\033[0m'
PLATFORM_OS=""
PLATFORM_INIT=""
PLATFORM_PKG=""
PLATFORM_NAME=""
SINGBOX_OPENRC_SERVICE="/etc/init.d/sing-box"
SINGBOX_OPENRC_PID="/run/sing-box.pid"
SINGBOX_OPENRC_LOG="/var/log/ss2022/sing-box.log"
IPV6_KEEPALIVE_SYSTEMD_SERVICE_NAME="ss2022-ipv6-keepalive"
IPV6_KEEPALIVE_SYSTEMD_SERVICE="/etc/systemd/system/${IPV6_KEEPALIVE_SYSTEMD_SERVICE_NAME}.service"
IPV6_KEEPALIVE_SYSTEMD_TIMER="/etc/systemd/system/${IPV6_KEEPALIVE_SYSTEMD_SERVICE_NAME}.timer"
IPV6_KEEPALIVE_LEGACY_SERVICE="/etc/systemd/system/ipv6-keepalive.service"
IPV6_KEEPALIVE_LEGACY_TIMER="/etc/systemd/system/ipv6-keepalive.timer"
IPV6_KEEPALIVE_OPENRC_SERVICE="/etc/init.d/ss2022-ipv6-keepalive"
IPV6_KEEPALIVE_HELPER="/usr/local/lib/ss2022/ipv6-keepalive.sh"
# ----------------------------- sing-box ---------------------------------------
SINGBOX_BIN="/usr/local/bin/sing-box"
SINGBOX_CONF_DIR="/etc/sing-box"
SINGBOX_CONF="${SINGBOX_CONF_DIR}/config.json"
SINGBOX_DIR_MARKER="/etc/ss2022-singbox-dir-managed"
SINGBOX_SERVICE="/etc/systemd/system/sing-box.service"
SINGBOX_USER="sing-box"
SINGBOX_GROUP="sing-box"
SINGBOX_USER_MARKER="/etc/ss2022-singbox-user-managed"
SINGBOX_GROUP_MARKER="/etc/ss2022-singbox-group-managed"
SINGBOX_MANAGED_MARKER="/etc/ss2022-singbox-install-managed"
SINGBOX_ORIGINAL_BACKUP="/usr/local/bin/.ss2022-sing-box-original.bak"
SINGBOX_ORIGINAL_BACKUP_SHA="/etc/ss2022-singbox-original.sha256"
SINGBOX_ALPINE_PKG_MARKER="/etc/ss2022-singbox-apk-managed"
SINGBOX_ALPINE_RUNTIME_DIR="/usr/local/lib/ss2022/sing-box-runtime"
SINGBOX_ALPINE_RUNTIME_BIN="${SINGBOX_ALPINE_RUNTIME_DIR}/sing-box"
SINGBOX_VERSION="1.13.20"
# ----------------------------- Xray (VLESS Reality) ---------------------------
XRAY_VERSION="26.3.27"
XRAY_BIN="/usr/local/lib/ss2022/xray"
XRAY_CONF="/etc/ss2022-xray/config.json"
XRAY_SERVICE_NAME="ss2022-xray"
XRAY_SERVICE="/etc/systemd/system/${XRAY_SERVICE_NAME}.service"
XRAY_USER="ss2022-xray"
XRAY_GROUP="ss2022-xray"
XRAY_USER_MARKER="/etc/ss2022-xray-user-managed"
XRAY_GROUP_MARKER="/etc/ss2022-xray-group-managed"
XRAY_OPENRC_SERVICE="/etc/init.d/${XRAY_SERVICE_NAME}"
XRAY_OPENRC_PID="/run/${XRAY_SERVICE_NAME}.pid"
XRAY_OPENRC_LOG="/var/log/ss2022/${XRAY_SERVICE_NAME}.log"
XRAY_SHA256_AMD64="23cd9af937744d97776ee35ecad4972cf4b2109d1e0fe6be9930467608f7c8ae"
XRAY_SHA256_ARM64="4d30283ae614e3057f730f67cd088a42be6fdf91f8639d82cb69e48cde80413c"
# ----------------------------- Snell v5 ---------------------------------------
SNELL_VERSION="5.0.1"
SNELL_BIN="/usr/local/bin/snell-server-v5"
SNELL_CONF_DIR="/etc/snell"
SNELL_CONF="${SNELL_CONF_DIR}/snell-v5.conf"
SNELL_DIR_MARKER="/etc/ss2022-snell-dir-managed"
SNELL_SERVICE="/etc/systemd/system/snell-v5.service"
SNELL_USER="snell"
SNELL_GROUP="snell"
SNELL_USER_MARKER="/etc/ss2022-snell-user-managed"
SNELL_GROUP_MARKER="/etc/ss2022-snell-group-managed"
SNELL_MANAGED_MARKER="/etc/ss2022-snell-install-managed"
SNELL_CANDIDATE_PREFIX="/usr/local/bin/.ss2022-snell-server-v5.new"
SNELL_OPENRC_SERVICE="/etc/init.d/snell-v5"
SNELL_OPENRC_PID="/run/snell-v5.pid"
SNELL_OPENRC_LOG="/var/log/ss2022/snell-v5.log"
# Snell 官方 v5.0.1 固定资产 SHA256（参考成熟模板并固定到官方 dl.nssurge.com 资产）
SNELL_SHA256_AMD64="9bea1c2b9e35b73b31634856c04d18c393072b9e5dcde6a32781d8b8f908c539"
SNELL_SHA256_ARM64="2f178bf5ac468ce1a130454efa40a0603fbbe4e47ecc4880a989f4abc7f824cf"
# Surge official Snell v6 (independent from v5)
SNELL_WARP_BRIDGE_CONF_DIR="/etc/ss2022-snell-warp-bridge"
SNELL_WARP_BRIDGE_CONF="${SNELL_WARP_BRIDGE_CONF_DIR}/config.json"
SNELL_WARP_BRIDGE_SERVICE_NAME="ss2022-snell-warp-bridge"
SNELL_WARP_BRIDGE_SERVICE="/etc/systemd/system/${SNELL_WARP_BRIDGE_SERVICE_NAME}.service"
SNELL_WARP_BRIDGE_MARKER="/etc/ss2022-snell-warp-bridge-managed"
SNELL_WARP_UID_DIR="/etc/ss2022-snell-warp-uid"
SNELL_WARP_UID_CONF="$SNELL_WARP_UID_DIR/config.json"
SNELL_WARP_UID_BACKUP="$SNELL_WARP_UID_DIR/snell-v5.original"
SNELL_WARP_UID_ACTIVE_SHA="$SNELL_WARP_UID_DIR/snell-v5.active.sha256"
SNELL_WARP_UID_SERVICE_NAME="ss2022-snell-warp-uid"
SNELL_WARP_UID_SERVICE="/etc/systemd/system/$SNELL_WARP_UID_SERVICE_NAME.service"
SNELL_WARP_UID_MARKER="/etc/ss2022-snell-warp-uid-managed"
SNELL6_VERSION="6.0.0"
SNELL6_BIN="/usr/local/bin/snell-server-v6"
SNELL6_CONF_DIR="/etc/ss2022-snell-v6"
SNELL6_CONF="$SNELL6_CONF_DIR/config.conf"
SNELL6_SERVICE_NAME="snell-v6"
SNELL6_SERVICE="/etc/systemd/system/snell-v6.service"
SNELL6_USER="ss2022-snell6"
SNELL6_GROUP="ss2022-snell6"
SNELL6_USER_MARKER="/etc/ss2022-snell6-user-managed"
SNELL6_GROUP_MARKER="/etc/ss2022-snell6-group-managed"
SNELL6_DIR_MARKER="/etc/ss2022-snell6-dir-managed"
SNELL6_MANAGED_MARKER="/etc/ss2022-snell6-install-managed"
SNELL6_CANDIDATE_PREFIX="/usr/local/bin/.ss2022-snell-server-v6.new"
SNELL6_SHA256_AMD64="8a9c4463ca87cfa5eaa37c6af0d37ab93ea275aa12391985bb2a375ca3abd7f2"
SNELL6_SHA256_ARM64="a0b2915cbc77dc3baf8fa069e741c20808d8a10c3a8a93e709a0a580645c3bd7"
SNELL6_MODULE_URL="https://raw.githubusercontent.com/Jackyhuang83/vps-bootstrap/main/modules/snell-v6.sh"
SNELL6_MODULE_SHA256="1df7891fb2d7acf80a3fc0270682f844f880363dd582f364c92108ec433db5ca"
# ----------------------------- Official Hysteria 2 ---------------------------
HY2_VERSION="2.13.0"
HY2_BIN="/usr/local/lib/ss2022/hysteria"
HY2_CONF_DIR="/etc/ss2022-hy2"
HY2_CONF="$HY2_CONF_DIR/config.json"
HY2_SERVICE_NAME="ss2022-hy2"
HY2_SERVICE="/etc/systemd/system/ss2022-hy2.service"
HY2_USER="ss2022-hy2"
HY2_GROUP="ss2022-hy2"
HY2_USER_MARKER="/etc/ss2022-hy2-user-managed"
HY2_GROUP_MARKER="/etc/ss2022-hy2-group-managed"
HY2_DIR_MARKER="/etc/ss2022-hy2-dir-managed"
HY2_MANAGED_MARKER="/etc/ss2022-hy2-install-managed"
HY2_SHA256_AMD64="907ba8c9693edb104b20582681fb7dc15639d5b64a9cbb616a7b539190a86691"
HY2_SHA256_ARM64="a68a61a84452ca250ce0368202521965ca9cc9d801a404f1dc9008ac6cf677a7"
HY2_MODULE_URL="https://raw.githubusercontent.com/Jackyhuang83/vps-bootstrap/main/modules/hysteria2.sh"
HY2_MODULE_SHA256="1eaf265e28baeb6f8562da52d074202929bac5f34c8948da12bafa948a1a42d8"
# ----------------------------- DDNS-go 官方独立服务 ----------------------------
DDNS_GO_BIN="/usr/local/lib/vps-bootstrap-ddns/ddns-go"
DDNS_GO_DIR="/etc/ss2022-ddns-go"
DDNS_GO_CONFIG="/etc/ss2022-ddns-go/config.yaml"
DDNS_GO_MARKER="/etc/ss2022-ddns-go/.vps-bootstrap-owned"
DDNS_GO_SERVICE="ddns-go"
DDNS_GO_WORKDIR=""
DDNS_GO_CANDIDATE=""
# ----------------------------- Realm L4 端口转发 -------------------------------
# 固定官方稳定版本；下载后使用 GitHub Release API 返回的 asset digest 进行 SHA256 校验。
REALM_VERSION="2.9.6"
REALM_BIN="/usr/local/lib/ss2022/realm"
REALM_CONF="/etc/ss2022-realm/config.json"
REALM_SERVICE_NAME="ss2022-realm"
REALM_SERVICE="/etc/systemd/system/${REALM_SERVICE_NAME}.service"
REALM_USER="ss2022-realm"
REALM_GROUP="ss2022-realm"
REALM_USER_MARKER="/etc/ss2022-realm-user-managed"
REALM_GROUP_MARKER="/etc/ss2022-realm-group-managed"
REALM_OPENRC_SERVICE="/etc/init.d/${REALM_SERVICE_NAME}"
REALM_OPENRC_PID="/run/${REALM_SERVICE_NAME}.pid"
REALM_OPENRC_LOG="/var/log/ss2022/${REALM_SERVICE_NAME}.log"
FORWARDING_FILE="/etc/ss2022/forwarding.json"
REALM_MAX_RANGE_PORTS=1000
# ----------------------------- 网络环境 ----------------------------------------
BACKUP_DNS="/root/.ss2022-resolv.conf.bak"
LEGACY_BACKUP_DNS="/root/resolv.conf.orig"
DNS_MARKER="/etc/ss2022-ipv6-dns-managed"
FORCE_IPV6_CONF="/etc/apt/apt.conf.d/99ss2022-force-ipv6"
FORCE_IPV6_LEGACY_CONF="/etc/apt/apt.conf.d/99force-ipv6"
STATE_DIR="/etc/ss2022"
GOOGLE_LOCATION_WORKER="/usr/local/lib/ss2022/google-location-worker.sh"
GOOGLE_LOCATION_UNIT_DIR="/etc/systemd/system"
STATE_FILE="${STATE_DIR}/state.json"
ROUTING_FILE="${STATE_DIR}/routing.json"
WARP_DEFAULT_PORT=40000
WARP_MANAGED_MARKER="${STATE_DIR}/warp-package-managed"
WARP_REPO_MANAGED_MARKER="${STATE_DIR}/warp-repo-managed"
WARP_OWNERSHIP_V2_MARKER="${STATE_DIR}/warp-ownership-v2"
WARP_APT_SOURCE="/etc/apt/sources.list.d/cloudflare-client.list"
WARP_APT_KEYRING="/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg"
IP_FAMILY_MODE_FILE="${STATE_DIR}/ip-family-mode"
IP_FAMILY_APPLY_HELPER="/usr/local/lib/ss2022/ip-family-apply.sh"
IP_FAMILY_SERVICE_NAME="ss2022-ip-family"
IP_FAMILY_SERVICE="/etc/systemd/system/${IP_FAMILY_SERVICE_NAME}.service"
IP_FAMILY_OPENRC_SERVICE="/etc/init.d/${IP_FAMILY_SERVICE_NAME}"
# ----------------------------- TG-BOT 流量监控 ---------------------------------
TG_MONITOR_CONF="${STATE_DIR}/tg-monitor.conf"
TG_MONITOR_STATE="${STATE_DIR}/tg-monitor.state"
SYSTEM_INFO_TRAFFIC_STATE="${STATE_DIR}/system-info-traffic.state"
TG_MONITOR_WORKER="/usr/local/lib/ss2022/tg-traffic-monitor.sh"
TG_MONITOR_SERVICE="/etc/systemd/system/ss2022-tg-monitor.service"
TG_MONITOR_TIMER="/etc/systemd/system/ss2022-tg-monitor.timer"
TG_MONITOR_CRON_FILE="/etc/crontabs/root"
TG_MONITOR_CRON_TAG="# ss2022-tg-monitor"
# ----------------------------- sing-box tag -----------------------------------
TAG_SS="ss-in"
TAG_STLS="ss-shadowtls-in"
TAG_STLS_BACKEND="ss-shadowtls-backend"
TAG_STLS_UDP="ss-shadowtls-udp"
TAG_VLESS="vless-reality-in"
# ----------------------------- 全局临时参数 -------------------------------------
PORT=""
METHOD=""
KEY_BYTES=""
SS_KEY=""
SERVER_HOST=""
SERVER_HOST_V4=""
SERVER_HOST_V6=""
NETWORK_MODE=""
LISTEN_ADDR=""
NODE_NAME=""
# ==============================================================================
# [02] 通用工具与状态面板
# ==============================================================================
check_root() {
    if [[ $EUID -ne 0 ]]; then
        echo -e "${RED}[错误] 必须使用 root 权限运行此脚本！${PLAIN}"
        exit 1
    fi
}

detect_platform() {
    local os_id="" os_like="" pretty=""
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        os_id="${ID:-}"
        os_like="${ID_LIKE:-}"
        pretty="${PRETTY_NAME:-${NAME:-}}"
    fi

    case "$os_id" in
        debian|ubuntu)
            PLATFORM_OS="$os_id"
            PLATFORM_PKG="apt"
            PLATFORM_NAME="$pretty"
            command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]] || {
                echo "[错误] Debian / Ubuntu 当前仅支持 systemd。"
                return 1
            }
            PLATFORM_INIT="systemd"
            ;;
        alpine)
            PLATFORM_OS="alpine"
            PLATFORM_PKG="apk"
            PLATFORM_NAME="$pretty"
            command -v rc-service >/dev/null 2>&1 && command -v rc-update >/dev/null 2>&1 || {
                echo "[错误] 检测到 Alpine，但未检测到完整 OpenRC 环境。"
                return 1
            }
            PLATFORM_INIT="openrc"
            ;;
        *)
            if [[ " $os_like " == *" debian "* ]]; then
                PLATFORM_OS="debian"
                PLATFORM_PKG="apt"
                PLATFORM_NAME="$pretty"
                command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]] || {
                    echo "[错误] Debian 系发行版当前仅支持 systemd。"
                    return 1
                }
                PLATFORM_INIT="systemd"
            else
                echo "[错误] 暂不支持当前发行版: $os_id"
                echo "当前支持: Debian / Ubuntu + systemd；Alpine + OpenRC（v1.9 开发预览）。"
                return 1
            fi
            ;;
    esac

    [[ -n "$PLATFORM_NAME" ]] || PLATFORM_NAME="$os_id"
    return 0
}

platform_is_alpine() {
    [[ "$PLATFORM_OS" == "alpine" ]]
}

platform_label() {
    case "$PLATFORM_INIT" in
        systemd) printf '%s / systemd' "$PLATFORM_NAME" ;;
        openrc) printf '%s / OpenRC' "$PLATFORM_NAME" ;;
        *) printf '%s' "$PLATFORM_NAME" ;;
    esac
}

pkg_update() {
    case "$PLATFORM_PKG" in
        apt) DEBIAN_FRONTEND=noninteractive apt-get update -y ;;
        apk) apk update ;;
        *) return 1 ;;
    esac
}

pkg_install() {
    case "$PLATFORM_PKG" in
        apt) DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" ;;
        apk) apk add --no-cache "$@" ;;
        *) return 1 ;;
    esac
}

pkg_remove() {
    case "$PLATFORM_PKG" in
        apt) DEBIAN_FRONTEND=noninteractive apt-get remove -y "$@" ;;
        apk) apk del "$@" ;;
        *) return 1 ;;
    esac
}

service_daemon_reload() {
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        systemctl daemon-reload
    else
        return 0
    fi
}

service_is_active() {
    local svc="$1"
    case "$PLATFORM_INIT" in
        systemd) systemctl is-active --quiet "$svc" 2>/dev/null ;;
        openrc) rc-service "$svc" status >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

service_enable() {
    local svc="$1"
    case "$PLATFORM_INIT" in
        systemd) systemctl enable "$svc" >/dev/null 2>&1 ;;
        openrc) rc-update add "$svc" default >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

service_disable() {
    local svc="$1"
    case "$PLATFORM_INIT" in
        systemd) systemctl disable "$svc" >/dev/null 2>&1 ;;
        openrc) rc-update del "$svc" default >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

service_start() {
    local svc="$1"
    case "$PLATFORM_INIT" in
        systemd) systemctl start "$svc" ;;
        openrc) rc-service "$svc" start ;;
        *) return 1 ;;
    esac
}

service_stop() {
    local svc="$1"
    case "$PLATFORM_INIT" in
        systemd) systemctl stop "$svc" ;;
        openrc) rc-service "$svc" stop ;;
        *) return 1 ;;
    esac
}

service_restart() {
    local svc="$1"
    case "$PLATFORM_INIT" in
        systemd) systemctl restart "$svc" ;;
        openrc) rc-service "$svc" restart ;;
        *) return 1 ;;
    esac
}

service_reload() {
    local svc="$1"
    case "$PLATFORM_INIT" in
        systemd) systemctl reload "$svc" ;;
        openrc) rc-service "$svc" reload ;;
        *) return 1 ;;
    esac
}

service_exists() {
    local svc="$1"
    case "$PLATFORM_INIT" in
        systemd) systemctl list-unit-files 2>/dev/null | awk '{print $1}' | grep -qx "${svc}.service" ;;
        openrc) [[ -x "/etc/init.d/$svc" ]] ;;
        *) return 1 ;;
    esac
}

service_enable_now() {
    local svc="$1"
    service_enable "$svc" || return 1
    service_is_active "$svc" && return 0
    service_start "$svc"
}

service_disable_now() {
    local svc="$1"
    service_stop "$svc" >/dev/null 2>&1 || true
    service_disable "$svc" >/dev/null 2>&1 || true
}

service_main_pid() {
    local svc="$1" pidfile="" pid=""
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        systemctl show -p MainPID --value "$svc" 2>/dev/null || true
        return
    fi
    case "$svc" in
        sing-box) pidfile="$SINGBOX_OPENRC_PID" ;;
        "$XRAY_SERVICE_NAME") pidfile="$XRAY_OPENRC_PID" ;;
        snell-v5) pidfile="$SNELL_OPENRC_PID" ;;
        "$REALM_SERVICE_NAME") pidfile="$REALM_OPENRC_PID" ;;
    esac
    if [[ -n "$pidfile" && -r "$pidfile" ]]; then
        cat "$pidfile" 2>/dev/null || true
        return
    fi
    case "$svc" in
        "$XRAY_SERVICE_NAME") pid=$(pgrep -o -f "$XRAY_BIN" 2>/dev/null || true) ;;
        "$REALM_SERVICE_NAME") pid=$(pgrep -o -f "$REALM_BIN" 2>/dev/null || true) ;;
        *) pid=$(pgrep -o -x "$svc" 2>/dev/null || true) ;;
    esac
    [[ -n "$pid" ]] && printf '%s\n' "$pid"
}
service_status_output() {
    local svc="$1"
    case "$PLATFORM_INIT" in
        systemd) systemctl --no-pager --full status "$svc" 2>/dev/null ;;
        openrc) rc-service "$svc" status 2>/dev/null ;;
        *) return 1 ;;
    esac
}

service_log_tail() {
    local svc="$1" lines="$2" log="/var/log/ss2022/$1.log"
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        journalctl -u "$svc" -n "$lines" --no-pager 2>/dev/null
        return
    fi
    if [[ -f "$log" ]]; then
        tail -n "$lines" "$log"
    else
        rc-service "$svc" status 2>/dev/null || true
        echo "[提示] OpenRC 未发现该服务的独立日志文件。"
    fi
}

service_log_follow() {
    local svc="$1" log="/var/log/ss2022/$1.log"
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        journalctl -u "$svc" -f -n 30
        return
    fi
    if [[ -f "$log" ]]; then
        tail -n 30 -f "$log"
    else
        rc-service "$svc" status 2>/dev/null || true
        echo "[提示] OpenRC 未发现该服务的独立日志文件。"
        return 1
    fi
}

platform_feature_unavailable() {
    local feature="$1"
    echo ""
    echo "[提示] Alpine / OpenRC 当前不提供：$feature"
    echo "v1.9.0 正式版已适配 SS2022、ShadowTLS v3、VLESS Reality、Realm、服务器工具与测试。"
    echo "Snell v5 官方 Linux 二进制依赖 glibc，已确认无法在 Alpine 3.21 + gcompat 下正常启动；本脚本不注入第三方 glibc，也不替换非官方实现。"
    echo "Cloudflare WARP 官方 Linux 客户端当前未提供 Alpine 支持，因此本脚本也不在 Alpine 上强行安装。"
    return 1
}

system_group_exists() {
    grep -q "^$1:" /etc/group 2>/dev/null
}

ensure_system_group() {
    local group="$1"
    system_group_exists "$group" && return 0
    if platform_is_alpine; then
        addgroup -S "$group"
    else
        groupadd --system "$group"
    fi
}

add_system_user_to_group() {
    local user="$1" group="$2"
    id -nG "$user" 2>/dev/null | tr ' ' '\n' | grep -qx "$group" && return 0
    if platform_is_alpine; then
        addgroup "$user" "$group"
    else
        usermod -a -G "$group" "$user"
    fi
}

create_system_user() {
    local user="$1" group="$2" nologin_shell=""
    ensure_system_group "$group" || return 1
    if id -u "$user" >/dev/null 2>&1; then
        add_system_user_to_group "$user" "$group"
        return
    fi

    nologin_shell=$(command -v nologin 2>/dev/null || true)
    if platform_is_alpine; then
        [[ -n "$nologin_shell" ]] || nologin_shell="/sbin/nologin"
        [[ -x "$nologin_shell" ]] || nologin_shell="/bin/false"
        adduser -S -D -H -h /nonexistent -s "$nologin_shell" -G "$group" "$user"
    else
        [[ -n "$nologin_shell" ]] || nologin_shell="/usr/sbin/nologin"
        useradd --system --gid "$group" --no-create-home --home-dir /nonexistent --shell "$nologin_shell" "$user"
    fi
}

ensure_managed_system_user() {
    local user="$1" group="$2" user_marker="$3" group_marker="$4"
    local user_existed=0 group_existed=0

    id -u "$user" >/dev/null 2>&1 && user_existed=1
    system_group_exists "$group" && group_existed=1

    create_system_user "$user" "$group" || return 1

    if [[ $user_existed -eq 0 ]]; then
        touch "$user_marker" || return 1
        chmod 600 "$user_marker"
    fi
    if [[ $group_existed -eq 0 ]]; then
        touch "$group_marker" || return 1
        chmod 600 "$group_marker"
    fi
    return 0
}

delete_system_user() {
    local user="$1"
    id -u "$user" >/dev/null 2>&1 || return 0
    if platform_is_alpine; then
        deluser "$user" >/dev/null 2>&1 || true
    else
        userdel "$user" >/dev/null 2>&1 || true
    fi
}

delete_system_group() {
    local group="$1"
    system_group_exists "$group" || return 0
    if platform_is_alpine; then
        delgroup "$group" >/dev/null 2>&1 || true
    else
        groupdel "$group" >/dev/null 2>&1 || true
    fi
}

keepalive_service_name() {
    if [[ "$PLATFORM_INIT" == "openrc" ]]; then
        echo "ss2022-ipv6-keepalive"
    else
        echo "${IPV6_KEEPALIVE_SYSTEMD_SERVICE_NAME}.timer"
    fi
}

legacy_ipv6_keepalive_is_project_managed() {
    [[ -f "$IPV6_KEEPALIVE_LEGACY_SERVICE" && -f "$IPV6_KEEPALIVE_LEGACY_TIMER" ]] || return 1
    grep -Fqx 'Description=IPv6 HTTPS Keepalive Probe' "$IPV6_KEEPALIVE_LEGACY_SERVICE" 2>/dev/null || return 1
    grep -Fqx 'ExecStart=/usr/bin/curl -6fsSI --max-time 5 https://www.cloudflare.com' "$IPV6_KEEPALIVE_LEGACY_SERVICE" 2>/dev/null || return 1
    grep -Fqx 'Description=Run IPv6 Keepalive Every 5 Minutes' "$IPV6_KEEPALIVE_LEGACY_TIMER" 2>/dev/null || return 1
    grep -Fqx 'Unit=ipv6-keepalive.service' "$IPV6_KEEPALIVE_LEGACY_TIMER" 2>/dev/null || return 1
    return 0
}

cleanup_legacy_ipv6_keepalive_if_managed() {
    legacy_ipv6_keepalive_is_project_managed || return 0
    if command -v systemctl >/dev/null 2>&1; then
        systemctl disable --now ipv6-keepalive.timer >/dev/null 2>&1 || true
        systemctl stop ipv6-keepalive.service >/dev/null 2>&1 || true
    fi
    rm -f "$IPV6_KEEPALIVE_LEGACY_SERVICE" "$IPV6_KEEPALIVE_LEGACY_TIMER"
    service_daemon_reload >/dev/null 2>&1 || true
}
pause() {
    read -rp "按回车继续..."
}
get_sys_info() {
    local os="" ver="" kernel=""
    if [[ -f /etc/os-release ]]; then
        os=$(grep -E '^(ID)=' /etc/os-release | cut -d= -f2 | tr -d '"')
        ver=$(grep -E '^(VERSION_ID)=' /etc/os-release | cut -d= -f2 | tr -d '"')
        os="${os} ${ver}"
    else
        os=$(uname -s)
    fi
    kernel=$(uname -r)
    echo "${os} | ${kernel}"
}
get_singbox_version() {
    if [[ -x "$SINGBOX_BIN" ]]; then
        local sb_v
        sb_v=$("$SINGBOX_BIN" version 2>/dev/null | head -n 1 | awk '{print $3}')
        echo "Sing-box ${sb_v:-已安装}"
    else
        echo "Sing-box 未安装"
    fi
}
get_xray_version() {
    if [[ -x "$XRAY_BIN" ]]; then
        local xv
        xv=$("$XRAY_BIN" version 2>/dev/null | head -n 1 | awk '{print $2}')
        echo "Xray ${xv:-已安装}"
    else
        echo "Xray 未安装"
    fi
}
xray_vless_exists() {
    [[ -f "$XRAY_CONF" ]] || return 1
    jq -e '.inbounds[]? | select(.protocol=="vless" and (.tag // "") == "vless-reality-in")' "$XRAY_CONF" >/dev/null 2>&1
}
get_xray_vless_port() {
    [[ -f "$XRAY_CONF" ]] || return 1
    jq -r '.inbounds[]? | select(.protocol=="vless" and (.tag // "") == "vless-reality-in") | .port // empty' "$XRAY_CONF" 2>/dev/null | head -n1
}
get_snell_version() {
    if [[ -x "$SNELL_BIN" ]]; then
        echo "Snell v${SNELL_VERSION}"
    else
        echo "Snell 未安装"
    fi
}
http_time_skew_seconds() {
    local header="" remote_date="" remote_epoch="" local_epoch="" skew=""

    command -v curl >/dev/null 2>&1 || return 1
    command -v date >/dev/null 2>&1 || return 1

    header=$(curl -kfsSI --connect-timeout 4 --max-time 8 https://www.cloudflare.com 2>/dev/null | tr -d '\r' || true)
    remote_date=$(printf '%s\n' "$header" | awk 'BEGIN{IGNORECASE=1} /^date:[[:space:]]*/{sub(/^[Dd][Aa][Tt][Ee]:[[:space:]]*/, ""); print; exit}')
    [[ -n "$remote_date" ]] || return 1

    remote_epoch=$(date -u -d "$remote_date" +%s 2>/dev/null || true)
    local_epoch=$(date -u +%s 2>/dev/null || true)
    [[ "$remote_epoch" =~ ^[0-9]+$ && "$local_epoch" =~ ^[0-9]+$ ]] || return 1

    if (( local_epoch >= remote_epoch )); then
        skew=$((local_epoch - remote_epoch))
    else
        skew=$((remote_epoch - local_epoch))
    fi
    printf '%s\n' "$skew"
}

http_time_is_healthy() {
    local skew=""
    skew=$(http_time_skew_seconds 2>/dev/null || true)
    [[ "$skew" =~ ^[0-9]+$ ]] || return 1
    (( skew <= 120 ))
}

time_sync_is_healthy() {
    local ntp_sync=""

    if command -v timedatectl >/dev/null 2>&1; then
        ntp_sync=$(timedatectl show -p NTPSynchronized --value 2>/dev/null || true)
        [[ "$ntp_sync" == "yes" ]] && return 0
    fi

    if command -v chronyc >/dev/null 2>&1; then
        if chronyc tracking 2>/dev/null | grep -Eq '^Leap status[[:space:]]*:[[:space:]]*Normal$'; then
            return 0
        fi
    fi

    # VPS 场景下只要当前时钟与可信公网 Date 相差不超过 120 秒，
    # 就满足 SS2022 / Reality 部署前的时间安全要求，不强制绑定某个 NTP 实现。
    if http_time_is_healthy; then
        return 0
    fi

    # Alpine / OpenRC 允许系统已有的 NTP 守护进程继续负责长期校时。
    if [[ "$PLATFORM_INIT" == "openrc" ]]; then
        rc-service chronyd status >/dev/null 2>&1 && return 0
        rc-service ntpd status >/dev/null 2>&1 && return 0
        rc-service openntpd status >/dev/null 2>&1 && return 0
    fi

    return 1
}
get_time_sync_status() {
    if time_sync_is_healthy; then
        echo -e "${GREEN}● 已同步/时钟正常${PLAIN}"
    elif command -v chronyc >/dev/null 2>&1 || command -v timedatectl >/dev/null 2>&1 || [[ "$PLATFORM_INIT" == "openrc" ]]; then
        echo -e "${YELLOW}○ 未确认同步${PLAIN}"
    else
        echo -e "${YELLOW}○ 未检测${PLAIN}"
    fi
}
json_has_inbound_tag() {
    local tag="$1"
    [[ -f "$SINGBOX_CONF" ]] || return 1
    command -v jq >/dev/null 2>&1 || return 1
    jq -e --arg t "$tag" '.inbounds[]? | select(.tag == $t)' "$SINGBOX_CONF" >/dev/null 2>&1
}
get_inbound_port() {
    local tag="$1"
    [[ -f "$SINGBOX_CONF" ]] || return 1
    jq -r --arg t "$tag" '.inbounds[]? | select(.tag == $t) | .listen_port // empty' "$SINGBOX_CONF" 2>/dev/null | head -n 1
}
show_dashboard() {
    clear
    local sys_info singbox_info xray_info snell_info time_sync_status realm_info realm_version realm_status forwarding_count=0
    local sb_status="${YELLOW}○ 未安装${PLAIN}"
    local xray_status="${YELLOW}○ 未安装${PLAIN}"
    local snell_status="${YELLOW}○ 未安装${PLAIN}"
    local keepalive_status="${YELLOW}○ 未配置${PLAIN}"
    realm_info="Realm 未安装"
    realm_status="${YELLOW}○ 未安装${PLAIN}"
    local proto_list="" installed_count=0
    local sb_ss_node="${YELLOW}未部署${PLAIN}" sb_stls_node="${YELLOW}未部署${PLAIN}"
    local xr_vless_node="${YELLOW}未部署${PLAIN}" sn_v5_node="${YELLOW}未部署${PLAIN}"
    local p=""
    sys_info=$(get_sys_info)
    singbox_info=$(get_singbox_version)
    xray_info=$(get_xray_version)
    snell_info=$(get_snell_version)
    time_sync_status=$(get_time_sync_status)
    if [[ -x "$REALM_BIN" ]]; then
        # --version 同时携带编译功能标签；首页只保留版本号。
        realm_version=$("$REALM_BIN" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || true)
        realm_info="Realm ${realm_version:-已安装（版本未知）}"
        if service_is_active "$REALM_SERVICE_NAME"; then
            realm_status="${GREEN}● 运行中${PLAIN}"
        else
            realm_status="${RED}○ 已停止${PLAIN}"
        fi
    fi
    if [[ -f "$FORWARDING_FILE" ]]; then
        forwarding_count=$(jq '.rules|length' "$FORWARDING_FILE" 2>/dev/null || echo 0)
    fi
    if service_is_active sing-box; then
        sb_status="${GREEN}● 运行中${PLAIN}"
    elif [[ -f "$SINGBOX_CONF" ]]; then
        sb_status="${RED}○ 已停止${PLAIN}"
    elif [[ -x "$SINGBOX_BIN" ]]; then
        sb_status="${YELLOW}○ 仅安装核心${PLAIN}"
    fi
    if service_is_active "$XRAY_SERVICE_NAME"; then
        xray_status="${GREEN}● 运行中${PLAIN}"
    elif [[ -f "$XRAY_CONF" ]]; then
        if service_exists "$XRAY_SERVICE_NAME"; then
            xray_status="${RED}○ 已停止${PLAIN}"
        else
            xray_status="${RED}○ 服务未注册${PLAIN}"
        fi
    elif [[ -x "$XRAY_BIN" ]]; then
        xray_status="${YELLOW}○ 仅安装核心${PLAIN}"
    fi
    if service_is_active snell-v5; then
        snell_status="${GREEN}● 运行中${PLAIN}"
    elif [[ -f "$SNELL_CONF" ]]; then
        snell_status="${RED}○ 已停止${PLAIN}"
    elif [[ -x "$SNELL_BIN" ]]; then
        snell_status="${YELLOW}○ 仅安装核心${PLAIN}"
    fi
    if service_is_active "$(keepalive_service_name)"; then
        keepalive_status="${GREEN}● 已激活 (5min轮询)${PLAIN}"
    fi
    if json_has_inbound_tag "$TAG_SS"; then
        p=$(get_inbound_port "$TAG_SS")
        sb_ss_node="${GREEN}已部署${PLAIN} (端口 ${p:-未知})"
        ((installed_count++))
        proto_list+="\n    • SS2022 - 端口: ${CYAN}${p:-内部}${PLAIN}"
    fi
    if json_has_inbound_tag "$TAG_STLS"; then
        p=$(get_inbound_port "$TAG_STLS")
        sb_stls_node="${GREEN}已部署${PLAIN} (TCP ${p:-未知})"
        ((installed_count++))
        proto_list+="\n    • SS2022 + ShadowTLS v3 - TCP端口: ${CYAN}${p}${PLAIN}"
        if json_has_inbound_tag "$TAG_STLS_UDP"; then
            p=$(get_inbound_port "$TAG_STLS_UDP")
            sb_stls_node+=" / UDP ${p:-未知}"
            proto_list+=" / UDP: ${CYAN}${p}${PLAIN}"
        fi
    fi
    if xray_vless_exists; then
        p=$(get_xray_vless_port)
        xr_vless_node="${GREEN}已部署${PLAIN} (端口 ${p:-未知})"
        ((installed_count++))
        proto_list+="\n    • VLESS Reality (Xray) - 端口: ${CYAN}${p}${PLAIN}"
    elif json_has_inbound_tag "$TAG_VLESS"; then
        p=$(get_inbound_port "$TAG_VLESS")
        ((installed_count++))
        proto_list+="\n    • VLESS Reality (旧 sing-box，待迁移) - 端口: ${YELLOW}${p}${PLAIN}"
        xr_vless_node="${YELLOW}未部署（旧 sing-box 仍有 VLESS，待迁移）${PLAIN}"
    fi
    if [[ -f "$SNELL_CONF" ]]; then
        p=$(awk -F'[: ]+' '/^[[:space:]]*listen[[:space:]]*=/{gsub(/\[/,"",$0); gsub(/\]/,"",$0); print $NF; exit}' "$SNELL_CONF" 2>/dev/null)
        sn_v5_node="${GREEN}已部署${PLAIN} (端口 ${p:-未知})"
        ((installed_count++))
        proto_list+="\n    • Snell v5 - 端口: ${CYAN}${p:-未知}${PLAIN}"
    fi
    if [[ -f "$HY2_CONF" && -f "$HY2_MANAGED_MARKER" ]]; then
        p=$(jq -r '.listen | capture(":(?<port>[0-9]+)$").port' "$HY2_CONF" 2>/dev/null || echo "未知")
        ((installed_count++))
        proto_list+="\n    • Hysteria 2 (UDP) - 端口: ${CYAN}${p}${PLAIN}"
    fi
    if [[ -f "$SNELL6_CONF" ]]; then
        p=$(sed -nE 's/^[[:space:]]*listen[[:space:]]*=[[:space:]]*([^,]*).*/\1/p' "$SNELL6_CONF" | head -n1 | grep -oE '[0-9]+$' || true)
        ((installed_count++))
        proto_list+="\n    • Snell v6 - 端口: ${CYAN}${p:-未知}${PLAIN}"
    fi
    echo -e "${CYAN}═════════════════════════════════════════════════════════════════${PLAIN}"
    echo -e "      SS2022 多协议管理脚本 ${SCRIPT_VERSION}"
    if proxy_shortcut_is_project_managed; then
        echo -e "      快捷命令: ${GREEN}ss2022${PLAIN} 或 ${GREEN}proxy${PLAIN}"
    else
        echo -e "      快捷命令: ${GREEN}ss2022${PLAIN}"
    fi
    echo -e "${CYAN}═════════════════════════════════════════════════════════════════${PLAIN}"
    echo -e "  系统信息: ${sys_info}"
    echo -e "  运行环境: $(platform_label)"
    echo -e "  sing-box: ${singbox_info} / ${sb_status}"
    echo -e "    节点: SS2022 ${sb_ss_node}；ShadowTLS v3 ${sb_stls_node}"
    echo -e "  Xray核心: ${xray_info} / ${xray_status}"
    echo -e "    节点: VLESS Reality ${xr_vless_node}"
    echo -e "  Snell核心: ${snell_info} / ${snell_status}"
    if [[ -x "$SNELL6_BIN" ]]; then
        if service_is_active "$SNELL6_SERVICE_NAME"; then
            echo "  Snell v6: v$SNELL6_VERSION / ● 运行中"
        elif [[ -f "$SNELL6_CONF" ]]; then
            echo "  Snell v6: v$SNELL6_VERSION / ○ 已停止"
        else
            echo "  Snell v6: v$SNELL6_VERSION / ○ 仅安装核心"
        fi
    else
        echo "  Snell v6: 未安装"
    fi
    echo -e "    节点: Snell v5 ${sn_v5_node}"
    if [[ -x "$HY2_BIN" ]]; then
        if service_is_active "$HY2_SERVICE_NAME"; then
            echo "  HY2核心: v$HY2_VERSION / ● 运行中"
        elif [[ -f "$HY2_CONF" ]]; then
            echo "  HY2核心: v$HY2_VERSION / ○ 已停止"
        else
            echo "  HY2核心: v$HY2_VERSION / ○ 仅安装核心"
        fi
    else
        echo "  HY2核心: 未安装"
    fi
    echo -e "  Realm转发: ${realm_info} / ${realm_status} / 规则 ${forwarding_count} 条"
    echo -e "  时间同步: ${time_sync_status}"
    echo -e "  IPv6链路保活: ${keepalive_status}"
    if [[ $installed_count -gt 0 ]]; then
        echo -e "  活跃协议: ${GREEN}已部署 (${installed_count}个)${PLAIN}${proto_list}"
    else
        echo -e "  活跃协议: ${YELLOW}未配置${PLAIN}"
    fi
    echo -e "${CYAN}═════════════════════════════════════════════════════════════════${PLAIN}"
}
# ==============================================================================
# [03] 系统网络环境：DNS / 时间同步 / IPv4 / IPv6
# ==============================================================================
restore_ipv4_apt_and_dns_if_needed() {
    local should_restore=0 backup=""
    rm -f "$FORCE_IPV6_CONF"
    if [[ -f "$FORCE_IPV6_LEGACY_CONF" ]] &&
       grep -Fqx 'Acquire::ForceIPv6 "true";' "$FORCE_IPV6_LEGACY_CONF" 2>/dev/null; then
        echo -e "${YELLOW}[提示] 检测到历史 /etc/apt/apt.conf.d/99force-ipv6。其 ownership 无法可靠判定，dev41 起不再自动删除；如确认由旧版 vps-bootstrap 创建，可手动移除。${PLAIN}"
    fi

    if [[ -f "$DNS_MARKER" ]]; then
        should_restore=1
        if [[ -f "$BACKUP_DNS" ]]; then
            backup="$BACKUP_DNS"
        elif [[ -f "$LEGACY_BACKUP_DNS" ]]; then
            backup="$LEGACY_BACKUP_DNS"
        fi
    elif [[ -f "$BACKUP_DNS" && -f /etc/resolv.conf && ! -L /etc/resolv.conf ]] \
         && grep -q '2001:4860:4860::8888' /etc/resolv.conf \
         && grep -q '2606:4700:4700::1111' /etc/resolv.conf; then
        should_restore=1
        backup="$BACKUP_DNS"
    fi

    [[ $should_restore -eq 1 ]] || return 0

    if [[ -L /etc/resolv.conf ]]; then
        rm -f "$DNS_MARKER" "$BACKUP_DNS"
        return 0
    fi

    if [[ -z "$backup" || ! -f "$backup" ]]; then
        echo -e "${YELLOW}[警告] 未找到 IPv6-only DNS 备份，请手动检查 /etc/resolv.conf。${PLAIN}"
        return 1
    fi

    if cp -f "$backup" /etc/resolv.conf; then
        rm -f "$DNS_MARKER"
        [[ "$backup" == "$BACKUP_DNS" ]] && rm -f "$BACKUP_DNS"
        echo -e "${GREEN}✔ 已恢复 IPv4/双栈环境原 DNS 配置。${PLAIN}"
        return 0
    fi

    echo -e "${YELLOW}[警告] DNS 自动恢复失败，请手动检查 /etc/resolv.conf。备份仍保留在: ${backup}${PLAIN}"
    return 1
}
ensure_time_sync() {
    local attempt=0 chrony_svc="" skew=""

    echo -e "${YELLOW}>> 检查系统时间同步状态...${PLAIN}"
    if time_sync_is_healthy; then
        skew=$(http_time_skew_seconds 2>/dev/null || true)
        if [[ "$skew" =~ ^[0-9]+$ ]]; then
            echo -e "${GREEN}✔ 系统时钟正常，与公网时间偏差约 ${skew} 秒。当前 UTC: $(date -u '+%Y-%m-%d %H:%M:%S UTC')${PLAIN}"
        else
            echo -e "${GREEN}✔ 系统时间同步状态正常。当前 UTC: $(date -u '+%Y-%m-%d %H:%M:%S UTC')${PLAIN}"
        fi
        return 0
    fi

    if [[ "$PLATFORM_INIT" == "openrc" ]]; then
        echo -e "${YELLOW}[提示] 当前时钟尚未通过安全校验，优先复用 Alpine / OpenRC 现有时间服务。${PLAIN}"

        for chrony_svc in chronyd ntpd openntpd; do
            if [[ -x "/etc/init.d/$chrony_svc" ]] && rc-service "$chrony_svc" status >/dev/null 2>&1; then
                echo -e "${YELLOW}>> 已检测到运行中的 $chrony_svc，等待时钟稳定...${PLAIN}"
                for attempt in {1..10}; do
                    http_time_is_healthy && {
                        echo -e "${GREEN}✔ $chrony_svc 已使系统时钟进入安全范围。${PLAIN}"
                        return 0
                    }
                    sleep 1
                done
            fi
        done

        # Alpine 基础系统自带 BusyBox ntpd/OpenRC 脚本，优先使用它，避免额外引入 chrony。
        if [[ -x /etc/init.d/ntpd ]] && command -v ntpd >/dev/null 2>&1; then
            echo -e "${YELLOW}>> 尝试启用 Alpine BusyBox ntpd...${PLAIN}"
            rc-update add ntpd default >/dev/null 2>&1 || true
            if rc-service ntpd start >/dev/null 2>&1 || rc-service ntpd status >/dev/null 2>&1; then
                for attempt in {1..15}; do
                    http_time_is_healthy && {
                        echo -e "${GREEN}✔ BusyBox ntpd 已启动，系统时钟正常。${PLAIN}"
                        return 0
                    }
                    sleep 1
                done
            fi
        fi

        echo -e "${YELLOW}[提示] BusyBox ntpd 未能确认时钟，回退到 chrony。${PLAIN}"
        if ! command -v chronyc >/dev/null 2>&1; then
            pkg_install chrony || {
                echo -e "${RED}[错误] chrony 安装失败。${PLAIN}"
                return 1
            }
        fi

        chrony_svc="chronyd"
        rc-update add "$chrony_svc" default >/dev/null 2>&1 || true
        if ! rc-service "$chrony_svc" start >/dev/null 2>&1 && ! rc-service "$chrony_svc" status >/dev/null 2>&1; then
            echo -e "${RED}[错误] chronyd 无法启动，且当前系统时钟仍未通过安全校验。${PLAIN}"
            echo -e "${YELLOW}OpenRC 状态：${PLAIN}"
            rc-service -d "$chrony_svc" start 2>&1 || true
            echo -e "${YELLOW}当前时间偏差：${PLAIN}"
            skew=$(http_time_skew_seconds 2>/dev/null || true)
            [[ "$skew" =~ ^[0-9]+$ ]] && echo "${skew} 秒" || echo "无法取得公网 Date"
            return 1
        fi

        chronyc -a burst 4/4 >/dev/null 2>&1 || true
        chronyc -a makestep >/dev/null 2>&1 || true
        for attempt in {1..15}; do
            time_sync_is_healthy && {
                echo -e "${GREEN}✔ chronyd 已启动，系统时间同步完成。${PLAIN}"
                return 0
            }
            sleep 1
        done

        echo -e "${RED}[错误] 时间服务已启动，但 15 秒内仍未确认系统时钟进入安全范围。${PLAIN}"
        chronyc tracking 2>&1 || true
        return 1
    fi

    echo -e "${YELLOW}[提示] 系统时钟尚未同步，准备使用 chrony 自动校时。${PLAIN}"
    if ! command -v chronyc >/dev/null 2>&1; then
        pkg_install chrony || {
            echo -e "${RED}[错误] chrony 安装失败。SS2022 / Reality 对时间偏差敏感，停止部署。${PLAIN}"
            return 1
        }
    fi

    chrony_svc="chrony"
    service_enable_now "$chrony_svc" >/dev/null 2>&1 || {
        echo -e "${RED}[错误] chrony 服务启动失败。${PLAIN}"
        return 1
    }
    service_restart "$chrony_svc" >/dev/null 2>&1 || true
    chronyc -a burst 4/4 >/dev/null 2>&1 || true
    sleep 2
    chronyc -a makestep >/dev/null 2>&1 || true

    for attempt in {1..15}; do
        if time_sync_is_healthy; then
            echo -e "${GREEN}✔ 系统时间同步完成。当前 UTC: $(date -u '+%Y-%m-%d %H:%M:%S UTC')${PLAIN}"
            return 0
        fi
        sleep 2
    done

    echo -e "${RED}[错误] 30 秒内未确认系统时间同步。停止部署。${PLAIN}"
    chronyc tracking 2>/dev/null || true
    return 1
}
install_dependencies() {
    echo -e "$YELLOW>> 更新软件包索引...$PLAIN"
    pkg_update || {
        echo -e "${RED}[错误] 软件包索引更新失败，请检查网络或软件源。$PLAIN"
        return 1
    }
    echo -e "$YELLOW>> 安装运行依赖...$PLAIN"
    if [[ "$PLATFORM_PKG" == "apk" ]]; then
        pkg_install curl jq openssl coreutils ca-certificates iproute2 tar unzip libcap-setcap gcompat || {
            echo -e "${RED}[错误] Alpine 基础依赖安装失败。$PLAIN"
            return 1
        }
        if ! command -v qrencode >/dev/null 2>&1; then
            pkg_install libqrencode-tools >/dev/null 2>&1 ||                 echo -e "${YELLOW}[提示] libqrencode-tools 未安装；二维码将暂不显示，不影响节点使用。$PLAIN"
        fi
    else
        pkg_install curl jq openssl coreutils qrencode ca-certificates iproute2 tar unzip || {
            echo -e "${RED}[错误] 依赖安装失败。$PLAIN"
            return 1
        }
    fi
    return 0
}
prepare_ipv4_env() {
    local require_time_sync="${1:-yes}"
    echo -e "${YELLOW}>> 初始化 IPv4 / 双栈部署环境...${PLAIN}"
    restore_ipv4_apt_and_dns_if_needed
    install_dependencies || return 1
    if [[ "$require_time_sync" == "yes" ]]; then
        ensure_time_sync || return 1
    fi
    return 0
}
dns_ipv6_resolution_works() {
    local host=""
    local -a hosts=(github.com cloudflare.com)
    if platform_is_alpine; then
        hosts+=(dl-cdn.alpinelinux.org)
    else
        hosts+=(deb.debian.org)
    fi
    for host in "${hosts[@]}"; do
        if command -v getent >/dev/null 2>&1 && getent ahostsv6 "$host" 2>/dev/null | grep -q ':'; then
            return 0
        fi
        if command -v ping >/dev/null 2>&1 && ping -6 -c 1 -W 2 "$host" >/dev/null 2>&1; then
            return 0
        fi
    done
    return 1
}
prepare_ipv6_env() {
    local require_time_sync="$1"
    [[ -n "$require_time_sync" ]] || require_time_sync="yes"
    echo -e "$YELLOW>> 初始化 IPv6-only 部署环境...$PLAIN"
    if ! ip -6 addr show scope global 2>/dev/null | grep -q 'inet6 '; then
        echo -e "${RED}[错误] 未检测到全局 IPv6 地址，无法使用 IPv6-only 模式。$PLAIN"
        return 1
    fi
    # Do not rewrite /etc/hosts here. It may contain user-managed GitHub/proxy entries.
    # vps-bootstrap only mutates system files when it owns a clearly marked entry.
    if dns_ipv6_resolution_works; then
        echo -e "$GREEN✔ 当前 DNS 可正常解析 IPv6 地址，不修改 /etc/resolv.conf。$PLAIN"
    else
        echo -e "${YELLOW}[提示] 当前 DNS 无法完成 IPv6 解析，准备使用公共 IPv6 DNS 兜底。$PLAIN"
        if [[ -f /etc/resolv.conf && ! -L /etc/resolv.conf ]]; then
            if [[ ! -f "$BACKUP_DNS" ]]; then
                cp -a /etc/resolv.conf "$BACKUP_DNS" || return 1
            fi
            cat > /etc/resolv.conf <<'DNS'
nameserver 2001:4860:4860::8888
nameserver 2606:4700:4700::1111
options timeout:2 attempts:2
DNS
            touch "$DNS_MARKER"
            if ! dns_ipv6_resolution_works; then
                [[ -f "$BACKUP_DNS" ]] && cp -f "$BACKUP_DNS" /etc/resolv.conf 2>/dev/null || true
                rm -f "$DNS_MARKER"
                echo -e "${RED}[错误] 公共 IPv6 DNS 仍无法解析，已尝试恢复原 DNS。$PLAIN"
                return 1
            fi
        else
            echo -e "${RED}[错误] DNS 解析失败，且 /etc/resolv.conf 由系统服务管理。$PLAIN"
            return 1
        fi
    fi

    if [[ "$PLATFORM_PKG" == "apt" ]]; then
        mkdir -p /etc/apt/apt.conf.d/
        printf '%s\n' 'Acquire::ForceIPv6 "true";' > "$FORCE_IPV6_CONF" || return 1
        # Keep the administrator's configured Debian/Ubuntu mirrors unchanged.
        # Force APT to use IPv6, but never rewrite /etc/apt/mirrors/*.
    fi

    install_dependencies || return 1
    if [[ "$require_time_sync" == "yes" ]]; then
        ensure_time_sync || return 1
    fi
    return 0
}
setup_keepalive() {
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        echo -e "$YELLOW>> 部署 IPv6 HTTPS 链路保活定时器...$PLAIN"
        cleanup_legacy_ipv6_keepalive_if_managed
        cat > "$IPV6_KEEPALIVE_SYSTEMD_SERVICE" <<'KSERVICE'
[Unit]
Description=vps-bootstrap IPv6 HTTPS Keepalive Probe
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/bin/curl -6fsSI --max-time 5 https://www.cloudflare.com
StandardOutput=null
StandardError=null
KSERVICE
        cat > "$IPV6_KEEPALIVE_SYSTEMD_TIMER" <<'KTIMER'
[Unit]
Description=Run vps-bootstrap IPv6 Keepalive Every 5 Minutes
[Timer]
OnBootSec=1min
OnUnitActiveSec=5min
Unit=ss2022-ipv6-keepalive.service
[Install]
WantedBy=timers.target
KTIMER
        service_daemon_reload || return 1
        systemctl enable --now "${IPV6_KEEPALIVE_SYSTEMD_SERVICE_NAME}.timer" >/dev/null 2>&1 || return 1
        echo -e "$GREEN✔ IPv6 Keepalive 定时器已激活。$PLAIN"
        return 0
    fi

    echo -e "$YELLOW>> 部署 OpenRC IPv6 HTTPS 链路保活服务...$PLAIN"
    mkdir -p /usr/local/lib/ss2022 || return 1
    cat > "$IPV6_KEEPALIVE_HELPER" <<'KHELPER'
#!/bin/sh
while :; do
    /usr/bin/curl -6fsSI --max-time 5 https://www.cloudflare.com >/dev/null 2>&1 || true
    sleep 300
done
KHELPER
    chmod 755 "$IPV6_KEEPALIVE_HELPER"
    cat > "$IPV6_KEEPALIVE_OPENRC_SERVICE" <<'KOPENRC'
#!/sbin/openrc-run
description="vps-bootstrap IPv6 HTTPS Keepalive"
command="/usr/local/lib/ss2022/ipv6-keepalive.sh"
supervisor="supervise-daemon"
respawn_delay=5
respawn_max=0
depend() {
    need net
}
KOPENRC
    chmod 755 "$IPV6_KEEPALIVE_OPENRC_SERVICE"
    service_enable_now ss2022-ipv6-keepalive || return 1
    echo -e "$GREEN✔ OpenRC IPv6 Keepalive 已激活。$PLAIN"
    return 0
}
disable_keepalive_for_ipv4() {
    if ip -6 addr show scope global 2>/dev/null | grep -q 'inet6 '; then
        return 0
    fi
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        if systemctl is-enabled --quiet "${IPV6_KEEPALIVE_SYSTEMD_SERVICE_NAME}.timer" 2>/dev/null ||
           systemctl is-active --quiet "${IPV6_KEEPALIVE_SYSTEMD_SERVICE_NAME}.timer" 2>/dev/null; then
            systemctl disable --now "${IPV6_KEEPALIVE_SYSTEMD_SERVICE_NAME}.timer" >/dev/null 2>&1 || true
        fi
        cleanup_legacy_ipv6_keepalive_if_managed
    else
        service_disable_now ss2022-ipv6-keepalive
    fi
}
prepare_dualstack_env() {
    local require_time_sync="${1:-yes}" ip4="" ip6="" bindv6only=""

    echo -e "${YELLOW}>> 初始化 IPv4 + IPv6 双栈入站环境...${PLAIN}"
    restore_ipv4_apt_and_dns_if_needed
    install_dependencies || return 1

    ip4=$(get_public_ipv4 2>/dev/null || true)
    ip6=$(get_public_ipv6 2>/dev/null || true)
    if [[ -z "$ip4" ]]; then
        echo -e "${RED}[错误] 双栈模式未检测到可用公网 IPv4。${PLAIN}"
        return 1
    fi
    if [[ -z "$ip6" ]]; then
        echo -e "${RED}[错误] 双栈模式未检测到可用公网 IPv6。${PLAIN}"
        return 1
    fi

    bindv6only=$(cat /proc/sys/net/ipv6/bindv6only 2>/dev/null || echo "unknown")
    if [[ "$bindv6only" != "0" ]]; then
        echo -e "${RED}[错误] 当前 net.ipv6.bindv6only=${bindv6only}，无法用单个 :: 监听同时承载 IPv4 和 IPv6。${PLAIN}"
        echo -e "${YELLOW}为避免修改系统级 IPv6 socket 行为，脚本不会自动改这个内核参数。${PLAIN}"
        return 1
    fi

    if [[ "$require_time_sync" == "yes" ]]; then
        ensure_time_sync || return 1
    fi

    SERVER_HOST_V4=$(get_inbound_ipv4 2>/dev/null || true)
    SERVER_HOST_V6="$ip6"
    echo -e "${GREEN}✔ 双栈出站网络可用：出口 IPv4=${ip4} / 出口 IPv6=${ip6}${PLAIN}"
    if [[ -n "$SERVER_HOST_V4" ]]; then
        echo "  入站 IPv4 网卡候选：$SERVER_HOST_V4"
    else
        echo -e "${YELLOW}[提示] 未能唯一确认入站 IPv4（云 NAT / 多公网地址 / IPv4 未直接绑定）；部署节点时须填写真实入口 IP 或域名。${PLAIN}"
    fi
    return 0
}

select_network_mode() {
    local require_time_sync="${1:-yes}"
    local allow_dual="${2:-no}"
    local max_choice="2"

    [[ "$allow_dual" == "yes" ]] && max_choice="3"

    while true; do
        echo ""
        echo "请选择 VPS 入站网络模式："
        echo "  1) IPv4（监听 0.0.0.0）"
        echo "  2) IPv6-only（监听 ::，启用 IPv6 Keepalive）"
        if [[ "$allow_dual" == "yes" ]]; then
            echo "  3) IPv4 + IPv6 双栈（监听 ::，同时输出 IPv4 / IPv6 节点）"
        fi
        echo "  0) 取消"
        read -rp "请选择 [0-${max_choice}]: " n
        case "$n" in
            1)
                NETWORK_MODE="ipv4"
                LISTEN_ADDR="0.0.0.0"
                SERVER_HOST_V4=""
                SERVER_HOST_V6=""
                prepare_ipv4_env "$require_time_sync" || return 1
                disable_keepalive_for_ipv4
                return 0
                ;;
            2)
                NETWORK_MODE="ipv6"
                LISTEN_ADDR="::"
                SERVER_HOST_V4=""
                SERVER_HOST_V6=""
                prepare_ipv6_env "$require_time_sync" || return 1
                setup_keepalive || return 1
                return 0
                ;;
            3)
                if [[ "$allow_dual" != "yes" ]]; then
                    echo -e "${RED}当前协议暂未开放双栈入站。${PLAIN}"
                    continue
                fi
                NETWORK_MODE="dual"
                LISTEN_ADDR="::"
                prepare_dualstack_env "$require_time_sync" || return 1
                return 0
                ;;
            0) return 1 ;;
            *) echo -e "${RED}输入无效。${PLAIN}" ;;
        esac
    done
}
ensure_state_file() {
    mkdir -p "$STATE_DIR" || return 1
    chmod 700 "$STATE_DIR"
    if [[ ! -f "$STATE_FILE" ]]; then
        printf '%s\n' '{}' > "$STATE_FILE" || return 1
    fi
    chmod 600 "$STATE_FILE"
    jq -e 'type == "object"' "$STATE_FILE" >/dev/null 2>&1 || printf '%s\n' '{}' > "$STATE_FILE"
    return 0
}
save_mode_state() {
    local mode="$1" object_json="$2" tmp=""
    ensure_state_file || return 1
    tmp=$(mktemp "${STATE_DIR}/state.json.tmp.XXXXXX") || return 1
    chmod 600 "$tmp"
    if ! jq --arg mode "$mode" --argjson obj "$object_json" '.[$mode] = ((.[$mode] // {}) + $obj)' "$STATE_FILE" > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$STATE_FILE"
    chmod 600 "$STATE_FILE"
}
remove_mode_state() {
    local mode="$1" tmp=""
    [[ -f "$STATE_FILE" ]] || return 0
    tmp=$(mktemp "${STATE_DIR}/state.json.tmp.XXXXXX") || return 1
    chmod 600 "$tmp"
    if ! jq --arg mode "$mode" 'del(.[$mode])' "$STATE_FILE" > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$STATE_FILE"
    chmod 600 "$STATE_FILE"
}
get_mode_state_field() {
    local mode="$1" field="$2"
    [[ -f "$STATE_FILE" ]] || return 1
    jq -r --arg mode "$mode" --arg field "$field" '.[$mode][$field] // empty' "$STATE_FILE" 2>/dev/null
}
default_node_name() {
    case "$1" in
        ss)        printf '%s' "Proxy-SS2022" ;;
        shadowtls) printf '%s' "Proxy-SS2022-ShadowTLS" ;;
        vless)     printf '%s' "Proxy-VLESS-Reality" ;;
        snell)     printf '%s' "Proxy-Snell-v5" ;;
        snell6)    printf '%s' "Proxy-Snell-v6" ;;
        hy2)       printf '%s' "Proxy-HY2" ;;
        *)         printf '%s' "Proxy-Node" ;;
    esac
}
get_node_name() {
    local mode="$1"
    local name=""
    name=$(get_mode_state_field "$mode" "name" 2>/dev/null || true)
    if [[ -n "$name" ]]; then
        printf '%s' "$name"
    else
        default_node_name "$mode"
    fi
}
validate_node_name() {
    local name="$1"
    [[ -n "$name" ]] || return 1
    [[ ${#name} -le 64 ]] || return 1
    case "$name" in
        *$'\n'*|*$'\r'*|*'='*|*','*|*'"'*|*'\'*)
            return 1
            ;;
    esac
    return 0
}
ask_node_name() {
    local mode="$1"
    local current="${2:-}"
    local default input=""
    default=${current:-$(default_node_name "$mode")}
    while true; do
        read -rp "节点名称 [默认: ${default}]: " input
        input=${input:-$default}
        if validate_node_name "$input"; then
            NODE_NAME="$input"
            return 0
        fi
        echo -e "${RED}节点名称无效：不能为空、最多 64 个字符，且不能包含 = , \" 或反斜杠。${PLAIN}"
    done
}
protocol_mode_exists() {
    case "$1" in
        ss) json_has_inbound_tag "$TAG_SS" ;;
        shadowtls) json_has_inbound_tag "$TAG_STLS" ;;
        vless) xray_vless_exists ;;
        snell) protocol_exists_snell ;;
        hy2) [[ -f "$HY2_CONF" && -f "$HY2_MANAGED_MARKER" ]] ;;
        *) return 1 ;;
    esac
}
rename_node_name() {
    local mode="$1"
    local label="$2"
    local current=""
    if ! protocol_mode_exists "$mode"; then
        echo -e "${YELLOW}${label} 尚未部署。${PLAIN}"
        return 1
    fi
    current=$(get_node_name "$mode")
    echo -e "当前节点名称: ${GREEN}${current}${PLAIN}"
    ask_node_name "$mode" "$current" || return 1
    if save_mode_state "$mode" "$(jq -n --arg name "$NODE_NAME" '{name:$name}')"; then
        echo -e "${GREEN}✔ ${label} 节点名称已修改为: ${NODE_NAME}${PLAIN}"
        echo -e "${YELLOW}提示: 仅修改客户端导出名称，不需要重启代理服务。${PLAIN}"
        return 0
    fi
    echo -e "${RED}[错误] 节点名称保存失败。${PLAIN}"
    return 1
}
node_name_management() {
    while true; do
        clear
        echo -e "${CYAN}════════════════════ 修改节点名称 ════════════════════${PLAIN}"
        if protocol_mode_exists ss; then
            echo -e "  1. SS2022                  [${GREEN}$(get_node_name ss)${PLAIN}]"
        else
            echo "  1. SS2022                  [未部署]"
        fi
        if protocol_mode_exists shadowtls; then
            echo -e "  2. SS2022 + ShadowTLS v3   [${GREEN}$(get_node_name shadowtls)${PLAIN}]"
        else
            echo "  2. SS2022 + ShadowTLS v3   [未部署]"
        fi
        if protocol_mode_exists vless; then
            echo -e "  3. VLESS Reality           [${GREEN}$(get_node_name vless)${PLAIN}]"
        else
            echo "  3. VLESS Reality           [未部署]"
        fi
        if protocol_mode_exists snell; then
            echo -e "  4. Snell v5                [${GREEN}$(get_node_name snell)${PLAIN}]"
        else
            echo "  4. Snell v5                [未部署]"
        fi
        if protocol_mode_exists hy2; then
            echo -e "  5. HY2                    [${GREEN}$(get_node_name hy2)${PLAIN}]"
        else
            echo "  5. HY2                    [未部署]"
        fi
        echo "  0. 返回"
        echo -e "${CYAN}═══════════════════════════════════════════════════════${PLAIN}"
        read -rp "请选择 [0-5]: " c
        case "$c" in
            1) rename_node_name "ss" "SS2022"; pause ;;
            2) rename_node_name "shadowtls" "SS2022 + ShadowTLS v3"; pause ;;
            3) rename_node_name "vless" "VLESS Reality"; pause ;;
            4) rename_node_name "snell" "Snell v5"; pause ;;
            5) rename_node_name "hy2" "Hysteria 2"; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}
singbox_is_project_managed() {
    [[ -f "$SINGBOX_MANAGED_MARKER" ]] && return 0
    # Legacy vps-bootstrap installations always created the service-user marker.
    [[ -f "$SINGBOX_USER_MARKER" ]] && return 0
    [[ -f "$SINGBOX_ALPINE_PKG_MARKER" ]] && return 0
    [[ -d "$SINGBOX_ALPINE_RUNTIME_DIR" ]] && return 0

    if [[ -f "$STATE_FILE" && -f "$SINGBOX_CONF" ]] && command -v jq >/dev/null 2>&1; then
        jq -e '
          any(.inbounds[]?;
            ((.tag // "") == "ss-in") or
            ((.tag // "") == "ss-shadowtls-in") or
            ((.tag // "") == "ss-shadowtls-backend") or
            ((.tag // "") == "ss-shadowtls-udp"))
        ' "$SINGBOX_CONF" >/dev/null 2>&1 && return 0
    fi
    return 1
}

singbox_assert_safe_ownership() {
    if singbox_is_project_managed; then
        touch "$SINGBOX_MANAGED_MARKER" || return 1
        chmod 600 "$SINGBOX_MANAGED_MARKER"
        return 0
    fi

    # An unowned binary alone may be an orphan from an interrupted installation.
    # Never infer ownership from Docker processes or the absence of a systemd unit.
    if [[ -f "$SINGBOX_BIN" && ! -L "$SINGBOX_BIN" && ! -e "$SINGBOX_CONF" && ! -e "$SINGBOX_SERVICE" && ! -e "$SINGBOX_OPENRC_SERVICE" && ! -e "$SINGBOX_ORIGINAL_BACKUP" && ! -e "$SINGBOX_ORIGINAL_BACKUP_SHA" ]]; then
        local proc exe inode candidate_inode answer
        candidate_inode=$(stat -Lc '%d:%i' "$SINGBOX_BIN" 2>/dev/null) || return 1
        for proc in /proc/[0-9]*; do
            [[ -r "$proc/exe" ]] || continue
            exe=$(stat -Lc '%d:%i' "$proc/exe" 2>/dev/null || true)
            if [[ "$exe" == "$candidate_inode" ]]; then
                echo -e "${RED}[错误] 现有 sing-box 二进制正被进程使用，拒绝接管。${PLAIN}"
                return 1
            fi
        done
        echo -e "${YELLOW}[提示] 发现无配置/服务的宿主机 sing-box 二进制；可备份后接管。${PLAIN}"
        read -rp "备份现有二进制并允许 vps-bootstrap 安装？[y/N]: " answer
        [[ "$answer" =~ ^[Yy]$ ]] || return 1
        SINGBOX_PENDING_TAKEOVER=1
        return 0
    fi

    if [[ -e "$SINGBOX_BIN" || -e "$SINGBOX_CONF" || -e "$SINGBOX_SERVICE" || -e "$SINGBOX_OPENRC_SERVICE" ]]; then
        echo -e "${RED}[错误] 检测到服务器已有非 vps-bootstrap 管理的 sing-box。${PLAIN}"
        echo -e "${YELLOW}为避免覆盖现有二进制、配置或服务，本脚本停止安装 sing-box。${PLAIN}"
        echo -e "${YELLOW}请先自行迁移/移除现有 sing-box，或继续使用原服务。${PLAIN}"
        return 1
    fi
    return 0
}

singbox_restore_failed_takeover() {
    [[ "${SINGBOX_PENDING_TAKEOVER:-0}" == "1" ]] || return 0
    [[ -f "$SINGBOX_ORIGINAL_BACKUP" && -f "$SINGBOX_ORIGINAL_BACKUP_SHA" ]] || return 1
    [[ "$(sha256sum "$SINGBOX_ORIGINAL_BACKUP" | awk '{print $1}')" == "$(cat "$SINGBOX_ORIGINAL_BACKUP_SHA")" ]] || return 1
    # The original was not managed; restore it and remove only newly created assets.
    cp -p -- "$SINGBOX_ORIGINAL_BACKUP" "$SINGBOX_BIN" || return 1
    rm -f -- "$SINGBOX_SERVICE" "$SINGBOX_OPENRC_SERVICE" "$SINGBOX_MANAGED_MARKER"
    service_daemon_reload || true
    rm -f -- "$SINGBOX_ORIGINAL_BACKUP" "$SINGBOX_ORIGINAL_BACKUP_SHA"
    return 0
}

mark_singbox_project_managed() {
    touch "$SINGBOX_MANAGED_MARKER" || return 1
    chmod 600 "$SINGBOX_MANAGED_MARKER"
}

ensure_project_config_dir() {
    local dir="$1" group="$2" marker="$3"
    if [[ -e "$dir" && ! -d "$dir" ]]; then
        echo -e "${RED}[错误] ${dir} 已存在但不是目录，停止操作。${PLAIN}"
        return 1
    fi
    if [[ ! -d "$dir" ]]; then
        mkdir -p "$dir" || return 1
        chown root:"$group" "$dir" || return 1
        chmod 750 "$dir" || return 1
        touch "$marker" || return 1
        chmod 600 "$marker"
    elif [[ -f "$marker" ]]; then
        chown root:"$group" "$dir" || return 1
        chmod 750 "$dir" || return 1
    fi
    return 0
}

ensure_singbox_user() {
    ensure_managed_system_user "$SINGBOX_USER" "$SINGBOX_GROUP" "$SINGBOX_USER_MARKER" "$SINGBOX_GROUP_MARKER"
}
ensure_singbox_config_dir() {
    ensure_project_config_dir "$SINGBOX_CONF_DIR" "$SINGBOX_GROUP" "$SINGBOX_DIR_MARKER"
}
write_singbox_service() {
    ensure_singbox_user || return 1
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        cat > "$SINGBOX_SERVICE" <<'SERVICE'
[Unit]
Description=sing-box service
Documentation=https://sing-box.sagernet.org
After=network.target nss-lookup.target network-online.target
Wants=network-online.target
[Service]
Type=simple
User=sing-box
Group=sing-box
ExecStart=/usr/local/bin/sing-box run -c /etc/sing-box/config.json
ExecReload=/bin/kill -HUP $MAINPID
Restart=on-failure
RestartSec=10s
LimitNOFILE=1048576
UMask=0077
NoNewPrivileges=true
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK
[Install]
WantedBy=multi-user.target
SERVICE
        service_daemon_reload || return 1
        service_enable sing-box || return 1
        return 0
    fi

    mkdir -p /var/log/ss2022 || return 1
    touch "$SINGBOX_OPENRC_LOG" || return 1
    chown "$SINGBOX_USER:$SINGBOX_GROUP" "$SINGBOX_OPENRC_LOG" || return 1
    chmod 640 "$SINGBOX_OPENRC_LOG"
    cat > "$SINGBOX_OPENRC_SERVICE" <<'SERVICE'
#!/sbin/openrc-run
description="sing-box service"
command="/usr/local/bin/sing-box"
command_args="run -c /etc/sing-box/config.json"
command_user="sing-box:sing-box"
supervisor="supervise-daemon"
pidfile="/run/sing-box.pid"
output_log="/var/log/ss2022/sing-box.log"
error_log="/var/log/ss2022/sing-box.log"
respawn_delay=10
respawn_max=0
umask=0077
depend() {
    need net
    use dns
}
SERVICE
    chmod 755 "$SINGBOX_OPENRC_SERVICE"
    if ! service_enable sing-box; then
        echo -e "${RED}[错误] OpenRC 无法把 sing-box 加入 default runlevel。${PLAIN}"
        rc-update show 2>&1 | grep -E 'sing-box|default' || true
        return 1
    fi
    return 0
}
install_singbox_core() {
    local arch s_arch="" expected_sha256="" tar_file="" target_url="" curl_family=""
    local success=0 download_url="" actual_sha256="" runtime_tmp=""

    singbox_assert_safe_ownership || return 1

    arch=$(uname -m)
    [[ "$NETWORK_MODE" == "ipv6" ]] && curl_family="-6" || curl_family="-4"

    case "$arch" in
        x86_64|amd64)
            s_arch="amd64"
            expected_sha256="646bc01bf128c32a12eb50d8690e387bba7504da7b1d65c704bd53916e38595a"
            ;;
        aarch64|arm64)
            s_arch="arm64"
            expected_sha256="7f8187b1d1d30258cd4fa70892eaa232649f8f28b294078eeac719579e14cf42"
            ;;
        *)
            echo -e "${RED}[错误] 暂不支持 CPU 架构: ${arch}${PLAIN}"
            return 1
            ;;
    esac

    if [[ -x "$SINGBOX_BIN" ]]; then
        local current=""
        current=$("$SINGBOX_BIN" version 2>/dev/null | head -n 1 | awk '{print $3}')
        echo -e "${YELLOW}>> 已检测到 sing-box ${current:-未知版本}；重新安装固定版本 ${SINGBOX_VERSION} 并校验 SHA256。${PLAIN}"
    else
        echo -e "${YELLOW}>> 下载 sing-box ${SINGBOX_VERSION} 并进行 SHA256 校验...${PLAIN}"
    fi

    tar_file="sing-box-${SINGBOX_VERSION}-linux-${s_arch}.tar.gz"
    target_url="https://github.com/SagerNet/sing-box/releases/download/v${SINGBOX_VERSION}/${tar_file}"
    local download_sources=(
        "$target_url"
        "https://ghproxy.net/${target_url}"
        "https://gh-proxy.com/${target_url}"
        "https://ghps.cc/${target_url}"
        "https://github.boki.moe/${target_url}"
    )

    cd /tmp || return 1
    rm -rf /tmp/ss2022-sb-temp "/tmp/ss2022-${tar_file}"
    for download_url in "${download_sources[@]}"; do
        echo -e "   尝试下载: ${CYAN}${download_url}${PLAIN}"
        rm -f "/tmp/ss2022-${tar_file}"
        if ! curl -fL "$curl_family" --retry 2 --retry-delay 1 --connect-timeout 8 --max-time 90             "$download_url" -o "/tmp/ss2022-${tar_file}"; then
            echo -e "${YELLOW}   下载失败，尝试下一个源。${PLAIN}"
            continue
        fi
        actual_sha256=$(sha256sum "/tmp/ss2022-${tar_file}" | awk '{print $1}')
        if [[ "$actual_sha256" != "$expected_sha256" ]]; then
            echo -e "${RED}   SHA256 校验失败，拒绝安装该文件！${PLAIN}"
            echo -e "${YELLOW}   期望: ${expected_sha256}${PLAIN}"
            echo -e "${YELLOW}   实际: ${actual_sha256}${PLAIN}"
            rm -f "/tmp/ss2022-${tar_file}"
            continue
        fi
        if ! tar -tzf "/tmp/ss2022-${tar_file}" >/dev/null 2>&1; then
            echo -e "${RED}   压缩包结构校验失败。${PLAIN}"
            rm -f "/tmp/ss2022-${tar_file}"
            continue
        fi
        success=1
        break
    done

    if [[ $success -ne 1 ]]; then
        echo -e "${RED}[错误] 所有下载源均失败或未通过 SHA256 校验。${PLAIN}"
        return 1
    fi

    mkdir -p /tmp/ss2022-sb-temp
    tar -xzf "/tmp/ss2022-${tar_file}" -C /tmp/ss2022-sb-temp --strip-components=1 || return 1
    if [[ ! -f /tmp/ss2022-sb-temp/sing-box ]]; then
        echo -e "${RED}[错误] 压缩包中未找到 sing-box 二进制。${PLAIN}"
        rm -rf /tmp/ss2022-sb-temp "/tmp/ss2022-${tar_file}"
        return 1
    fi

    if platform_is_alpine; then
        # sing-box 1.13 的官方普通 Linux amd64/arm64 release 为 purego 运行时，
        # 归档内同时携带 libcronet.so。Alpine 需要 gcompat，并必须保留完整运行时布局。
        if ! apk info -e gcompat >/dev/null 2>&1; then
            echo -e "${YELLOW}>> 安装 Alpine glibc 兼容层 gcompat...${PLAIN}"
            pkg_install gcompat || {
                echo -e "${RED}[错误] gcompat 安装失败。${PLAIN}"
                return 1
            }
        fi

        if [[ ! -f /tmp/ss2022-sb-temp/libcronet.so ]]; then
            echo -e "${RED}[错误] 官方 release 归档缺少 libcronet.so，拒绝安装不完整运行时。${PLAIN}"
            ls -la /tmp/ss2022-sb-temp 2>/dev/null || true
            return 1
        fi

        # dev5 可能留下包管理标记；只有确实由本脚本安装成功时才清理。
        if [[ -f "$SINGBOX_ALPINE_PKG_MARKER" ]]; then
            apk del sing-box >/dev/null 2>&1 || true
            rm -f "$SINGBOX_ALPINE_PKG_MARKER"
        fi

        runtime_tmp="${SINGBOX_ALPINE_RUNTIME_DIR}.new"
        rm -rf "$runtime_tmp"
        mkdir -p "$runtime_tmp" || return 1
        install -m 755 /tmp/ss2022-sb-temp/sing-box "$runtime_tmp/sing-box" || return 1
        install -m 755 /tmp/ss2022-sb-temp/libcronet.so "$runtime_tmp/libcronet.so" || return 1

        echo -e "${YELLOW}>> 验证 Alpine sing-box 完整运行时...${PLAIN}"
        if ! LD_LIBRARY_PATH="$runtime_tmp" "$runtime_tmp/sing-box" version >/dev/null 2>&1; then
            echo -e "${RED}[错误] gcompat + 官方完整 release 运行时仍无法执行。${PLAIN}"
            echo -e "${YELLOW}ldd 诊断：${PLAIN}"
            LD_LIBRARY_PATH="$runtime_tmp" ldd "$runtime_tmp/sing-box" 2>&1 || true
            echo -e "${YELLOW}gcompat 状态：${PLAIN}"
            apk info gcompat 2>&1 | head -n 20 || true
            rm -rf "$runtime_tmp"
            return 1
        fi

        rm -rf "$SINGBOX_ALPINE_RUNTIME_DIR"
        mv "$runtime_tmp" "$SINGBOX_ALPINE_RUNTIME_DIR" || return 1

        if ! command -v setcap >/dev/null 2>&1; then
            echo -e "${RED}[错误] Alpine 未找到 setcap；libcap-setcap 未正确安装。${PLAIN}"
            return 1
        fi
        setcap cap_net_bind_service=+ep "$SINGBOX_ALPINE_RUNTIME_BIN" || {
            echo -e "${RED}[错误] 无法为真实 sing-box 二进制设置低端口能力。${PLAIN}"
            return 1
        }

        if ! LD_LIBRARY_PATH="$SINGBOX_ALPINE_RUNTIME_DIR" "$SINGBOX_ALPINE_RUNTIME_BIN" version >/dev/null 2>&1; then
            echo -e "${RED}[错误] 设置 capability 后 sing-box 无法执行。${PLAIN}"
            getcap "$SINGBOX_ALPINE_RUNTIME_BIN" 2>/dev/null || true
            LD_LIBRARY_PATH="$SINGBOX_ALPINE_RUNTIME_DIR" ldd "$SINGBOX_ALPINE_RUNTIME_BIN" 2>&1 || true
            return 1
        fi

        cat > "$SINGBOX_BIN" <<'WRAPPER'
#!/bin/sh
RUNTIME_DIR="/usr/local/lib/ss2022/sing-box-runtime"
export LD_LIBRARY_PATH="$RUNTIME_DIR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$RUNTIME_DIR/sing-box" "$@"
WRAPPER
        chmod 755 "$SINGBOX_BIN"

        if ! "$SINGBOX_BIN" version >/dev/null 2>&1; then
            echo -e "${RED}[错误] Alpine sing-box 包装入口验证失败。${PLAIN}"
            return 1
        fi

        rm -rf /tmp/ss2022-sb-temp "/tmp/ss2022-${tar_file}"
        write_singbox_service || return 1
        mark_singbox_project_managed || return 1
        echo -e "${GREEN}✔ sing-box ${SINGBOX_VERSION}（Alpine + gcompat）核心与 OpenRC 服务已就绪。${PLAIN}"
        return 0
    fi

    # Back up only after the downloaded release passes verification, immediately before replacement.
    if [[ "${SINGBOX_PENDING_TAKEOVER:-0}" == "1" ]]; then
        cp -p -- "$SINGBOX_BIN" "$SINGBOX_ORIGINAL_BACKUP" || return 1
        sha256sum "$SINGBOX_ORIGINAL_BACKUP" | awk '{print $1}' > "$SINGBOX_ORIGINAL_BACKUP_SHA" || return 1
        chmod 600 "$SINGBOX_ORIGINAL_BACKUP_SHA" || return 1
    fi
    # Debian / Ubuntu: preserve the original binary on any failure before ownership is established.
    if ! install -m 755 /tmp/ss2022-sb-temp/sing-box "$SINGBOX_BIN"; then
        singbox_restore_failed_takeover || echo "[警告] 自动恢复失败，请保留备份并人工检查"
        return 1
    fi
    rm -rf /tmp/ss2022-sb-temp "/tmp/ss2022-${tar_file}"
    if ! "$SINGBOX_BIN" version >/dev/null 2>&1 || ! write_singbox_service || ! mark_singbox_project_managed; then
        echo -e "${RED}[错误] sing-box 安装/服务初始化失败，尝试恢复原二进制。${PLAIN}"
        singbox_restore_failed_takeover || echo "[警告] 自动恢复失败，请保留备份并人工检查"
        return 1
    fi
    echo -e "${GREEN}✔ sing-box ${SINGBOX_VERSION} 核心与服务管理已就绪。${PLAIN}"
    return 0
}
ensure_base_singbox_config() {
    ensure_singbox_user || return 1
    ensure_singbox_config_dir || return 1

    if [[ -f "$SINGBOX_CONF" ]]; then
        return 0
    fi

    cat > "$SINGBOX_CONF" <<'CONFIG'
{
  "log": {
    "level": "warn"
  },
  "inbounds": [],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ],
  "route": {
    "final": "direct"
  }
}
CONFIG
    chown root:"$SINGBOX_GROUP" "$SINGBOX_CONF"
    chmod 640 "$SINGBOX_CONF"
    "$SINGBOX_BIN" check -c "$SINGBOX_CONF" >/dev/null 2>&1 || return 1
    return 0
}

migrate_singbox_local_dns_prefer_go() {
    local candidate="" backup="" was_active=0

    singbox_is_project_managed || return 0
    [[ -f "$SINGBOX_CONF" && -x "$SINGBOX_BIN" ]] || return 0
    command -v jq >/dev/null 2>&1 || return 0

    # 仅处理本项目使用的 type=local + tag=local-dns。
    jq -e '
      any(.dns.servers[]?;
        (type == "object") and
        ((.type // "") == "local") and
        ((.tag // "") == "local-dns"))
    ' "$SINGBOX_CONF" >/dev/null 2>&1 || return 0

    # 已经是 prefer_go:true 时不重复修改。
    jq -e '
      any(.dns.servers[]?;
        (type == "object") and
        ((.type // "") == "local") and
        ((.tag // "") == "local-dns") and
        ((.prefer_go // false) != true))
    ' "$SINGBOX_CONF" >/dev/null 2>&1 || return 0

    candidate=$(mktemp "/etc/sing-box/.ss2022-dns-migrate.json.XXXXXX") || {
        echo -e "${RED}[错误] 无法创建 sing-box DNS 迁移候选配置；原配置保持不变。${PLAIN}"
        return 1
    }

    if ! jq '
      (.dns.servers[]?
        | select(
            (type == "object") and
            ((.type // "") == "local") and
            ((.tag // "") == "local-dns")
          )
        | .prefer_go) = true
    ' "$SINGBOX_CONF" > "$candidate"; then
        rm -f "$candidate"
        echo -e "${RED}[错误] sing-box DNS 迁移候选配置生成失败；原配置保持不变。${PLAIN}"
        return 1
    fi

    chown root:"$SINGBOX_GROUP" "$candidate" 2>/dev/null || true
    chmod 640 "$candidate" || {
        rm -f "$candidate"
        echo -e "${RED}[错误] 无法设置候选配置权限；原配置保持不变。${PLAIN}"
        return 1
    }

    echo -e "${YELLOW}>> 检测到旧版 local-dns 缺少 prefer_go:true，正在校验候选配置...${PLAIN}"
    if ! "$SINGBOX_BIN" check -c "$candidate"; then
        rm -f "$candidate"
        echo -e "${RED}[错误] 候选配置未通过 sing-box check；原配置保持不变。${PLAIN}"
        return 1
    fi

    backup=$(mktemp "/etc/sing-box/.ss2022-dns-rollback.json.XXXXXX") || {
        rm -f "$candidate"
        echo -e "${RED}[错误] 无法创建 DNS 迁移回滚备份；原配置保持不变。${PLAIN}"
        return 1
    }
    if ! cp -a "$SINGBOX_CONF" "$backup"; then
        rm -f "$candidate" "$backup"
        echo -e "${RED}[错误] 无法备份原 sing-box 配置；原配置保持不变。${PLAIN}"
        return 1
    fi

    if service_is_active sing-box; then
        was_active=1
    fi

    if ! mv -f "$candidate" "$SINGBOX_CONF"; then
        rm -f "$candidate" "$backup"
        echo -e "${RED}[错误] DNS 迁移配置替换失败；原配置保持不变。${PLAIN}"
        return 1
    fi
    chown root:"$SINGBOX_GROUP" "$SINGBOX_CONF" 2>/dev/null || true
    chmod 640 "$SINGBOX_CONF"

    # 原服务正在运行时才重启；若用户原本停止服务，升级不会擅自启动。
    if [[ $was_active -eq 1 ]]; then
        if ! service_restart sing-box; then
            echo -e "${RED}[错误] sing-box 使用新 DNS 配置启动失败，正在自动回滚...${PLAIN}"
            if mv -f "$backup" "$SINGBOX_CONF"; then
                chown root:"$SINGBOX_GROUP" "$SINGBOX_CONF" 2>/dev/null || true
                chmod 640 "$SINGBOX_CONF" 2>/dev/null || true
                if service_restart sing-box; then
                    echo -e "${YELLOW}✔ 已恢复原配置并重新启动 sing-box。${PLAIN}"
                else
                    echo -e "${RED}[严重] 原配置已恢复，但 sing-box 仍无法重新启动，请检查日志。${PLAIN}"
                fi
            else
                echo -e "${RED}[严重] 新配置启动失败且旧配置回滚失败，请立即检查 ${SINGBOX_CONF}。${PLAIN}"
            fi
            return 1
        fi
    fi

    rm -f "$backup"
    echo -e "${GREEN}✔ local-dns 已安全迁移为 prefer_go:true。${PLAIN}"
    return 0
}

apply_singbox_candidate() {
    local candidate="$1"
    local conf_dir="/etc/sing-box"
    local backup="" had_old=0 inbound_count=0

    if [[ ! -f "$candidate" ]]; then
        echo -e "${RED}[错误] 候选配置不存在。${PLAIN}"
        return 1
    fi

    echo -e "${YELLOW}>> 校验新 sing-box 配置...${PLAIN}"
    if ! "$SINGBOX_BIN" check -c "$candidate"; then
        echo -e "${RED}[错误] 新配置未通过 sing-box check，原配置保持不变。${PLAIN}"
        rm -f "$candidate"
        return 1
    fi

    if [[ -f "$SINGBOX_CONF" ]]; then
        had_old=1
        backup=$(mktemp "${conf_dir}/.ss2022-config-rollback.XXXXXX") || {
            rm -f "$candidate"
            return 1
        }
        cp -a "$SINGBOX_CONF" "$backup" || {
            rm -f "$candidate" "$backup"
            return 1
        }
        chown root:"$SINGBOX_GROUP" "$backup"
        chmod 640 "$backup"
    fi

    mv -f "$candidate" "$SINGBOX_CONF" || {
        rm -f "$candidate" "$backup"
        return 1
    }
    chown root:"$SINGBOX_GROUP" "$SINGBOX_CONF"
    chmod 640 "$SINGBOX_CONF"

    inbound_count=$(jq '.inbounds | length' "$SINGBOX_CONF" 2>/dev/null || echo 0)

    if [[ "$inbound_count" -eq 0 ]]; then
        service_stop sing-box >/dev/null 2>&1 || true
        rm -f "$backup"
        echo -e "${GREEN}✔ sing-box 配置已更新，当前无活动入口，服务已停止。${PLAIN}"
        return 0
    fi

    if ! service_restart sing-box; then
        echo -e "${RED}[错误] sing-box 使用新配置启动失败，正在自动回滚...${PLAIN}"
        if [[ $had_old -eq 1 && -f "$backup" ]]; then
            mv -f "$backup" "$SINGBOX_CONF"
            chown root:"$SINGBOX_GROUP" "$SINGBOX_CONF"
            chmod 640 "$SINGBOX_CONF"
            if service_restart sing-box; then
                echo -e "${YELLOW}✔ 已恢复原配置并重新启动服务。${PLAIN}"
            else
                echo -e "${RED}[严重] 原配置已恢复，但 sing-box 仍无法启动。${PLAIN}"
            fi
        else
            rm -f "$SINGBOX_CONF"
            service_stop sing-box >/dev/null 2>&1 || true
        fi
        return 1
    fi

    rm -f "$backup"
    echo -e "${GREEN}✔ 新配置校验通过并已安全切换。${PLAIN}"
    return 0
}

update_singbox_inbounds() {
    local remove_tags_json="$1"
    local add_inbounds_json="$2"
    local tmp=""

    ensure_base_singbox_config || return 1

    tmp=$(mktemp "/etc/sing-box/.ss2022-config.json.XXXXXX") || return 1
    chmod 600 "$tmp"

    if ! jq \
        --argjson remove_tags "$remove_tags_json" \
        --argjson add_items "$add_inbounds_json" \
        '
        .log = (.log // {"level":"warn"}) |
        .inbounds = (
          ((.inbounds // []) | map(select((.tag // "") as $t | ($remove_tags | index($t) | not))))
          + $add_items
        ) |
        .outbounds = (
          if ((.outbounds // []) | map(.tag // "") | index("direct")) == null
          then ((.outbounds // []) + [{"type":"direct","tag":"direct"}])
          else .outbounds
          end
        ) |
        .route = (.route // {}) |
        .route.final = (.route.final // "direct")
        ' "$SINGBOX_CONF" > "$tmp"; then
        rm -f "$tmp"
        echo -e "${RED}[错误] sing-box 配置合并失败。${PLAIN}"
        return 1
    fi

    apply_singbox_candidate "$tmp"
}

singbox_config_port_conflict() {
    local port="$1"
    local excluded_tags_json="${2:-[]}"

    [[ -f "$SINGBOX_CONF" ]] || return 1
    jq -e \
        --argjson p "$port" \
        --argjson excluded "$excluded_tags_json" '
        .inbounds[]?
        | select((.listen_port // 0) == $p)
        | select((.tag // "") as $t | ($excluded | index($t) | not))
        ' "$SINGBOX_CONF" >/dev/null 2>&1
}

port_in_use_by_other_process() {
    local port="$1"
    local allowed_pid="${2:-}"
    local lines conflicts

    lines=$(ss -H -lntup 2>/dev/null | awk -v p="$port" '
        {
          addr=$5
          n=split(addr,a,":")
          if (a[n] == p) print
        }')
    [[ -z "$lines" ]] && return 1

    if [[ "$allowed_pid" =~ ^[0-9]+$ && "$allowed_pid" -gt 0 ]]; then
        conflicts=$(printf '%s\n' "$lines" | grep -v "pid=${allowed_pid}," || true)
        [[ -z "$conflicts" ]] && return 1
    fi

    printf '%s\n' "$lines"
    return 0
}

port_is_available_for_singbox_mode() {
    local port="$1"
    local excluded_tags_json="${2:-[]}"
    local sb_pid=""

    if singbox_config_port_conflict "$port" "$excluded_tags_json"; then
        echo -e "${RED}[错误] 端口 ${port} 已被其他 sing-box 协议入口配置占用。${PLAIN}"
        return 1
    fi

    sb_pid=$(service_main_pid sing-box 2>/dev/null || true)
    if port_in_use_by_other_process "$port" "$sb_pid" >/tmp/ss2022-port-conflict.$$ 2>/dev/null; then
        echo -e "${RED}[错误] 端口 ${port} 已被其他进程占用：${PLAIN}"
        cat /tmp/ss2022-port-conflict.$$ 2>/dev/null || true
        rm -f /tmp/ss2022-port-conflict.$$
        return 1
    fi
    rm -f /tmp/ss2022-port-conflict.$$ 2>/dev/null || true
    return 0
}

validate_port_number() {
    local port="$1"
    [[ "$port" =~ ^[0-9]+$ ]] && [[ "$port" -ge 1 ]] && [[ "$port" -le 65535 ]]
}

ask_singbox_port() {
    local prompt="$1" default="$2" excluded_tags_json="$3"
    local input=""

    while true; do
        read -rp "${prompt} [默认: ${default}]: " input
        input=${input:-$default}

        if ! validate_port_number "$input"; then
            echo -e "${RED}输入无效，请输入 1-65535。${PLAIN}"
            continue
        fi

        if ! port_is_available_for_singbox_mode "$input" "$excluded_tags_json"; then
            continue
        fi

        PORT="$input"
        return 0
    done
}

validate_ss2022_key() {
    local key="$1"
    local expected_bytes="$2"
    local tmp="" decoded_bytes=""

    [[ -n "$key" ]] || return 1
    [[ "$key" =~ ^[A-Za-z0-9+/]+={0,2}$ ]] || return 1

    tmp=$(mktemp /tmp/ss2022-keycheck.XXXXXX) || return 1
    if ! printf '%s' "$key" | base64 --decode > "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        return 1
    fi

    decoded_bytes=$(wc -c < "$tmp" | tr -d ' ')
    rm -f "$tmp"
    [[ "$decoded_bytes" -eq "$expected_bytes" ]]
}

get_ss_cipher_and_key() {
    local cipher_choice auto_key=""

    echo ""
    echo "请选择 SS2022 加密算法："
    echo "  1) 2022-blake3-aes-128-gcm（推荐，高吞吐低开销）"
    echo "  2) 2022-blake3-aes-256-gcm（32 字节密钥）"
    read -rp "请选择 [默认: 1]: " cipher_choice
    cipher_choice=${cipher_choice:-1}

    if [[ "$cipher_choice" == "2" ]]; then
        METHOD="2022-blake3-aes-256-gcm"
        KEY_BYTES=32
    else
        METHOD="2022-blake3-aes-128-gcm"
        KEY_BYTES=16
    fi

    read -rp "是否自动生成合规随机密钥？[Y/n]: " auto_key
    auto_key=${auto_key:-Y}

    if [[ "$auto_key" =~ ^[Yy]$ ]]; then
        SS_KEY=$(openssl rand -base64 "$KEY_BYTES") || return 1
        echo -e "已生成密钥: ${GREEN}${SS_KEY}${PLAIN}"
    else
        while true; do
            read -rp "请输入自定义 ${KEY_BYTES} 字节 Base64 密钥: " SS_KEY
            if validate_ss2022_key "$SS_KEY" "$KEY_BYTES"; then
                echo -e "${GREEN}✔ 自定义密钥格式及长度校验通过。${PLAIN}"
                break
            fi
            echo -e "${RED}[错误] 密钥必须是有效标准 Base64，且解码后正好为 ${KEY_BYTES} 字节。${PLAIN}"
        done
    fi
    return 0
}

get_public_ipv4() {
    local ip="" connect_timeout="${1:-5}" max_time="${2:-10}"
    ip=$(curl -4fsS --connect-timeout "$connect_timeout" --max-time "$max_time" https://api.ipify.org 2>/dev/null) || true
    [[ -z "$ip" ]] && ip=$(curl -4fsS --connect-timeout "$connect_timeout" --max-time "$max_time" https://ip.sb 2>/dev/null) || true

    if [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        printf '%s' "$ip"
        return 0
    fi
    return 1
}

# An IP-echo service measures outbound SNAT/WARP, never a proxy's inbound address.
ipv4_is_public_unicast() {
    local ip="${1:-}" a b c d
    [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    IFS=. read -r a b c d <<<"$ip"
    a=$((10#$a)); b=$((10#$b)); c=$((10#$c)); d=$((10#$d))
    (( a >= 1 && a <= 223 && b <= 255 && c <= 255 && d <= 255 )) || return 1
    (( a != 10 && a != 127 )) || return 1
    (( a != 100 || b < 64 || b > 127 )) || return 1
    (( a != 169 || b != 254 )) || return 1
    (( a != 172 || b < 16 || b > 31 )) || return 1
    (( a != 192 || b != 168 )) || return 1
    (( a != 192 || b != 0 || c != 0 )) || return 1
    (( a != 192 || b != 0 || c != 2 )) || return 1
    (( a != 198 || (b != 18 && b != 19) )) || return 1
    (( a != 198 || b != 51 || c != 100 )) || return 1
    (( a != 203 || b != 0 || c != 113 )) || return 1
    return 0
}

get_inbound_ipv4() {
    local nic cidr address
    local -a candidates=()
    # A VPS behind cloud NAT, or one with multiple IPv4 addresses, needs explicit input.
    while read -r nic cidr; do
        case "${nic%%@*}" in
            lo|wg*|tun*|tap*|warp*|WARP*|tailscale*|docker*|veth*|br-*) continue ;;
        esac
        address="${cidr%%/*}"
        ipv4_is_public_unicast "$address" || continue
        if [[ ! " ${candidates[*]} " == *" $address "* ]]; then
            candidates+=("$address")
        fi
    done < <(ip -o -4 addr show scope global 2>/dev/null | awk '$3=="inet" {print $2, $4}')
    (( ${#candidates[@]} == 1 )) || return 1
    printf '%s' "${candidates[0]}"
}

warn_ingress_ipv4_mismatch() {
    local saved="${1:-}" detected=""
    ipv4_is_public_unicast "$saved" || return 0
    detected=$(get_inbound_ipv4 2>/dev/null || true)
    if [[ -n "$detected" && "$saved" != "$detected" ]]; then
        echo -e "${YELLOW}[请核对] 节点保存的入口 IPv4=$saved；本机公网网卡候选=$detected。可能存在 NAT / 旧版误填出口 IP；不自动改写节点。${PLAIN}"
    fi
}

get_public_ipv6() {
    local ip=""
    ip=$(curl -6fsS --connect-timeout 5 --max-time 10 https://api6.ipify.org 2>/dev/null) || true
    [[ -z "$ip" ]] && ip=$(curl -6fsS --connect-timeout 5 --max-time 10 https://6.ident.me 2>/dev/null) || true

    if [[ "$ip" == *:* ]]; then
        printf '%s' "$ip"
        return 0
    fi
    return 1
}

get_global_ipv6() {
    local ip6=""
    ip6=$(ip -6 addr show scope global 2>/dev/null | grep -v 'temporary' | grep 'inet6 ' | awk '{print $2}' | cut -d/ -f1 | head -n 1)
    [[ -n "$ip6" ]] || return 1
    printf '%s' "$ip6"
}

ask_server_host() {
    local detected="" input=""

    SERVER_HOST_V4=""
    SERVER_HOST_V6=""

    case "$NETWORK_MODE" in
        ipv6)
            detected=$(get_public_ipv6 2>/dev/null || get_global_ipv6 2>/dev/null || true)
            SERVER_HOST_V6="$detected"
            ;;
        dual)
            SERVER_HOST_V4=$(get_inbound_ipv4 2>/dev/null || true)
            SERVER_HOST_V6=$(get_public_ipv6 2>/dev/null || get_global_ipv6 2>/dev/null || true)
            detected="$SERVER_HOST_V4"
            echo -e "${GREEN}检测到双栈入站候选地址（网卡）：${PLAIN}"
            echo -e "  IPv4: ${CYAN}${SERVER_HOST_V4:-未检测到}${PLAIN}"
            echo -e "  IPv6: ${CYAN}${SERVER_HOST_V6:-未检测到}${PLAIN}"
            ;;
        *)
            detected=$(get_inbound_ipv4 2>/dev/null || true)
            SERVER_HOST_V4="$detected"
            ;;
    esac

    if [[ -n "$detected" ]]; then
        echo "  自动候选来自本机网卡，不是 ipify/WARP 出口；若 VPS 使用 NAT，请按控制台实际入口地址覆盖。"
        read -rp "服务器地址/域名 [回车默认使用: ${detected}]: " input
        SERVER_HOST=${input:-$detected}
    else
        while [[ -z "$input" ]]; do
            echo -e "${YELLOW}[提示] 无法唯一确认本机入口 IPv4（可能是云 NAT 或多地址）；请使用 VPS 控制台分配的入口公网 IP/域名，切勿填写 WARP 出口 IP。${PLAIN}"
            read -rp "请输入真实入站服务器地址/域名: " input
        done
        SERVER_HOST="$input"
    fi

    # Preserve explicitly entered cloud-NAT/public hostname in dual-stack IPv4 exports.
    case "$NETWORK_MODE" in
        ipv6) SERVER_HOST_V6="$SERVER_HOST" ;;
        *) SERVER_HOST_V4="$SERVER_HOST" ;;
    esac
}
urlencode() {
    local value="$1"
    jq -nr --arg v "$value" '$v|@uri'
}

format_host_for_uri() {
    local host="$1"
    if [[ "$host" == *:* && "$host" != \[*\] ]]; then
        printf '[%s]' "$host"
    else
        printf '%s' "$host"
    fi
}

show_qr() {
    local payload="$1"
    if command -v qrencode &>/dev/null; then
        echo -e "${YELLOW}【二维码】${PLAIN}"
        qrencode -t ANSIUTF8 "$payload" 2>/dev/null || true
    fi
}

# ==============================================================================
# [05] 节点参数与客户端配置输出
# ==============================================================================

show_ss_details_single() {
    local host="$1" port="$2" method="$3" pass="$4"
    local tag="${5:-$(default_node_name ss)}"
    local url_host method_enc pass_enc tag_enc ss_url

    url_host=$(format_host_for_uri "$host")
    method_enc=$(urlencode "$method")
    pass_enc=$(urlencode "$pass")
    tag_enc=$(urlencode "$tag")
    ss_url="ss://${method_enc}:${pass_enc}@${url_host}:${port}#${tag_enc}"

    echo ""
    echo -e "${CYAN}════════════════════ SS2022 节点配置 ════════════════════${PLAIN}"
    echo -e "  节点名称 (name): ${GREEN}${tag}${PLAIN}"
    echo "  协议 (protocol): ss"
    echo -e "  地址 (address): ${CYAN}${host}${PLAIN}"
    echo -e "  端口 (port): ${CYAN}${port}${PLAIN}"
    echo -e "  加密方式 (cipher): ${CYAN}${method}${PLAIN}"
    echo -e "  密码 (password): ${CYAN}${pass}${PLAIN}"
    echo -e "  UDP 转发 (udp): ${GREEN}开启${PLAIN}"
    echo ""
    echo -e "${YELLOW}【通用 URI / SIP002】${PLAIN}"
    echo -e "${GREEN}${ss_url}${PLAIN}"
    echo ""
    echo -e "${YELLOW}【Surge】${PLAIN}"
    echo -e "${GREEN}${tag} = ss, ${host}, ${port}, encrypt-method=${method}, password=\"${pass}\", udp-relay=true${PLAIN}"
    echo ""
    echo -e "${YELLOW}【Loon】${PLAIN}"
    echo -e "${GREEN}${tag} = Shadowsocks,${host},${port},${method},\"${pass}\",fast-open=false,udp=true${PLAIN}"
    echo ""
    echo -e "${YELLOW}【FlClash / Mihomo】${PLAIN}"
    cat <<YAML
- name: "${tag}"
  type: ss
  server: "${host}"
  port: ${port}
  cipher: ${method}
  password: "${pass}"
  udp: true
YAML
    echo ""
    echo -e "${YELLOW}【Shadowrocket】${PLAIN}"
    echo -e "${GREEN}${tag} = ss,${host},${port},password=${pass},method=${method},udp=1${PLAIN}"
    echo -e "${YELLOW}[提示] Shadowrocket 也可直接复制/扫描上面的通用 SS URI 导入。${PLAIN}"
    echo ""
    show_qr "$ss_url"
    echo -e "${CYAN}═════════════════════════════════════════════════════════${PLAIN}"
}

show_ss_details() {
    local host="$1" port="$2" method="$3" pass="$4"
    local tag="${5:-$(default_node_name ss)}"
    local host_v4="${6:-}" host_v6="${7:-}"

    if [[ -n "$host_v4" && -n "$host_v6" && "$host_v4" != "$host_v6" ]]; then
        echo ""
        echo -e "${CYAN}检测到双栈入站：以下两个节点连接同一 SS2022 服务，共用端口和密钥。${PLAIN}"
        show_ss_details_single "$host_v4" "$port" "$method" "$pass" "${tag}-IPv4"
        show_ss_details_single "$host_v6" "$port" "$method" "$pass" "${tag}-IPv6"
    else
        show_ss_details_single "$host" "$port" "$method" "$pass" "$tag"
    fi
}

show_shadowtls_details_single() {
    local host="$1" port="$2" method="$3" ss_pass="$4" stls_pass="$5" sni="$6" udp_enabled="$7" udp_port="$8"
    local tag="${9:-$(default_node_name shadowtls)}"
    local surge_udp="udp-relay=false" loon_udp="udp=false" mihomo_udp="false"
    local qr_payload

    if [[ "$udp_enabled" == "true" ]]; then
        surge_udp="udp-relay=true, udp-port=${udp_port}"
        loon_udp="udp-port=${udp_port},udp=true"
        # Mihomo 的 SS+ShadowTLS 客户端配置没有独立 udp-port 字段；不要错误指向 ShadowTLS TCP 端口。
        mihomo_udp="false"
    fi

    echo ""
    echo -e "${CYAN}════════════════ SS2022 + ShadowTLS v3 配置 ════════════════${PLAIN}"
    echo -e "  节点名称 (name): ${GREEN}${tag}${PLAIN}"
    echo "  协议 (protocol): SS2022 + ShadowTLS v3"
    echo -e "  地址 (address): ${CYAN}${host}${PLAIN}"
    echo -e "  TCP 端口 (port): ${CYAN}${port}${PLAIN}"
    echo -e "  SS2022 加密方式 (cipher): ${CYAN}${method}${PLAIN}"
    echo -e "  SS2022 密码 (password): ${CYAN}${ss_pass}${PLAIN}"
    echo -e "  ShadowTLS 密码 (shadow-tls-password): ${CYAN}${stls_pass}${PLAIN}"
    echo -e "  伪装域名 (sni): ${CYAN}${sni}${PLAIN}"
    if [[ "$udp_enabled" == "true" ]]; then
        echo -e "  UDP 转发 (udp): ${GREEN}开启，UDP 端口 (udp-port): ${udp_port}${PLAIN}"
    else
        echo -e "  UDP 转发 (udp): ${YELLOW}关闭${PLAIN}"
    fi
    echo ""
    echo -e "${YELLOW}【通用参数】${PLAIN}"
    cat <<EOF
协议: SS2022 + ShadowTLS v3
服务器: ${host}
TCP端口: ${port}
加密: ${method}
SS2022密钥: ${ss_pass}
ShadowTLS密码: ${stls_pass}
ShadowTLS SNI: ${sni}
EOF
    if [[ "$udp_enabled" == "true" ]]; then
        echo "UDP端口: ${udp_port}"
    else
        echo "UDP: 关闭"
    fi
    echo ""
    echo -e "${YELLOW}【Surge】${PLAIN}"
    echo -e "${GREEN}${tag} = ss, ${host}, ${port}, encrypt-method=${method}, password=\"${ss_pass}\", ${surge_udp}, shadow-tls-password=\"${stls_pass}\", shadow-tls-version=3, shadow-tls-sni=${sni}${PLAIN}"
    echo ""
    echo -e "${YELLOW}【Loon】${PLAIN}"
    echo -e "${GREEN}${tag} = Shadowsocks,${host},${port},${method},\"${ss_pass}\",shadow-tls-password=\"${stls_pass}\",shadow-tls-sni=${sni},shadow-tls-version=3,${loon_udp},fast-open=false${PLAIN}"
    echo ""
    echo -e "${YELLOW}【FlClash / Mihomo】${PLAIN}"
    cat <<YAML
- name: "${tag}"
  type: ss
  server: "${host}"
  port: ${port}
  cipher: ${method}
  password: "${ss_pass}"
  udp: ${mihomo_udp}
  plugin: shadow-tls
  plugin-opts:
    host: "${sni}"
    password: "${stls_pass}"
    version: 3
YAML
    if [[ "$udp_enabled" == "true" ]]; then
        echo -e "${YELLOW}[提示] FlClash/Mihomo 的 ShadowTLS SS 节点没有 Surge/Loon 的独立 udp-port 参数，因此这里安全地保持 udp:false；TCP ShadowTLS 不受影响。${PLAIN}"
    fi
    echo ""
    echo -e "${YELLOW}【Shadowrocket】${PLAIN}"
    echo "类型: Shadowsocks"
    echo "地址: ${host}"
    echo "端口: ${port}"
    echo "加密方法: ${method}"
    echo "密码: ${ss_pass}"
    echo "ShadowTLS: v3"
    echo "ShadowTLS 密码: ${stls_pass}"
    echo "SNI: ${sni}"
    if [[ "$udp_enabled" == "true" ]]; then
        echo "UDP: 开启；独立 UDP 端口: ${udp_port}（若当前 Shadowrocket 版本无独立 UDP 端口字段，则仅使用 TCP）"
    else
        echo "UDP: 关闭"
    fi
    echo ""
    qr_payload=$(jq -cn --arg type "ss2022-shadowtls" --arg name "$tag" --arg server "$host" --argjson port "$port" --arg cipher "$method" --arg password "$ss_pass" --arg stls_password "$stls_pass" --arg sni "$sni" --arg udp "$udp_enabled" --arg udp_port "$udp_port" '{type:$type,name:$name,server:$server,port:$port,cipher:$cipher,password:$password,shadow_tls:{version:3,password:$stls_password,sni:$sni},udp:($udp=="true"),udp_port:(if $udp_port=="" then null else ($udp_port|tonumber) end)}')
    show_qr "$qr_payload"
    echo -e "${YELLOW}[二维码说明] SS2022+ShadowTLS 尚无统一跨客户端 URI；二维码保存完整参数，客户端仍应使用上面的对应格式。${PLAIN}"
    echo -e "${CYAN}════════════════════════════════════════════════════════════${PLAIN}"
}

show_shadowtls_details() {
    local host="$1" port="$2" method="$3" ss_pass="$4" stls_pass="$5" sni="$6" udp_enabled="$7" udp_port="$8"
    local tag="${9:-$(default_node_name shadowtls)}"
    local host_v4="${10:-}" host_v6="${11:-}"

    if [[ -n "$host_v4" && -n "$host_v6" && "$host_v4" != "$host_v6" ]]; then
        echo ""
        echo -e "${CYAN}检测到双栈入站：以下两个节点连接同一 ShadowTLS 服务，共用 TCP/UDP 端口与密钥。${PLAIN}"
        show_shadowtls_details_single "$host_v4" "$port" "$method" "$ss_pass" "$stls_pass" "$sni" "$udp_enabled" "$udp_port" "${tag}-IPv4"
        show_shadowtls_details_single "$host_v6" "$port" "$method" "$ss_pass" "$stls_pass" "$sni" "$udp_enabled" "$udp_port" "${tag}-IPv6"
    else
        show_shadowtls_details_single "$host" "$port" "$method" "$ss_pass" "$stls_pass" "$sni" "$udp_enabled" "$udp_port" "$tag"
    fi
}

show_vless_details() {
    local host="$1" port="$2" uuid="$3" sni="$4" public_key="$5" short_id="$6"
    local tag="${7:-$(default_node_name vless)}"
    local url_host
    local tag_enc vless_uri

    url_host=$(format_host_for_uri "$host")
    tag_enc=$(urlencode "$tag")
    vless_uri="vless://${uuid}@${url_host}:${port}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=$(urlencode "$sni")&fp=chrome&pbk=$(urlencode "$public_key")&sid=${short_id}&type=tcp#${tag_enc}"

    echo ""
    echo -e "${CYAN}════════════════════ VLESS Reality 配置 ════════════════════${PLAIN}"
    echo -e "  节点名称 (name): ${GREEN}${tag}${PLAIN}"
    echo "  协议 (protocol): vless"
    echo -e "  地址 (address): ${CYAN}${host}${PLAIN}"
    echo -e "  端口 (port): ${CYAN}${port}${PLAIN}"
    echo -e "  用户 ID (id): ${CYAN}${uuid}${PLAIN}"
    echo -e "  流控 (flow): ${CYAN}xtls-rprx-vision${PLAIN}"
    echo "  传输层安全 (TLS): reality"
    echo -e "  伪装域名 (sni): ${CYAN}${sni}${PLAIN}"
    echo -e "  公钥 (pbk): ${CYAN}${public_key}${PLAIN}"
    echo -e "  ShortId (sid): ${CYAN}${short_id}${PLAIN}"
    echo ""
    echo -e "${YELLOW}【通用 VLESS URI】${PLAIN}"
    echo -e "${GREEN}${vless_uri}${PLAIN}"
    echo ""
    echo -e "${YELLOW}【Surge iOS 6.0.0+ / Mac 6.12.0+】${PLAIN}"
    # 官方 VLESS + REALITY + XTLS Vision: REALITY 公钥即隐含 TLS，
    # Surge 使用自身 BoringSSL ClientHello，不能照搬分享链接的 fp 参数。
    # VLESS 的 UDP/XUDP 原生支持，不需要附加 udp-relay=true。
    local surge_vless_line="${tag} = vless, ${host}, ${port}, username=${uuid}, flow=xtls-rprx-vision, sni=${sni}, reality-public-key=${public_key}"
    [[ -z "$short_id" ]] || surge_vless_line+=", reality-short-id=${short_id}"
    echo -e "${GREEN}${surge_vless_line}${PLAIN}"
    echo ""
    echo -e "${YELLOW}【Loon】${PLAIN}"
    echo -e "${GREEN}${tag} = VLESS,${host},${port},\"${uuid}\",transport=tcp,flow=xtls-rprx-vision,public-key=\"${public_key}\",short-id=${short_id},over-tls=true,sni=${sni},udp=true${PLAIN}"
    echo ""
    echo -e "${YELLOW}【FlClash / Mihomo】${PLAIN}"
    cat <<YAML
- name: "${tag}"
  type: vless
  server: "${host}"
  port: ${port}
  uuid: "${uuid}"
  network: tcp
  tls: true
  udp: true
  flow: xtls-rprx-vision
  servername: "${sni}"
  reality-opts:
    public-key: "${public_key}"
    short-id: "${short_id}"
  client-fingerprint: chrome
YAML
    echo ""
    echo -e "${YELLOW}【Shadowrocket】${PLAIN}"
    echo -e "${GREEN}推荐直接复制/扫描上面的通用 VLESS URI 导入。${PLAIN}"
    echo "类型: VLESS / Reality"
    echo "地址: ${host}:${port}"
    echo "UUID: ${uuid}"
    echo "Flow: xtls-rprx-vision"
    echo "SNI: ${sni}"
    echo "Public Key: ${public_key}"
    echo "Short ID: ${short_id}"
    echo "Fingerprint: chrome"
    echo ""
    show_qr "$vless_uri"
    echo -e "${CYAN}════════════════════════════════════════════════════════════${PLAIN}"
}

show_snell_details() {
    local host="$1" port="$2" psk="$3"
    local tag="${4:-$(default_node_name snell)}"
    local surge_line qr_payload
    surge_line="${tag} = snell, ${host}, ${port}, psk=\"${psk}\", version=5, reuse=true, tfo=true"

    echo ""
    echo -e "${CYAN}════════════════════ Snell v5 配置 ════════════════════${PLAIN}"
    echo -e "  节点名称 (name): ${GREEN}${tag}${PLAIN}"
    echo "  协议 (protocol): snell"
    echo -e "  地址 (address): ${CYAN}${host}${PLAIN}"
    echo -e "  端口 (port): ${CYAN}${port}${PLAIN}"
    echo -e "  预共享密钥 (psk): ${CYAN}${psk}${PLAIN}"
    echo -e "  版本 (version): ${CYAN}5${PLAIN}"
    echo -e "  UDP 转发 (udp): ${GREEN}Snell v5 原生支持${PLAIN}"
    echo ""
    echo -e "${YELLOW}【通用参数】${PLAIN}"
    echo "协议: Snell v5"
    echo "服务器: ${host}"
    echo "端口: ${port}"
    echo "PSK: ${psk}"
    echo "version: 5"
    echo ""
    echo -e "${YELLOW}【Surge】${PLAIN}"
    echo -e "${GREEN}${surge_line}${PLAIN}"
    echo ""
    echo -e "${YELLOW}【Loon】${PLAIN}"
    echo -e "${YELLOW}Loon 官方当前协议列表不包含 Snell，不生成伪配置。${PLAIN}"
    echo ""
    echo -e "${YELLOW}【FlClash / Mihomo】${PLAIN}"
    cat <<YAML
- name: "${tag}"
  type: snell
  server: "${host}"
  port: ${port}
  psk: "${psk}"
  version: 5
  reuse: true
  udp: true
YAML
    echo -e "${YELLOW}[提示] Mihomo 提供 Snell 兼容实现；Snell 官方定位仍主要面向 Surge。${PLAIN}"
    echo ""
    echo -e "${YELLOW}【Shadowrocket】${PLAIN}"
    echo "类型: Snell"
    echo "地址: ${host}"
    echo "端口: ${port}"
    echo "PSK/密码: ${psk}"
    echo "版本: 5"
    echo "UDP: 开启"
    echo ""
    qr_payload=$(jq -cn --arg type "snell" --arg name "$tag" --arg server "$host" --argjson port "$port" --arg psk "$psk" '{type:$type,name:$name,server:$server,port:$port,psk:$psk,version:5,udp:true}')
    show_qr "$qr_payload"
    echo -e "${YELLOW}[二维码说明] Snell 没有统一的跨客户端分享 URI；二维码保存完整参数。${PLAIN}"
    echo -e "${CYAN}═════════════════════════════════════════════════════════${PLAIN}"
}

select_network_mode_for_update() {
    local current_network="$1"
    local require_time_sync="${2:-yes}"
    local allow_dual="${3:-no}"
    local default_choice="1" n="" max_choice="2"

    [[ "$current_network" == "ipv6" ]] && default_choice="2"
    if [[ "$allow_dual" == "yes" ]]; then
        max_choice="3"
        [[ "$current_network" == "dual" ]] && default_choice="3"
    fi

    while true; do
        echo ""
        echo "请选择 VPS 入站网络模式："
        echo "  1) IPv4（监听 0.0.0.0）"
        echo "  2) IPv6-only（监听 ::，启用 IPv6 Keepalive）"
        if [[ "$allow_dual" == "yes" ]]; then
            echo "  3) IPv4 + IPv6 双栈（监听 ::，同时输出 IPv4 / IPv6 节点）"
        fi
        echo "  0) 取消"
        read -rp "请选择 [0-${max_choice}，默认: ${default_choice}]: " n
        n=${n:-$default_choice}

        case "$n" in
            1)
                NETWORK_MODE="ipv4"
                LISTEN_ADDR="0.0.0.0"
                SERVER_HOST_V4=""
                SERVER_HOST_V6=""
                prepare_ipv4_env "$require_time_sync" || return 1
                disable_keepalive_for_ipv4
                return 0
                ;;
            2)
                NETWORK_MODE="ipv6"
                LISTEN_ADDR="::"
                SERVER_HOST_V4=""
                SERVER_HOST_V6=""
                prepare_ipv6_env "$require_time_sync" || return 1
                setup_keepalive || return 1
                return 0
                ;;
            3)
                [[ "$allow_dual" == "yes" ]] || { echo -e "${RED}当前协议暂未开放双栈入站。${PLAIN}"; continue; }
                NETWORK_MODE="dual"
                LISTEN_ADDR="::"
                prepare_dualstack_env "$require_time_sync" || return 1
                return 0
                ;;
            0) return 1 ;;
            *) echo -e "${RED}输入无效。${PLAIN}" ;;
        esac
    done
}
ask_server_host_with_default() {
    local current_host="$1" input=""
    if [[ -n "$current_host" ]]; then
        read -rp "服务器地址/域名 [默认保持: ${current_host}]: " input
        SERVER_HOST=${input:-$current_host}
    else
        ask_server_host
    fi
}

infer_network_from_listen() {
    local listen="$1"
    [[ "$listen" == "::" ]] && printf 'ipv6' || printf 'ipv4'
}

snell_is_project_managed() {
    [[ -f "$SNELL_MANAGED_MARKER" ]] && return 0
    [[ -f "$SNELL_USER_MARKER" ]] && return 0
    if [[ -f "$STATE_FILE" ]] && command -v jq >/dev/null 2>&1; then
        jq -e '.snell? != null' "$STATE_FILE" >/dev/null 2>&1 && return 0
    fi
    return 1
}

snell_assert_safe_ownership() {
    if snell_is_project_managed; then
        touch "$SNELL_MANAGED_MARKER" || return 1
        chmod 600 "$SNELL_MANAGED_MARKER"
        return 0
    fi

    if [[ -e "$SNELL_BIN" || -e "$SNELL_CONF" || -e "$SNELL_SERVICE" || -e "$SNELL_OPENRC_SERVICE" ]]; then
        echo -e "${RED}[错误] 检测到服务器已有非 vps-bootstrap 管理的 Snell v5。${PLAIN}"
        echo -e "${YELLOW}为避免覆盖现有二进制、配置或服务，本脚本停止安装 Snell。${PLAIN}"
        return 1
    fi
    return 0
}

mark_snell_project_managed() {
    touch "$SNELL_MANAGED_MARKER" || return 1
    chmod 600 "$SNELL_MANAGED_MARKER"
}

protocol_exists_snell() {
    [[ -f "$SNELL_CONF" ]] && snell_is_project_managed
}

# ==============================================================================
# [06] 协议更新与删除
# ==============================================================================

update_ss2022() {
    local excluded_tags='["ss-in"]'
    local choice="" current_port current_method current_key current_listen current_host current_network
    local new_port new_method new_key new_listen new_network inbound add_json

    if ! json_has_inbound_tag "$TAG_SS"; then
        echo -e "${YELLOW}未部署 SS2022，请先选择“部署”。${PLAIN}"
        pause
        return
    fi

    while true; do
        current_port=$(jq -r --arg t "$TAG_SS" '.inbounds[] | select(.tag==$t) | .listen_port' "$SINGBOX_CONF")
        current_method=$(jq -r --arg t "$TAG_SS" '.inbounds[] | select(.tag==$t) | .method' "$SINGBOX_CONF")
        current_key=$(jq -r --arg t "$TAG_SS" '.inbounds[] | select(.tag==$t) | .password' "$SINGBOX_CONF")
        current_listen=$(jq -r --arg t "$TAG_SS" '.inbounds[] | select(.tag==$t) | .listen' "$SINGBOX_CONF")
        current_host=$(get_mode_state_field "ss" "host" 2>/dev/null || true)
        current_network=$(get_mode_state_field "ss" "network" 2>/dev/null || true)
        [[ -n "$current_network" ]] || current_network=$(infer_network_from_listen "$current_listen")

        clear
        echo -e "${CYAN}════════════════════ SS2022 更新 ════════════════════${PLAIN}"
        echo -e "当前网络模式 : ${GREEN}${current_network}${PLAIN}"
        echo -e "当前监听端口 : ${GREEN}${current_port}${PLAIN}"
        echo -e "当前服务器地址: ${GREEN}${current_host:-未保存}${PLAIN}"
        echo -e "当前加密算法 : ${GREEN}${current_method}${PLAIN}"
        echo ""
        echo "  1. 修改网络模式"
        echo "  2. 修改监听端口"
        echo "  3. 修改服务器地址/域名"
        echo "  4. 重新生成加密算法/密钥"
        echo "  5. 查看当前节点配置"
        echo "  0. 返回"
        read -rp "请选择 [0-5]: " choice

        new_port="$current_port"; new_method="$current_method"; new_key="$current_key"
        new_listen="$current_listen"; new_network="$current_network"

        case "$choice" in
            1)
                select_network_mode_for_update "$current_network" "yes" "yes" || continue
                new_listen="$LISTEN_ADDR"; new_network="$NETWORK_MODE"
                ;;
            2)
                ask_singbox_port "请输入 SS2022 监听端口" "$current_port" "$excluded_tags" || continue
                new_port="$PORT"
                ;;
            3)
                ask_server_host_with_default "$current_host"
                if save_mode_state "ss" "$(jq -n --arg host "$SERVER_HOST" --arg network "$current_network" '{host:$host,network:$network}')"; then
                    echo -e "${GREEN}✔ 服务器地址已更新，不影响 SS2022 密钥与监听配置。${PLAIN}"
                fi
                pause
                continue
                ;;
            4)
                echo -e "${YELLOW}[警告] 重新生成密钥后，所有客户端都必须同步更新。${PLAIN}"
                read -rp "确认继续？[y/N]: " choice
                [[ "$choice" =~ ^[Yy]$ ]] || continue
                get_ss_cipher_and_key || { pause; continue; }
                new_method="$METHOD"; new_key="$SS_KEY"
                ;;
            5)
                view_ss2022_config
                pause
                continue
                ;;
            0) return ;;
            *) continue ;;
        esac

        inbound=$(jq -n --arg listen "$new_listen" --argjson port "$new_port" --arg method "$new_method" --arg password "$new_key" \
            '{type:"shadowsocks",tag:"ss-in",listen:$listen,listen_port:$port,method:$method,password:$password}')
        add_json=$(jq -n --argjson a "$inbound" '[$a]')
        if update_singbox_inbounds "$excluded_tags" "$add_json"; then
            if [[ "$new_network" == "dual" ]]; then
                # Do not overwrite an explicitly saved NAT/cloud entry with a new guess.
                SERVER_HOST_V4=$(get_mode_state_field "ss" "host_v4" 2>/dev/null || true)
                [[ -n "$SERVER_HOST_V4" ]] || SERVER_HOST_V4=$(get_inbound_ipv4 2>/dev/null || true)
                SERVER_HOST_V6=$(get_mode_state_field "ss" "host_v6" 2>/dev/null || true)
                [[ -n "$SERVER_HOST_V6" ]] || SERVER_HOST_V6=$(get_public_ipv6 2>/dev/null || get_global_ipv6 2>/dev/null || true)
            else
                SERVER_HOST_V4=""
                SERVER_HOST_V6=""
            fi
            save_mode_state "ss" "$(jq -n --arg host "$current_host" --arg host_v4 "$SERVER_HOST_V4" --arg host_v6 "$SERVER_HOST_V6" --arg network "$new_network" '{host:$host,host_v4:$host_v4,host_v6:$host_v6,network:$network}')" || true
            apply_routing_config >/dev/null 2>&1 || echo -e "${YELLOW}[提示] 节点已更新，但现有分流配置未能自动应用。${PLAIN}"
            echo -e "${GREEN}✔ SS2022 更新成功。${PLAIN}"
        else
            service_log_tail sing-box 30 || true
        fi
        pause
    done
}

update_shadowtls() {
    local excluded_tags='["ss-shadowtls-in","ss-shadowtls-backend","ss-shadowtls-udp"]'
    local choice="" subchoice="" current_port current_method current_ss_key current_stls_pass current_sni current_listen
    local current_host current_network current_udp_enabled current_udp_port
    local new_port new_method new_ss_key new_stls_pass new_sni new_listen new_network new_udp_enabled new_udp_port
    local outer backend udp_inbound add_json default_udp

    if ! json_has_inbound_tag "$TAG_STLS"; then
        echo -e "${YELLOW}未部署 SS2022 + ShadowTLS v3，请先选择“部署”。${PLAIN}"
        pause
        return
    fi

    while true; do
        current_port=$(get_inbound_port "$TAG_STLS")
        current_stls_pass=$(jq -r --arg t "$TAG_STLS" '.inbounds[] | select(.tag==$t) | .users[0].password' "$SINGBOX_CONF")
        current_sni=$(jq -r --arg t "$TAG_STLS" '.inbounds[] | select(.tag==$t) | .handshake.server' "$SINGBOX_CONF")
        current_listen=$(jq -r --arg t "$TAG_STLS" '.inbounds[] | select(.tag==$t) | .listen' "$SINGBOX_CONF")
        current_method=$(jq -r --arg t "$TAG_STLS_BACKEND" '.inbounds[] | select(.tag==$t) | .method' "$SINGBOX_CONF")
        current_ss_key=$(jq -r --arg t "$TAG_STLS_BACKEND" '.inbounds[] | select(.tag==$t) | .password' "$SINGBOX_CONF")
        current_host=$(get_mode_state_field "shadowtls" "host" 2>/dev/null || true)
        current_network=$(get_mode_state_field "shadowtls" "network" 2>/dev/null || true)
        [[ -n "$current_network" ]] || current_network=$(infer_network_from_listen "$current_listen")
        current_udp_enabled="false"; current_udp_port=""
        if json_has_inbound_tag "$TAG_STLS_UDP"; then
            current_udp_enabled="true"
            current_udp_port=$(get_inbound_port "$TAG_STLS_UDP")
        fi

        clear
        echo -e "${CYAN}════════════ SS2022 + ShadowTLS v3 更新 ════════════${PLAIN}"
        echo -e "当前网络模式 : ${GREEN}${current_network}${PLAIN}"
        echo -e "当前 TCP 端口: ${GREEN}${current_port}${PLAIN}"
        echo -e "当前 SNI     : ${GREEN}${current_sni}${PLAIN}"
        echo -e "当前 UDP Relay: ${GREEN}$([[ "$current_udp_enabled" == "true" ]] && echo "开启 (${current_udp_port})" || echo "关闭")${PLAIN}"
        echo -e "当前服务器地址: ${GREEN}${current_host:-未保存}${PLAIN}"
        echo ""
        echo "  1. 修改网络模式"
        echo "  2. 修改 ShadowTLS TCP 端口"
        echo "  3. 修改 ShadowTLS SNI"
        echo "  4. 修改服务器地址/域名"
        echo "  5. 修改 UDP Relay"
        echo "  6. 重新生成内部 SS2022 密钥"
        echo "  7. 重新生成 ShadowTLS 密码"
        echo "  8. 查看当前节点配置"
        echo "  0. 返回"
        read -rp "请选择 [0-9]: " choice

        new_port="$current_port"; new_method="$current_method"; new_ss_key="$current_ss_key"
        new_stls_pass="$current_stls_pass"; new_sni="$current_sni"; new_listen="$current_listen"
        new_network="$current_network"; new_udp_enabled="$current_udp_enabled"; new_udp_port="$current_udp_port"

        case "$choice" in
            1)
                select_network_mode_for_update "$current_network" "yes" "yes" || continue
                new_listen="$LISTEN_ADDR"; new_network="$NETWORK_MODE"
                ;;
            2)
                ask_singbox_port "请输入 ShadowTLS 对外 TCP 端口" "$current_port" "$excluded_tags" || continue
                new_port="$PORT"
                ;;
            3)
                read -rp "ShadowTLS 握手/SNI [默认保持: ${current_sni}]: " new_sni
                new_sni=${new_sni:-$current_sni}
                ;;
            4)
                ask_server_host_with_default "$current_host"
                if save_mode_state "shadowtls" "$(jq -n --arg host "$SERVER_HOST" --arg network "$current_network" '{host:$host,network:$network}')"; then
                    echo -e "${GREEN}✔ 服务器地址已更新，不影响节点密钥和端口。${PLAIN}"
                fi
                pause
                continue
                ;;
            5)
                echo "当前 UDP Relay: $([[ "$current_udp_enabled" == "true" ]] && echo "开启 (${current_udp_port})" || echo "关闭")"
                echo "  1. 开启 / 修改 UDP Relay 端口"
                echo "  2. 关闭 UDP Relay"
                echo "  0. 取消"
                read -rp "请选择 [0-2]: " subchoice
                case "$subchoice" in
                    1)
                        new_udp_enabled="true"
                        default_udp=${current_udp_port:-$(( (current_port + 10000) % 65535 ))}
                        [[ "$default_udp" -lt 1024 ]] && default_udp=58589
                        while true; do
                            read -rp "请输入独立 UDP 端口 [默认: ${default_udp}]: " new_udp_port
                            new_udp_port=${new_udp_port:-$default_udp}
                            validate_port_number "$new_udp_port" || { echo -e "${RED}端口无效。${PLAIN}"; continue; }
                            port_is_available_for_singbox_mode "$new_udp_port" "$excluded_tags" && break
                        done
                        ;;
                    2) new_udp_enabled="false"; new_udp_port="" ;;
                    *) continue ;;
                esac
                ;;
            6)
                echo -e "${YELLOW}[警告] 更换 SS2022 密钥后，客户端必须同步更新。${PLAIN}"
                read -rp "确认继续？[y/N]: " subchoice
                [[ "$subchoice" =~ ^[Yy]$ ]] || continue
                get_ss_cipher_and_key || { pause; continue; }
                new_method="$METHOD"; new_ss_key="$SS_KEY"
                ;;
            7)
                echo -e "${YELLOW}[警告] 更换 ShadowTLS 密码后，客户端必须同步更新。${PLAIN}"
                read -rp "确认继续？[y/N]: " subchoice
                [[ "$subchoice" =~ ^[Yy]$ ]] || continue
                new_stls_pass=$(openssl rand -base64 24 | tr -d '\n') || { echo -e "${RED}[错误] 密码生成失败。${PLAIN}"; pause; continue; }
                ;;
            8)
                view_shadowtls_config
                pause
                continue
                ;;
            0) return ;;
            *) continue ;;
        esac

        outer=$(jq -n --arg listen "$new_listen" --argjson port "$new_port" --arg password "$new_stls_pass" --arg sni "$new_sni" \
            '{type:"shadowtls",tag:"ss-shadowtls-in",listen:$listen,listen_port:$port,version:3,users:[{name:"default",password:$password}],handshake:{server:$sni,server_port:443},strict_mode:true,detour:"ss-shadowtls-backend"}')
        backend=$(jq -n --arg method "$new_method" --arg password "$new_ss_key" \
            '{type:"shadowsocks",tag:"ss-shadowtls-backend",listen:"127.0.0.1",network:"tcp",method:$method,password:$password}')
        if [[ "$new_udp_enabled" == "true" ]]; then
            udp_inbound=$(jq -n --arg listen "$new_listen" --argjson port "$new_udp_port" --arg method "$new_method" --arg password "$new_ss_key" \
                '{type:"shadowsocks",tag:"ss-shadowtls-udp",listen:$listen,listen_port:$port,network:"udp",method:$method,password:$password}')
            add_json=$(jq -n --argjson a "$outer" --argjson b "$backend" --argjson c "$udp_inbound" '[$a,$b,$c]')
        else
            add_json=$(jq -n --argjson a "$outer" --argjson b "$backend" '[$a,$b]')
        fi

        if update_singbox_inbounds "$excluded_tags" "$add_json"; then
            if [[ "$new_network" == "dual" ]]; then
                # Do not overwrite an explicitly saved NAT/cloud entry with a new guess.
                SERVER_HOST_V4=$(get_mode_state_field "shadowtls" "host_v4" 2>/dev/null || true)
                [[ -n "$SERVER_HOST_V4" ]] || SERVER_HOST_V4=$(get_inbound_ipv4 2>/dev/null || true)
                SERVER_HOST_V6=$(get_mode_state_field "shadowtls" "host_v6" 2>/dev/null || true)
                [[ -n "$SERVER_HOST_V6" ]] || SERVER_HOST_V6=$(get_public_ipv6 2>/dev/null || get_global_ipv6 2>/dev/null || true)
            else
                SERVER_HOST_V4=""
                SERVER_HOST_V6=""
            fi
            save_mode_state "shadowtls" "$(jq -n --arg host "$current_host" --arg host_v4 "$SERVER_HOST_V4" --arg host_v6 "$SERVER_HOST_V6" --arg network "$new_network" '{host:$host,host_v4:$host_v4,host_v6:$host_v6,network:$network}')" || true
            apply_routing_config >/dev/null 2>&1 || echo -e "${YELLOW}[提示] 节点已更新，但现有分流配置未能自动应用。${PLAIN}"
            echo -e "${GREEN}✔ SS2022 + ShadowTLS v3 更新成功。${PLAIN}"
        else
            service_log_tail sing-box 30 || true
        fi
        pause
    done
}



# Reality SNI: curated, bounded public HTTPS candidate pool.
# Bounded public candidate checks; no IP-range scans, downloaded scripts, or service changes.
# The selected host must be the same for REALITY target, serverNames, and client SNI.
reality_sni_tls_ok() {
    local report="${1:-}"
    [[ "$report" == *"TLSv1.3"* ]] &&
    [[ "$report" == *"ALPN protocol: h2"* ]] &&
    { [[ "$report" == *"Server Temp Key: X25519"* ]] || [[ "$report" == *"Temp Key: X25519"* ]]; } &&
    { [[ "$report" == *"Verify return code: 0 (ok)"* ]] || [[ "$report" == *"Verification: OK"* ]]; }
}

reality_sni_probe() {
    local host="$1" report="" rc=0 start_ms="" end_ms=""
    REALITY_SNI_PROBE_MS=99999
    start_ms=$(date +%s%3N 2>/dev/null || true)
    # Full s_client output is required: -brief can omit negotiated ALPN on some OpenSSL builds.
    # Offering both protocols is closer to a normal HTTPS client than offering h2 alone.
    report=$(timeout 4 openssl s_client -connect "${host}:443" -servername "$host" \
        -tls1_3 -alpn 'h2,http/1.1' -groups X25519 \
        -verify_hostname "$host" -verify_return_error </dev/null 2>&1) || rc=$?
    (( rc == 0 )) || return 1
    reality_sni_tls_ok "$report" || return 1
    end_ms=$(date +%s%3N 2>/dev/null || true)
    if [[ "$start_ms" =~ ^[0-9]{12,}$ && "$end_ms" =~ ^[0-9]{12,}$ ]] && (( end_ms >= start_ms )); then
        REALITY_SNI_PROBE_MS=$((end_ms-start_ms))
    fi
    return 0
}

# Provider feeds are authoritative for their own networks only, not a universal CDN database.
# Python stdlib ipaddress does CIDR membership; no custom IPv6 math, scanner, key or service.
reality_sni_screen() {
    command -v python3 >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1 || return 1
    timeout 35 python3 - "$@" <<'REALITY_SCREEN_PY'
import concurrent.futures as futures
import ipaddress
import json
import re
import socket
import subprocess
import sys

FEEDS = {
    "Cloudflare": "https://api.cloudflare.com/client/v4/ips",
    "Fastly": "https://api.fastly.com/public-ip-list",
    "CloudFront": "https://ip-ranges.amazonaws.com/ip-ranges.json",
}

def get_json(url, family=""):
    cmd = ["curl", "--noproxy", "*", "--proto", "=https", "--connect-timeout", "3",
           "--max-time", "5", "--max-filesize", "8388608", "-fsS"]
    if family:
        cmd.append(family)
    result = subprocess.run(cmd + [url], capture_output=True, check=True, timeout=6)
    return json.loads(result.stdout)

def feed(name):
    try:
        data = get_json(FEEDS[name])
        if name == "Cloudflare":
            if data["success"] is not True:
                return None
            v4, v6 = data["result"]["ipv4_cidrs"], data["result"]["ipv6_cidrs"]
        elif name == "Fastly":
            v4, v6 = data["addresses"], data["ipv6_addresses"]
        else:
            v4 = [p["ip_prefix"] for p in data["prefixes"] if p["service"] == "CLOUDFRONT"]
            v6 = [p["ipv6_prefix"] for p in data["ipv6_prefixes"] if p["service"] == "CLOUDFRONT"]
        nets = [ipaddress.ip_network(p, strict=True) for p in v4 + v6]
        if not v4 or not v6 or not all(n.is_global for n in nets):
            return None
        if not all(n.version == 4 for n in nets[:len(v4)]) or not all(n.version == 6 for n in nets[len(v4):]):
            return None
        return nets
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        return None

def resolve(host):
    try:
        ips = {ipaddress.ip_address(addr[0]) for _, _, _, _, addr in
               socket.getaddrinfo(host, 443, socket.AF_UNSPEC, socket.SOCK_STREAM)}
        if not ips or any(not a.is_global or a.is_multicast for a in ips):
            return set()
        return ips
    except (OSError, ValueError):
        return set()

def local_public():
    try:
        result = subprocess.run(["ip", "-j", "address", "show", "scope", "global"],
                                capture_output=True, check=True, timeout=3)
        return {ipaddress.ip_address(a["local"]) for i in json.loads(result.stdout)
                for a in i["addr_info"] if a["scope"] == "global"}
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        return set()

def self_asn(family, local_ips):
    # Public IPinfo self endpoint, no VPS address in query; verify apparent egress is locally assigned.
    try:
        d = get_json("https://ipinfo.io/json", family)
        addr = ipaddress.ip_address(d["ip"])
        match = re.match(r"^AS([1-9][0-9]*)\b", d["org"])
        if addr in local_ips and addr.is_global and match:
            return addr.version, int(match.group(1))
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        pass
    return None

def origin(ip):
    try:
        d = get_json("https://stat.ripe.net/data/network-info/data.json?resource=" + str(ip))
        data = d["data"]
        if d.get("status") != "ok" or ip not in ipaddress.ip_network(data["prefix"]):
            return set()
        return {int(a) for a in data["asns"] if str(a).isdigit() and int(a) > 0}
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        return set()

def risk(ips, feeds):
    hits = [name for name, nets in feeds.items() if nets and
            any(a.version == n.version and a in n for a in ips for n in nets)]
    if hits:
        return "CDN:" + ",".join(hits)
    if not ips or any(nets is None for nets in feeds.values()):
        return "UNKNOWN"
    return "CLEAR"

def asn_status(ips, origins, local):
    # Only call it same when every resolved address has exactly the matching local ASN for its family.
    if not ips or any(not origins.get(ip) or ip.version not in local for ip in ips):
        return "ASN_UNKNOWN"
    if all(origins[ip] == {local[ip.version]} for ip in ips):
        return "SAME"
    return "DIFFERENT"

def main(hosts):
    # Bounded DNS/HTTPS work; no scans of IP subnets. Only public candidate IPs enter RIPEstat queries.
    hosts = list(dict.fromkeys(hosts))[:12]
    with futures.ThreadPoolExecutor(max_workers=6) as pool:
        feed_jobs = {name: pool.submit(feed, name) for name in FEEDS}
        ip_jobs = {h: pool.submit(resolve, h) for h in hosts}
        local_ips = local_public()
        self_jobs = [pool.submit(self_asn, family, local_ips) for family in ("-4", "-6")] if local_ips else []
        feeds = {n: job.result() for n, job in feed_jobs.items()}
        resolved = {h: job.result() for h, job in ip_jobs.items()}
        local = dict(x for job in self_jobs if (x := job.result()) is not None)
        risks = {h: risk(ips, feeds) for h, ips in resolved.items()}
        # RIPEstat is optional prioritization, not a prerequisite for the provider feed check.
        # Bound lookups to 12 addresses total. Larger DNS sets remain ASN_UNKNOWN.
        ips_to_check = sorted({a for h, ips in resolved.items() if risks[h] == "CLEAR"
                               for a in ips if a.version in local and a not in local_ips},
                              key=lambda a: (a.version, int(a)))[:12]
        origins = dict(zip(ips_to_check, pool.map(origin, ips_to_check)))
        for host in hosts:
            print("|".join((host, risks[host], asn_status(resolved[host], origins, local))), flush=True)

if __name__ == "__main__":
    main(sys.argv[1:])
REALITY_SCREEN_PY
}

reality_sni_risk_label() {
    case "$1" in
        CDN:*) printf '已知共享 CDN: %s' "${1#CDN:}" ;;
        CLEAR) printf '三家 CDN 官方网段未命中（非全部 CDN）' ;;
        *) printf 'CDN 状态未核实' ;;
    esac
}

select_reality_sni() {
    local current="${1:-}" choice="" selected="" offset=0 custom=0 i=0 row="" ms="" host="" idx="" risk="" asn="" rank="" answer="" default_choice=0
    # Fixed source snapshots: chnnic/Reality-SNI-Check@6508c6262187a99622664cc6c0e86b13b04704de
    # and meower1/Reality-SNI-finder@161afb3fd468e818257c3e3a34d690d517b353b7 (cwiki.apache.org).
    # Candidate names are NOT a claim of stability, non-CDN hosting, or compatibility.
    local -a hosts=(addons.mozilla.org www.python.org cwiki.apache.org www.arm.com www.intel.com www.sony.com www.ana.co.jp www.nus.edu.sg www.ethz.ch www.cathaypacific.com)
    local -a passed=() sorted=() choices=() choices_ms=() choices_risk=() choices_asn=() screened=("${hosts[@]}")
    local -A risks=() asns=()
    REALITY_SELECTED_SNI=""
    if [[ -n "$current" ]]; then offset=1; screened+=("$current"); fi

    echo ">> 核对社区候选的 DNS / Cloudflare、Fastly、CloudFront 官方网段 / ASN..."
    echo "[说明] HTTPS 查询公开数据源，IPinfo 自查询仅使用请求出口；不上传本机地址参数或节点凭据。"
    while IFS='|' read -r host risk asn; do
        [[ "$host" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ && "$risk" =~ ^(CLEAR|UNKNOWN|CDN:[A-Za-z,]+)$ && "$asn" =~ ^(SAME|DIFFERENT|ASN_UNKNOWN)$ ]] || continue
        risks["$host"]="$risk"; asns["$host"]="$asn"
    done < <(reality_sni_screen "${screened[@]}" 2>/dev/null || true)
    if command -v openssl >/dev/null 2>&1 && command -v timeout >/dev/null 2>&1; then
        echo ">> 检查最多 10 个公开 HTTPS 候选（每个最长 4 秒，不扫描 IP 网段）..."
        for ((i=0; i<${#hosts[@]}; i++)); do
            host="${hosts[i]}"; risk="${risks[$host]:-UNKNOWN}"; asn="${asns[$host]:-ASN_UNKNOWN}"
            if [[ "$risk" == CDN:* ]]; then
                printf '  排除 %s：%s\n' "$host" "$(reality_sni_risk_label "$risk")"
                continue
            fi
            if reality_sni_probe "$host"; then
                rank=2
                if [[ "$risk" == CLEAR ]]; then
                    rank=1
                    [[ "$asn" == SAME ]] && rank=0
                fi
                passed+=("$rank|${REALITY_SNI_PROBE_MS}|$i")
            fi
        done
    else
        echo "[提示] 无 openssl/timeout，无法验证候选。"
    fi

    if (( ${#passed[@]} > 0 )); then
        mapfile -t sorted < <(printf '%s\n' "${passed[@]}" | LC_ALL=C sort -t'|' -k1,1n -k2,2n -k3,3n)
        for row in "${sorted[@]:0:5}"; do
            rank="${row%%|*}"; row="${row#*|}"; ms="${row%%|*}"; idx="${row#*|}"
            host="${hosts[idx]}"
            choices+=("$host"); choices_ms+=("$ms")
            choices_risk+=("${risks[$host]:-UNKNOWN}"); choices_asn+=("${asns[$host]:-ASN_UNKNOWN}")
        done
        [[ "${choices_risk[0]}" == CLEAR ]] && default_choice=1
    else
        echo "[提示] 无满足 TLS 且未命中已知 CDN 的候选；不补入未验证站点。"
    fi
    (( offset == 1 )) && default_choice=1
    custom=$((offset+${#choices[@]}+1))
    while true; do
        echo "请选择 Reality SNI（TLS 1.3 / h2 / X25519 / 证书）："
        echo "[说明] 已知 CDN 排除，同 ASN 优先；网段未命中不等于无 CDN。DNS 变动需复测。"
        echo "[隐私] 仅查询公开目标 IP ASN；本机出口 ASN 通过 IPinfo 自查询且本机地址一致才用于排序。"
        if (( offset == 1 )); then
            printf '  1. 保持当前 SNI: %s（%s）\n' "$current" "$(reality_sni_risk_label "${risks[$current]:-UNKNOWN}")"
        fi
        for ((i=0; i<${#choices[@]}; i++)); do
            asn="${choices_asn[i]}"
            case "$asn" in SAME) asn="同 ASN";; DIFFERENT) asn="不同或混合 ASN";; *) asn="ASN 未核实";; esac
            printf '  %d. %s（TLS 基础通过，%s ms；%s；%s）\n' "$((i+offset+1))" "${choices[i]}" "${choices_ms[i]}" "$(reality_sni_risk_label "${choices_risk[i]}")" "$asn"
        done
        printf '  %d. 自定义域名\n' "$custom"
        echo "  0. 取消"
        read -rp "请选择 [0-$custom，默认 $default_choice]: " choice || return 1
        choice="${choice:-$default_choice}"
        [[ "$choice" == "0" ]] && return 1
        if (( offset == 1 )) && [[ "$choice" == "1" ]]; then
            REALITY_SELECTED_SNI="$current"
            return 0
        fi
        if [[ "$choice" =~ ^[0-9]{1,2}$ ]] && (( 10#$choice > offset && 10#$choice < custom )); then
            idx=$((10#$choice-offset-1)); selected="${choices[idx]}"; risk="${choices_risk[idx]}"
        elif [[ "$choice" == "$custom" ]]; then
            read -rp "请输入 Reality SNI 域名（不含协议/端口）: " selected || return 1
            if [[ ! "$selected" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]]; then
                echo "请输入正确的域名（不含 https:// 或端口）。"; continue
            fi
            risk=UNKNOWN
            while IFS='|' read -r host row asn; do
                [[ "$host" == "$selected" && "$row" =~ ^(CLEAR|UNKNOWN|CDN:[A-Za-z,]+)$ ]] && risk="$row"
            done < <(reality_sni_screen "$selected" 2>/dev/null || true)
            if [[ "$risk" != CDN:* ]] && ! reality_sni_probe "$selected"; then
                echo "[提示] 自定义域名 TLS 基础未通过。"; risk=UNKNOWN
            fi
        else
            echo "无效选项，请重新选择。"; continue
        fi
        if [[ "$risk" != CLEAR ]]; then
            printf '[警告] %s；不推荐自动选用。\n' "$(reality_sni_risk_label "$risk")"
            read -rp "仍要使用该域名？[y/N]: " answer || return 1
            [[ "$answer" =~ ^[Yy]$ ]] || continue
        fi
        REALITY_SELECTED_SNI="$selected"
        return 0
    done
}

# Xray v26.3.27 (the pinned toolbox core) was source-verified to implement
# both native fallback limits. Older/unknown cores are deliberately not assumed to support them.
reality_fallback_supported() {
    local v major minor patch
    v=$(get_xray_version_raw) || return 1
    [[ "$v" =~ ^([0-9]{1,4})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
    major=$((10#${BASH_REMATCH[1]}))
    minor=$((10#${BASH_REMATCH[2]}))
    patch=$((10#${BASH_REMATCH[3]}))
    (( major > 26 || (major == 26 && (minor > 3 || (minor == 3 && patch >= 27))) ))
}

reality_fallback_profile() {
    local mode="${1:-balanced}" up down ua da ub db
    case "$mode" in
        off) printf '{}\n'; return 0 ;;
        strict)
            # Explicit opt-in: a uniform 1 KiB/s rate creates an identifiable feature.
            jq -cn '{limitFallbackUpload:{afterBytes:0,bytesPerSec:1024,burstBytesPerSec:1024},
                limitFallbackDownload:{afterBytes:0,bytesPerSec:1024,burstBytesPerSec:1024}}'
            ;;
        balanced)
            # Not secret/random key generation: bounded per-node parameters saved once in the native config.
            # The two directions each receive independent threshold and burst draws, in whole KiB.
            up=$(( (16 + RANDOM % 17) * 1024 ))
            down=$(( (32 + RANDOM % 33) * 1024 ))
            ua=$(( (64 + RANDOM % 65) * 1024 ))
            da=$(( (64 + RANDOM % 65) * 1024 ))
            ub=$(( (64 + RANDOM % 65) * 1024 ))
            db=$(( (64 + RANDOM % 65) * 1024 ))
            jq -cn --argjson up "$up" --argjson down "$down" --argjson ua "$ua" --argjson da "$da" --argjson ub "$ub" --argjson db "$db" '{
              limitFallbackUpload:{afterBytes:$ua,bytesPerSec:$up,burstBytesPerSec:$ub},
              limitFallbackDownload:{afterBytes:$da,bytesPerSec:$down,burstBytesPerSec:$db}}'
            ;;
        *) return 1 ;;
    esac
}

# Classify from the native settings, without adding private metadata or re-randomizing on every update.
reality_fallback_mode_json() {
    jq -r '
      def kib_between($lo;$hi): type=="number" and .>=($lo*1024) and .<=($hi*1024) and (. % 1024 == 0);
      def balanced($lo;$hi): type=="object" and keys==["afterBytes","burstBytesPerSec","bytesPerSec"] and
        (.bytesPerSec|kib_between($lo;$hi)) and (.afterBytes|kib_between(64;128)) and (.burstBytesPerSec|kib_between(64;128));
      if .=={} then "off"
      elif .=={limitFallbackUpload:{afterBytes:0,bytesPerSec:1024,burstBytesPerSec:1024},
        limitFallbackDownload:{afterBytes:0,bytesPerSec:1024,burstBytesPerSec:1024}} then "strict"
      elif type=="object" and keys==["limitFallbackDownload","limitFallbackUpload"] and
        (.limitFallbackUpload|balanced(16;32)) and (.limitFallbackDownload|balanced(32;64)) then "balanced"
      else "custom" end' <<<"$1"
}

reality_fallback_read() {
    [[ -f "$XRAY_CONF" && ! -L "$XRAY_CONF" ]] || return 1
    jq -ce '
        [.inbounds[]? | select(.tag=="vless-reality-in")] |
        if length != 1 or .[0].protocol != "vless" or .[0].streamSettings.security != "reality"
            or (.[0].streamSettings.realitySettings | type) != "object"
        then error("not a unique managed Reality inbound")
        else .[0].streamSettings.realitySettings | with_entries(select(.key == "limitFallbackUpload" or .key == "limitFallbackDownload")) end
    ' "$XRAY_CONF" 2>/dev/null
}

reality_fallback_status() {
    local current
    current=$(reality_fallback_read) || { echo "UNKNOWN"; return 1; }
    reality_fallback_status_json "$current"
}

reality_fallback_status_json() {
    local mode
    mode=$(reality_fallback_mode_json "$1") || return 1
    jq -r --arg mode "$mode" '
        def rate: if type=="object" then .bytesPerSec // 0 else 0 end;
        ((.limitFallbackUpload | rate)) as $up | ((.limitFallbackDownload | rate)) as $down |
        if ($up|type)!="number" or ($down|type)!="number" then "UNKNOWN"
        elif $up>0 and $down>0 then "ON ("+$mode+", upload="+($up|tostring)+" B/s, download="+($down|tostring)+" B/s)"
        elif $up==0 and $down==0 then "OFF"
        else "PARTIAL" end
    ' <<<"$1"
}

reality_fallback_explain() {
    echo "[说明] Xray 原生限速仅针对未通过 Reality 验证的回落连接，不是总流量上限。"
    echo "[注意] 均衡参数随机化降低统一固定参数风险，但任何回落限速都可能产生协议特征。"
    echo "[注意] 上游优先建议同 ASN 的非共享 CDN 目标；多连接仍可累积，不保证阻止 DDoS。"
}

reality_fallback_options() {
    echo "  1. 均衡防护（推荐，上传 16–32 / 下载 32–64 KiB/s；随机参数）"
    echo "  2. 严格防护（上传、下载各 1 KiB/s；特征明显）"
    echo "  3. 关闭回落防护"
    [[ "${1:-}" == verify ]] && echo "  4. 一键验收（只读，不重启、不修改节点）"
    echo "  0. 返回"
}

reality_fallback_apply() {
    local action="$1" current profile candidate expected current_mode
    # Preserve the earlier candidate's internal on=严格 alias.
    [[ "$action" == on ]] && action=strict
    case "$action" in balanced|strict|off) ;; *) return 1 ;; esac
    [[ -f "$XRAY_CONF" && ! -L "$XRAY_CONF" ]] || { echo "BLOCKED: 未找到本工具箱常规配置文件。"; return 1; }
    expected=$(sha256sum "$XRAY_CONF") || return 1
    expected="${expected%% *}"
    current=$(reality_fallback_read) || { echo "BLOCKED: 未找到唯一的本工具箱 Reality 入口。"; return 1; }
    [[ -x "$XRAY_BIN" ]] && service_exists "$XRAY_SERVICE_NAME" && service_is_active "$XRAY_SERVICE_NAME" || {
        echo "BLOCKED: 本工具箱 Xray 未运行，不自动注册或启动其他服务。"; return 1;
    }
    if [[ "$action" != off ]]; then
        reality_fallback_supported || { echo "BLOCKED: 未确认该核心支持原生回落限速，请先检查组件版本。"; return 1; }
        current_mode=$(reality_fallback_mode_json "$current") || return 1
        if [[ "$current_mode" == "$action" ]]; then
            echo "PASS: 已启用该防护模式，保留原参数，不重启。"; return 0
        fi
    else
        [[ "$current" != "{}" ]] || { echo "PASS: 回落防护已关闭。"; return 0; }
    fi
    profile=$(reality_fallback_profile "$action") || return 1
    candidate=$(mktemp "$(dirname "$XRAY_CONF")/.config.fallback.XXXXXX") || return 1
    if ! jq --argjson profile "$profile" '
        .inbounds |= map(if .tag=="vless-reality-in" then
          .streamSettings.realitySettings |= (del(.limitFallbackUpload,.limitFallbackDownload) + $profile)
        else . end)
    ' "$XRAY_CONF" > "$candidate" 2>/dev/null; then
        rm -f "$candidate"; echo "BLOCKED: 无法生成候选配置。"; return 1
    fi
    # Existing transaction helper tests and restarts only the managed Xray service.
    xray_commit_config_candidate "$candidate" "$expected" || return 1
    echo "PASS: 回落防护配置已切换；节点身份、其他协议与分流字段保持不变。"
    reality_fallback_status
}

# Compare non-fallback configuration fields without printing the configuration or its digest.
reality_fallback_other_fields() {
    local canonical
    canonical=$(jq -ceS '.inbounds |= map(if .tag=="vless-reality-in" then
       .streamSettings.realitySettings |= del(.limitFallbackUpload,.limitFallbackDownload)
       else . end)' "$XRAY_CONF" 2>/dev/null) || return 1
    printf '%s' "$canonical" | sha256sum
}

reality_fallback_verify() {
    local expected="${1:-}" current mode port pid listeners
    current=$(reality_fallback_read) || { echo "VPS_CONFIG_ACCEPTANCE=BLOCKED_NO_MANAGED_REALITY"; return 1; }
    mode=$(reality_fallback_mode_json "$current") || return 1
    echo "FALLBACK_MODE=$mode"
    reality_fallback_status_json "$current" || return 1
    case "$mode" in balanced|strict|off) ;; *) echo "VPS_CONFIG_ACCEPTANCE=BLOCKED_CUSTOM_MODE"; return 1 ;; esac
    if [[ -n "$expected" && "$mode" != "$expected" ]]; then
        echo "VPS_CONFIG_ACCEPTANCE=FAIL_MODE_MISMATCH"; return 1
    fi
    if [[ ! -x "$XRAY_BIN" ]] || ! service_exists "$XRAY_SERVICE_NAME" || ! service_is_active "$XRAY_SERVICE_NAME"; then
        echo "VPS_CONFIG_ACCEPTANCE=BLOCKED_SERVICE"; return 1
    fi
    if [[ "$mode" != off ]] && ! reality_fallback_supported; then
        echo "VPS_CONFIG_ACCEPTANCE=BLOCKED_CORE"; return 1
    fi
    if ! "$XRAY_BIN" run -test -format json -config "$XRAY_CONF" >/dev/null 2>&1; then
        echo "VPS_CONFIG_ACCEPTANCE=FAIL_CONFIG"; return 1
    fi
    echo "XRAY_CONFIG_TEST=PASS"
    echo "XRAY_SERVICE=ACTIVE"
    port=$(get_xray_vless_port) || return 1
    validate_port_number "$port" || { echo "VPS_CONFIG_ACCEPTANCE=FAIL_PORT"; return 1; }
    pid=$(service_main_pid "$XRAY_SERVICE_NAME" 2>/dev/null || true)
    if [[ ! "$pid" =~ ^[1-9][0-9]*$ ]] || ! listeners=$(ss -H -lntup 2>/dev/null); then
        echo "VPS_CONFIG_ACCEPTANCE=PARTIAL_LISTENER_UNKNOWN"; return 1
    fi
    if ! awk -v p="$port" -v pid="$pid" '
      $1=="tcp" && $2=="LISTEN" && $5 ~ (":" p "$") && index($0,"pid=" pid ","){ok=1}
      END{exit !ok}' <<<"$listeners"; then
        echo "VPS_CONFIG_ACCEPTANCE=FAIL_MANAGED_LISTENER"; return 1
    fi
    echo "XRAY_LISTENER=PASS"
    if reality_random_high_port >/dev/null 2>&1; then
        echo "RANDOM_PORT_CHECK=PASS_NOT_APPLIED"
    else
        echo "RANDOM_PORT_CHECK=UNAVAILABLE_NOT_APPLIED"
    fi
    echo "VPS_CONFIG_ACCEPTANCE=PASS"
    echo "[说明] 仅本机配置/服务/监听验收；仍需原客户端实际连接及流量观察。"
}

reality_fallback_menu() {
    local choice confirm action old_fields new_fields
    reality_fallback_explain
    printf '当前回落防护: '; reality_fallback_status || return 1
    reality_fallback_options verify
    read -rp "请选择 [0-4]: " choice || return 1
    case "$choice" in
        1) action=balanced ;; 2) action=strict ;; 3) action=off ;;
        4) reality_fallback_verify; return $? ;;
        *) return 0 ;;
    esac
    read -rp "若模式改变将短暂重启本工具箱 Xray，确认继续？[y/N]: " confirm || return 1
    [[ "$confirm" =~ ^[Yy]$ ]] || return 0
    old_fields=$(reality_fallback_other_fields) || { echo "VPS_CONFIG_ACCEPTANCE=BLOCKED_CONFIG"; return 1; }
    reality_fallback_apply "$action" || { echo "VPS_CONFIG_ACCEPTANCE=FAIL_APPLY"; return 1; }
    new_fields=$(reality_fallback_other_fields) || return 1
    if [[ "$old_fields" != "$new_fields" ]]; then
        echo "VPS_CONFIG_ACCEPTANCE=BLOCKED_OTHER_FIELDS_CHANGED"; return 1
    fi
    echo "OTHER_FIELDS=UNCHANGED"
    reality_fallback_verify "$action"
}

update_vless_reality() {
    local choice="" confirm="" current_port uuid current_sni private short_id current_listen current_host current_network public
    local new_port new_uuid new_sni new_private new_short_id new_listen new_network new_public out
    local REALITY_PRIVATE_KEY="" REALITY_PUBLIC_KEY=""
    if ! xray_vless_exists; then
        if json_has_inbound_tag "$TAG_VLESS"; then
            echo -e "${YELLOW}[旧 sing-box VLESS] 当前版本不做隐式跨核心迁移。请先删除旧 VLESS，再部署 Xray 版。${PLAIN}"
        else
            echo -e "${YELLOW}未部署 VLESS Reality，请先选择“部署”。${PLAIN}"
        fi
        pause; return
    fi
    while true; do
        current_port=$(get_xray_vless_port)
        uuid=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .settings.clients[0].id' "$XRAY_CONF")
        current_sni=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .streamSettings.realitySettings.serverNames[0]' "$XRAY_CONF")
        private=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .streamSettings.realitySettings.privateKey' "$XRAY_CONF")
        short_id=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .streamSettings.realitySettings.shortIds[0]' "$XRAY_CONF")
        current_listen=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .listen' "$XRAY_CONF")
        current_host=$(get_mode_state_field "vless" "host" 2>/dev/null || true)
        current_network=$(get_mode_state_field "vless" "network" 2>/dev/null || true)
        public=$(get_mode_state_field "vless" "public_key" 2>/dev/null || true)
        [[ -n "$current_network" ]] || current_network=$(infer_network_from_listen "$current_listen")
        if [[ -z "$public" && -n "$private" ]]; then
            out=$("$XRAY_BIN" x25519 -i "$private" 2>/dev/null || true)
            public=$(printf '%s
' "$out" | awk -F': *' '/^Password \(PublicKey\):/ {print $2; exit}')
            [[ -n "$public" ]] || public=$(printf '%s
' "$out" | awk -F': *' '/^Public key:/ {print $2; exit}')
        fi
        clear
        echo -e "${CYAN}════════════════ VLESS Reality (Xray) 更新 ════════════════${PLAIN}"
        echo -e "当前网络模式 : ${GREEN}${current_network}${PLAIN}"
        echo -e "当前监听端口 : ${GREEN}${current_port}${PLAIN}"
        echo -e "当前 Reality SNI: ${GREEN}${current_sni}${PLAIN}"
        echo -e "当前服务器地址: ${GREEN}${current_host:-未保存}${PLAIN}"
        echo -e "当前 UUID     : ${GREEN}${uuid}${PLAIN}"
        echo "  1. 修改网络模式"
        echo "  2. 修改监听端口"
        echo "  3. 修改 Reality SNI / target"
        echo "  4. 修改服务器地址/域名"
        echo "  5. 重新生成 UUID / Reality Key / Short ID"
        echo "  6. 查看当前节点配置"
        echo "  7. Reality 回落流量防护"
        echo "  0. 返回"
        read -rp "请选择 [0-7]: " choice
        new_port="$current_port"; new_uuid="$uuid"; new_sni="$current_sni"; new_private="$private"; new_short_id="$short_id"; new_listen="$current_listen"; new_network="$current_network"; new_public="$public"
        case "$choice" in
            1) select_network_mode_for_update "$current_network" || continue; new_listen="$LISTEN_ADDR"; new_network="$NETWORK_MODE" ;;
            2)
                ask_xray_port "请输入 VLESS Reality 监听端口" "$current_port" "$current_port" || continue
                new_port="$PORT"
                [[ "$new_port" != "$current_port" ]] || continue
                echo "[注意] 修改监听端口后，旧端口将不再提供此节点；请确认云防火墙放行新 TCP 端口，并重新导入客户端。"
                read -rp "确认修改端口？[y/N]: " confirm || continue
                [[ "$confirm" =~ ^[Yy]$ ]] || continue
                ;;
            3)
                echo "当前 Reality SNI: ${current_sni}"
                select_reality_sni "$current_sni" || continue
                new_sni="$REALITY_SELECTED_SNI"
                ;;
            4) ask_server_host_with_default "$current_host"; save_mode_state "vless" "$(jq -n --arg host "$SERVER_HOST" --arg network "$current_network" --arg public_key "$public" '{host:$host,network:$network,public_key:$public_key,core:"xray"}')" || true; echo -e "${GREEN}✔ 服务器地址已更新。${PLAIN}"; pause; continue ;;
            5)
                echo -e "${YELLOW}[警告] 此操作会生成全新的 VLESS 节点身份，所有客户端参数都必须重新导入。${PLAIN}"
                read -rp "确认重新生成？[y/N]: " confirm; [[ "$confirm" =~ ^[Yy]$ ]] || continue
                generate_xray_reality_keypair || { echo -e "${RED}[错误] Xray Reality 密钥对生成失败。${PLAIN}"; pause; continue; }
                new_private="$REALITY_PRIVATE_KEY"; new_public="$REALITY_PUBLIC_KEY"; new_uuid=$("$XRAY_BIN" uuid 2>/dev/null | head -n1); new_short_id=$(openssl rand -hex 8) || continue
                ;;
            6) view_vless_config; pause; continue ;;
            7) reality_fallback_menu; pause; continue ;;
            0) return ;;
            *) continue ;;
        esac
        if write_xray_vless_config "$new_listen" "$new_port" "$new_uuid" "$new_sni" "$new_private" "$new_short_id"; then
            save_mode_state "vless" "$(jq -n --arg host "$current_host" --arg network "$new_network" --arg public_key "$new_public" '{host:$host,network:$network,public_key:$public_key,core:"xray"}')" || true
            apply_routing_config >/dev/null 2>&1 || echo -e "${YELLOW}[提示] VLESS 已更新，但现有分流配置未能自动应用。${PLAIN}"
            echo -e "${GREEN}✔ VLESS Reality (Xray) 更新成功。${PLAIN}"
        else service_log_tail "$XRAY_SERVICE_NAME" 30 || true; fi
        pause
    done
}

# Snell v5: inbound listen family and IPv6 destination egress are independent.
# A dual-stack VPS may accept clients on IPv4 while forwarding to an IPv6-only
# landing server. Detect a routable IPv6 source without sending network traffic.
# Preserve an explicitly enabled value during updates (including a temporary
# IPv6 route outage); never silently disable working IPv6 chaining.
snell_ipv6_egress_flag() {
    local ingress_mode="$1" existing="${2:-false}" route="" src=""

    if [[ "$ingress_mode" == "ipv6" || "$ingress_mode" == "dual" || "$existing" == "true" ]]; then
        printf 'true'
        return 0
    fi

    if command -v ip >/dev/null 2>&1; then
        route=$(ip -6 route get 2606:4700:4700::1111 2>/dev/null) || route=""
        if [[ "$route" != *unreachable* && "$route" != *blackhole* &&
              "$route" != *prohibit* &&
              " $route " =~ [[:space:]]src[[:space:]]([0-9a-fA-F:]+) ]]; then
            src="${BASH_REMATCH[1]}"
            # Public unicast only (2000::/3); link-local/ULA is insufficient.
            if [[ "$src" == [23]* ]]; then
                printf 'true'
                return 0
            fi
        fi
    fi

    printf 'false'
}

update_snell_v5() {
    local choice="" confirm="" current_port current_psk current_listen current_host current_network current_ipv6_flag
    local new_port new_psk new_network listen_value ipv6_flag tmp

    if ! protocol_exists_snell; then
        echo -e "${YELLOW}未部署 Snell v5，请先选择“部署”。${PLAIN}"
        pause
        return
    fi
    if [[ ! -x "$SNELL_BIN" ]]; then
        echo -e "${RED}[错误] Snell v5 配置存在，但二进制缺失。请删除后重新部署。${PLAIN}"
        pause
        return
    fi

    while true; do
        current_port=$(snell_port_from_config)
        current_psk=$(awk -F'=' '/^[[:space:]]*psk[[:space:]]*=/{sub(/^[[:space:]]*/,"",$2); sub(/[[:space:]]*$/,"",$2); print $2; exit}' "$SNELL_CONF")
        current_listen=$(awk -F'=' '/^[[:space:]]*listen[[:space:]]*=/{print $2; exit}' "$SNELL_CONF")
        current_ipv6_flag=$(awk -F'=' '/^[[:space:]]*ipv6[[:space:]]*=/{gsub(/[[:space:]]/,"",$2); print $2; exit}' "$SNELL_CONF")
        current_host=$(get_mode_state_field "snell" "host" 2>/dev/null || true)
        current_network=$(get_mode_state_field "snell" "network" 2>/dev/null || true)
        if [[ -z "$current_network" ]]; then
            [[ "$current_listen" == *"["* ]] && current_network="ipv6" || current_network="ipv4"
        fi

        clear
        echo -e "${CYAN}══════════════════ Snell v5 更新 ══════════════════${PLAIN}"
        echo -e "当前网络模式 : ${GREEN}${current_network}${PLAIN}"
        echo -e "当前监听端口 : ${GREEN}${current_port}${PLAIN}"
        echo -e "当前服务器地址: ${GREEN}${current_host:-未保存}${PLAIN}"
        echo ""
        echo "  1. 修改网络模式"
        echo "  2. 修改监听端口"
        echo "  3. 修改服务器地址/域名"
        echo "  4. 重新生成 PSK"
        echo "  5. 查看当前节点配置"
        echo "  0. 返回"
        read -rp "请选择 [0-5]: " choice

        new_port="$current_port"; new_psk="$current_psk"; new_network="$current_network"

        case "$choice" in
            1)
                select_network_mode_for_update "$current_network" "no" || continue
                new_network="$NETWORK_MODE"
                ;;
            2)
                while true; do
                    read -rp "请输入 Snell v5 监听端口 [默认: ${current_port}]: " new_port
                    new_port=${new_port:-$current_port}
                    validate_port_number "$new_port" || { echo -e "${RED}端口无效。${PLAIN}"; continue; }
                    port_is_available_for_snell "$new_port" && break
                done
                ;;
            3)
                ask_server_host_with_default "$current_host"
                if save_mode_state "snell" "$(jq -n --arg host "$SERVER_HOST" --arg network "$current_network" '{host:$host,network:$network}')"; then
                    echo -e "${GREEN}✔ 服务器地址已更新，不影响 Snell PSK 与端口。${PLAIN}"
                fi
                pause
                continue
                ;;
            4)
                echo -e "${YELLOW}[警告] 更换 PSK 后，所有客户端必须同步更新。${PLAIN}"
                read -rp "确认继续？[y/N]: " confirm
                [[ "$confirm" =~ ^[Yy]$ ]] || continue
                new_psk=$(openssl rand -base64 24 | tr -d '\n') || { echo -e "${RED}[错误] PSK 生成失败。${PLAIN}"; pause; continue; }
                ;;
            5)
                view_snell_config
                pause
                continue
                ;;
            0) return ;;
            *) continue ;;
        esac

        if [[ "$new_network" == "ipv6" ]]; then
            listen_value="[::]:${new_port}"
        else
            listen_value="0.0.0.0:${new_port}"
        fi
        ipv6_flag=$(snell_ipv6_egress_flag "$new_network" "$current_ipv6_flag")

        ensure_snell_user || { pause; continue; }
        ensure_snell_config_dir || { pause; continue; }
        write_snell_service || { pause; continue; }
        tmp=$(mktemp "${SNELL_CONF_DIR}/.ss2022-config.XXXXXX") || continue
        chmod 600 "$tmp"
        cat > "$tmp" <<CONFIG
[snell-server]
listen = ${listen_value}
psk = ${new_psk}
version = 5
ipv6 = ${ipv6_flag}
obfs = off
CONFIG

        if apply_snell_config "$tmp"; then
            save_mode_state "snell" "$(jq -n --arg host "$current_host" --arg network "$new_network" '{host:$host,network:$network}')" || true
            echo -e "${GREEN}✔ Snell v5 更新成功。${PLAIN}"
        else
            service_log_tail snell-v5 30 || true
        fi
        pause
    done
}

delete_ss2022() {
    if ! json_has_inbound_tag "$TAG_SS"; then echo -e "${YELLOW}未部署 SS2022。${PLAIN}"; pause; return; fi
    local yes=""; read -rp "确认删除 SS2022？[y/N]: " yes
    if [[ "$yes" =~ ^[Yy]$ ]] && remove_singbox_mode ss; then echo -e "${GREEN}✔ SS2022 已删除。${PLAIN}"; fi
    pause
}

delete_shadowtls() {
    if ! json_has_inbound_tag "$TAG_STLS"; then echo -e "${YELLOW}未部署 SS2022 + ShadowTLS v3。${PLAIN}"; pause; return; fi
    local yes=""; read -rp "确认删除 SS2022 + ShadowTLS v3？[y/N]: " yes
    if [[ "$yes" =~ ^[Yy]$ ]] && remove_singbox_mode stls; then echo -e "${GREEN}✔ SS2022 + ShadowTLS v3 已删除。${PLAIN}"; fi
    pause
}

delete_vless_reality() {
    local has_xray=0 has_legacy=0 yes=""
    xray_vless_exists && has_xray=1
    json_has_inbound_tag "$TAG_VLESS" && has_legacy=1
    if [[ $has_xray -eq 0 && $has_legacy -eq 0 ]]; then echo -e "${YELLOW}未部署 VLESS Reality。${PLAIN}"; pause; return; fi
    read -rp "确认删除 VLESS Reality（含旧 sing-box / 新 Xray 配置）？[y/N]: " yes
    if [[ "$yes" =~ ^[Yy]$ ]]; then
        if [[ $has_xray -eq 1 ]]; then service_disable_now "$XRAY_SERVICE_NAME"; rm -f "$XRAY_CONF"; fi
        if [[ $has_legacy -eq 1 ]]; then remove_singbox_mode vless || true; fi
        remove_mode_state "vless" || true
        echo -e "${GREEN}✔ VLESS Reality 已删除；Xray 二进制保留供后续部署。${PLAIN}"
    fi
    pause
}

delete_snell_v5() {
    if ! protocol_exists_snell; then echo -e "${YELLOW}未部署 Snell v5。${PLAIN}"; pause; return; fi
    local yes=""; read -rp "确认删除 Snell v5 配置与服务？[y/N]: " yes
    if [[ "$yes" =~ ^[Yy]$ ]]; then
        service_disable_now snell-v5
        rm -f "$SNELL_CONF" "$SNELL_SERVICE" "$SNELL_OPENRC_SERVICE" "$SNELL_OPENRC_PID" "$SNELL_OPENRC_LOG"
        remove_mode_state "snell" || true
        service_daemon_reload || true
        echo -e "${GREEN}✔ Snell v5 节点已删除，官方二进制保留。${PLAIN}"
    fi
    pause
}

protocol_action_menu() {
    local title="$1" deploy_fn="$2" update_fn="$3" delete_fn="$4"
    while true; do
        clear
        echo -e "${CYAN}════════════════════ ${title} ════════════════════${PLAIN}"
        echo "  1. 部署"
        echo "  2. 更新"
        echo "  3. 删除"
        echo "  0. 返回"
        echo -e "${CYAN}═══════════════════════════════════════════════════════${PLAIN}"
        read -rp "请选择 [0-3]: " c
        case "$c" in
            1) "$deploy_fn" ;;
            2) "$update_fn" ;;
            3) "$delete_fn" ;;
            0) return ;;
            *) echo -e "${RED}输入无效。${PLAIN}"; sleep 1 ;;
        esac
    done
}

# ==============================================================================
# [07] 协议部署、Xray 与 Snell 基础设施
# ==============================================================================

deploy_ss2022() {
    local excluded_tags='["ss-in"]'
    local inbound add_json

    if json_has_inbound_tag "$TAG_SS"; then
        echo -e "${YELLOW}SS2022 已存在。请返回并选择“更新”或“删除”。${PLAIN}"
        pause
        return
    fi

    echo -e "${CYAN}>> [1/3] 初始化系统与网络环境...${PLAIN}"
    if ! select_network_mode "yes" "yes"; then
        echo ""
        echo -e "${RED}[部署中止] SS2022 尚未进入端口配置阶段：系统/网络环境初始化失败或被取消。${PLAIN}"
        echo -e "${YELLOW}上方最后一条错误就是本次中止原因；当前不会写入 SS2022 节点配置。${PLAIN}"
        pause
        return
    fi

    echo -e "${CYAN}>> [2/3] 安装 / 校验 sing-box 核心与服务...${PLAIN}"
    if ! install_singbox_core; then
        echo ""
        echo -e "${RED}[部署中止] sing-box 核心或服务初始化失败，因此没有进入端口配置阶段。${PLAIN}"
        if platform_is_alpine; then
            echo -e "${YELLOW}Alpine / OpenRC 快速状态：${PLAIN}"
            [[ -x "$SINGBOX_BIN" ]] && "$SINGBOX_BIN" version 2>&1 | head -n 2 || true
            [[ -f "$SINGBOX_OPENRC_SERVICE" ]] && rc-service sing-box status 2>&1 || true
        fi
        pause
        return
    fi

    echo -e "${CYAN}>> [3/3] 配置 SS2022 监听端口与节点参数...${PLAIN}"
    ask_singbox_port "请输入 SS2022 监听端口" "58588" "$excluded_tags" || return
    get_ss_cipher_and_key || { pause; return; }
    ask_server_host
    ask_node_name "ss" || return

    inbound=$(jq -n \
        --arg listen "$LISTEN_ADDR" \
        --argjson port "$PORT" \
        --arg method "$METHOD" \
        --arg password "$SS_KEY" \
        '{
          type:"shadowsocks",
          tag:"ss-in",
          listen:$listen,
          listen_port:$port,
          method:$method,
          password:$password
        }')
    add_json=$(jq -n --argjson a "$inbound" '[$a]')

    if update_singbox_inbounds "$excluded_tags" "$add_json"; then
        apply_routing_config >/dev/null 2>&1 || echo -e "${YELLOW}[提示] 节点已部署，但现有分流配置未能自动应用，请进入“分流管理”重新应用。${PLAIN}"
        echo -e "${GREEN}✔ SS2022 部署成功。${PLAIN}"
        save_mode_state "ss" "$(jq -n --arg host "$SERVER_HOST" --arg host_v4 "$SERVER_HOST_V4" --arg host_v6 "$SERVER_HOST_V6" --arg network "$NETWORK_MODE" --arg name "$NODE_NAME" '{host:$host,host_v4:$host_v4,host_v6:$host_v6,network:$network,name:$name}')" || true
        show_ss_details "$SERVER_HOST" "$PORT" "$METHOD" "$SS_KEY" "$NODE_NAME" "$SERVER_HOST_V4" "$SERVER_HOST_V6"
    else
        service_log_tail sing-box 30 || true
    fi
    pause
}

deploy_shadowtls() {
    local excluded_tags='["ss-shadowtls-in","ss-shadowtls-backend","ss-shadowtls-udp"]'
    local tcp_port stls_pass sni udp_choice udp_enabled="false" udp_port=""

    if json_has_inbound_tag "$TAG_STLS"; then
        echo -e "${YELLOW}SS2022 + ShadowTLS v3 已存在。请返回并选择“更新”或“删除”。${PLAIN}"
        pause
        return
    fi
    local outer backend udp_inbound add_json=""
    local default_udp=""

    echo -e "${CYAN}>> [1/3] 初始化系统与网络环境...${PLAIN}"
    if ! select_network_mode "yes" "yes"; then
        echo ""
        echo -e "${RED}[部署中止] ShadowTLS 尚未进入端口配置阶段：系统/网络环境初始化失败或被取消。${PLAIN}"
        pause
        return
    fi

    echo -e "${CYAN}>> [2/3] 安装 / 校验 sing-box 核心与服务...${PLAIN}"
    if ! install_singbox_core; then
        echo ""
        echo -e "${RED}[部署中止] sing-box 核心或 OpenRC 服务初始化失败，因此没有进入端口配置阶段。${PLAIN}"
        if platform_is_alpine; then
            [[ -x "$SINGBOX_BIN" ]] && "$SINGBOX_BIN" version 2>&1 | head -n 2 || true
            [[ -f "$SINGBOX_OPENRC_SERVICE" ]] && rc-service sing-box status 2>&1 || true
        fi
        pause
        return
    fi

    echo -e "${CYAN}>> [3/3] 配置 ShadowTLS 端口与节点参数...${PLAIN}"
    ask_singbox_port "请输入 ShadowTLS 对外 TCP 端口（推荐 443）" "443" "$excluded_tags" || return
    tcp_port="$PORT"

    get_ss_cipher_and_key || { pause; return; }

    stls_pass=$(openssl rand -base64 24 | tr -d '\n') || {
        echo -e "${RED}[错误] ShadowTLS 密码生成失败。${PLAIN}"
        pause
        return
    }

    read -rp "请输入 ShadowTLS 握手/SNI 域名 [默认: www.microsoft.com]: " sni
    sni=${sni:-www.microsoft.com}

    echo ""
    read -rp "是否启用独立 SS2022 UDP Relay？[y/N]: " udp_choice
    if [[ "$udp_choice" =~ ^[Yy]$ ]]; then
        udp_enabled="true"
        default_udp=$(( (tcp_port + 10000) % 65535 ))
        [[ "$default_udp" -lt 1024 ]] && default_udp=58589
        while true; do
            read -rp "请输入独立 UDP 端口 [默认: ${default_udp}]: " udp_port
            udp_port=${udp_port:-$default_udp}
            if ! validate_port_number "$udp_port"; then
                echo -e "${RED}端口无效。${PLAIN}"
                continue
            fi
            # 对 UDP 端口同样检查 sing-box 配置；OS 层只要不是其他进程占用即可。
            if singbox_config_port_conflict "$udp_port" "$excluded_tags"; then
                echo -e "${RED}[错误] UDP 端口 ${udp_port} 已被其他 sing-box 入口配置占用。${PLAIN}"
                continue
            fi
            local sb_pid
            sb_pid=$(service_main_pid sing-box 2>/dev/null || true)
            if port_in_use_by_other_process "$udp_port" "$sb_pid" >/tmp/ss2022-udp-conflict.$$ 2>/dev/null; then
                echo -e "${RED}[错误] 端口 ${udp_port} 已被其他进程占用。${PLAIN}"
                cat /tmp/ss2022-udp-conflict.$$ 2>/dev/null || true
                rm -f /tmp/ss2022-udp-conflict.$$
                continue
            fi
            rm -f /tmp/ss2022-udp-conflict.$$ 2>/dev/null || true
            break
        done
    fi

    ask_server_host
    ask_node_name "shadowtls" || return

    outer=$(jq -n \
        --arg listen "$LISTEN_ADDR" \
        --argjson port "$tcp_port" \
        --arg password "$stls_pass" \
        --arg sni "$sni" \
        '{
          type:"shadowtls",
          tag:"ss-shadowtls-in",
          listen:$listen,
          listen_port:$port,
          version:3,
          users:[{name:"default",password:$password}],
          handshake:{server:$sni,server_port:443},
          strict_mode:true,
          detour:"ss-shadowtls-backend"
        }')

    backend=$(jq -n \
        --arg method "$METHOD" \
        --arg password "$SS_KEY" \
        '{
          type:"shadowsocks",
          tag:"ss-shadowtls-backend",
          listen:"127.0.0.1",
          network:"tcp",
          method:$method,
          password:$password
        }')

    if [[ "$udp_enabled" == "true" ]]; then
        udp_inbound=$(jq -n \
            --arg listen "$LISTEN_ADDR" \
            --argjson port "$udp_port" \
            --arg method "$METHOD" \
            --arg password "$SS_KEY" \
            '{
              type:"shadowsocks",
              tag:"ss-shadowtls-udp",
              listen:$listen,
              listen_port:$port,
              network:"udp",
              method:$method,
              password:$password
            }')
        add_json=$(jq -n --argjson a "$outer" --argjson b "$backend" --argjson c "$udp_inbound" '[$a,$b,$c]')
    else
        add_json=$(jq -n --argjson a "$outer" --argjson b "$backend" '[$a,$b]')
    fi

    if update_singbox_inbounds "$excluded_tags" "$add_json"; then
        apply_routing_config >/dev/null 2>&1 || echo -e "${YELLOW}[提示] 节点已部署，但现有分流配置未能自动应用，请进入“分流管理”重新应用。${PLAIN}"
        echo -e "${GREEN}✔ SS2022 + ShadowTLS v3 部署成功。${PLAIN}"
        save_mode_state "shadowtls" "$(jq -n --arg host "$SERVER_HOST" --arg host_v4 "$SERVER_HOST_V4" --arg host_v6 "$SERVER_HOST_V6" --arg network "$NETWORK_MODE" --arg name "$NODE_NAME" '{host:$host,host_v4:$host_v4,host_v6:$host_v6,network:$network,name:$name}')" || true
        show_shadowtls_details "$SERVER_HOST" "$tcp_port" "$METHOD" "$SS_KEY" "$stls_pass" "$sni" "$udp_enabled" "$udp_port" "$NODE_NAME" "$SERVER_HOST_V4" "$SERVER_HOST_V6"
    else
        service_log_tail sing-box 30 || true
    fi
    pause
}

deploy_vless_reality() {
    local vless_port uuid sni short_id fallback_profile='{}' fallback_choice="" fallback_mode=""
    local REALITY_PRIVATE_KEY="" REALITY_PUBLIC_KEY=""
    if xray_vless_exists; then
        echo -e "${YELLOW}VLESS Reality (Xray) 已存在。请返回并选择“更新”或“删除”。${PLAIN}"; pause; return
    fi
    if json_has_inbound_tag "$TAG_VLESS"; then
        echo -e "${YELLOW}[检测到旧配置] 当前 VLESS Reality 仍由 sing-box 承载。${PLAIN}"
        echo -e "${YELLOW}当前版本的 VLESS Reality 使用独立 ss2022-xray 服务。为避免与旧 sing-box VLESS 端口冲突，请先删除旧 VLESS，再重新部署。${PLAIN}"
        pause; return
    fi
    select_network_mode || return
    if [[ -x /usr/local/bin/xray ]] || { [[ "$PLATFORM_INIT" == "systemd" ]] && systemctl cat xray.service >/dev/null 2>&1; } || [[ -x /etc/init.d/xray ]] || [[ -f /usr/local/etc/xray/config.json ]]; then
        echo -e "${YELLOW}[提示] 检测到服务器已有 Xray。本脚本使用独立 ss2022-xray 服务、二进制和配置，不会覆盖或重启现有 xray.service。${PLAIN}"
    fi
    # 如果之前已经添加了 Xray 不原生支持的标准 SS 落地节点，VLESS 部署前补齐 sing-box Bridge 依赖。
    if routing_has_bridge_nodes; then
        ensure_existing_bridges_for_vless || { pause; return; }
    fi
    install_xray_core || { pause; return; }
    ask_xray_port "请输入 VLESS Reality 监听端口" "443" || return
    vless_port="$PORT"
    generate_xray_reality_keypair || { echo -e "${RED}[错误] Xray Reality 密钥对生成失败。${PLAIN}"; pause; return; }
    uuid=$("$XRAY_BIN" uuid 2>/dev/null | head -n1)
    [[ -n "$uuid" ]] || uuid=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || true)
    [[ -n "$uuid" ]] || { echo -e "${RED}[错误] UUID 生成失败。${PLAIN}"; pause; return; }
    short_id=$(openssl rand -hex 8) || { echo -e "${RED}[错误] Short ID 生成失败。${PLAIN}"; pause; return; }
    select_reality_sni "" || { echo "已取消 Reality SNI 选择。"; return; }
    sni="$REALITY_SELECTED_SNI"
    reality_fallback_explain
    reality_fallback_options
    while true; do
        read -rp "新节点回落防护 [0-3，默认 1]: " fallback_choice || return
        case "${fallback_choice:-1}" in
            1) fallback_mode=balanced ;;
            2) fallback_mode=strict ;;
            3) fallback_mode=off ;;
            0) return ;;
            *) echo "无效选项，请重新选择。"; continue ;;
        esac
        break
    done
    if [[ "$fallback_mode" != off ]] && ! reality_fallback_supported; then
        echo "BLOCKED: 核心版本未确认支持回落限速。"; return 1
    fi
    fallback_profile=$(reality_fallback_profile "$fallback_mode") || return 1
    ask_server_host
    ask_node_name "vless" || return
    if write_xray_vless_config "$LISTEN_ADDR" "$vless_port" "$uuid" "$sni" "$REALITY_PRIVATE_KEY" "$short_id" "$fallback_profile"; then
        save_mode_state "vless" "$(jq -n --arg host "$SERVER_HOST" --arg network "$NETWORK_MODE" --arg public_key "$REALITY_PUBLIC_KEY" --arg name "$NODE_NAME" '{host:$host,network:$network,public_key:$public_key,core:"xray",name:$name}')" || true
        apply_routing_config >/dev/null 2>&1 || echo -e "${YELLOW}[提示] VLESS 已部署，但现有分流配置未能自动应用。${PLAIN}"
        echo -e "${GREEN}✔ VLESS Reality (Xray) 部署成功。${PLAIN}"
        show_vless_details "$SERVER_HOST" "$vless_port" "$uuid" "$sni" "$REALITY_PUBLIC_KEY" "$short_id" "$NODE_NAME"
    else
        service_log_tail "$XRAY_SERVICE_NAME" 30 || true
    fi
    pause
}

ensure_xray_user() {
    ensure_managed_system_user "$XRAY_USER" "$XRAY_GROUP" "$XRAY_USER_MARKER" "$XRAY_GROUP_MARKER"
}
write_xray_service() {
    ensure_xray_user || return 1
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        cat > "$XRAY_SERVICE" <<'SERVICE'
[Unit]
Description=ss2022.sh managed Xray VLESS Reality service
Documentation=https://github.com/XTLS/Xray-core
After=network.target nss-lookup.target network-online.target
Wants=network-online.target

[Service]
Type=simple
User=ss2022-xray
Group=ss2022-xray
ExecStart=/usr/local/lib/ss2022/xray run -format json -config /etc/ss2022-xray/config.json
Restart=on-failure
RestartSec=10s
LimitNOFILE=1048576
UMask=0077
NoNewPrivileges=true
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
PrivateTmp=true
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK

[Install]
WantedBy=multi-user.target
SERVICE
        service_daemon_reload || return 1
        service_enable "$XRAY_SERVICE_NAME" || return 1
        return 0
    fi

    mkdir -p /var/log/ss2022 || return 1
    touch "$XRAY_OPENRC_LOG" || return 1
    chown "$XRAY_USER:$XRAY_GROUP" "$XRAY_OPENRC_LOG" || return 1
    chmod 640 "$XRAY_OPENRC_LOG"
    cat > "$XRAY_OPENRC_SERVICE" <<SERVICE
#!/sbin/openrc-run
description="vps-bootstrap Xray VLESS Reality"
command="$XRAY_BIN"
command_args="run -format json -config $XRAY_CONF"
command_user="$XRAY_USER:$XRAY_GROUP"
supervisor="supervise-daemon"
pidfile="$XRAY_OPENRC_PID"
output_log="$XRAY_OPENRC_LOG"
error_log="$XRAY_OPENRC_LOG"
respawn_delay=10
respawn_max=0
umask=0077

depend() {
    need net
    use dns
}
SERVICE
    chmod 755 "$XRAY_OPENRC_SERVICE"
    service_enable "$XRAY_SERVICE_NAME" || {
        echo -e "${RED}[错误] OpenRC 无法注册 $XRAY_SERVICE_NAME。${PLAIN}"
        return 1
    }
    return 0
}
install_xray_core() {
    local arch asset sha curl_family tmp zip url actual
    install_dependencies || return 1
    arch=$(uname -m)
    case "$arch" in
        x86_64|amd64) asset="Xray-linux-64.zip"; sha="$XRAY_SHA256_AMD64" ;;
        aarch64|arm64) asset="Xray-linux-arm64-v8a.zip"; sha="$XRAY_SHA256_ARM64" ;;
        *) echo -e "${RED}[错误] Xray 暂不支持当前 CPU 架构: ${arch}${PLAIN}"; return 1 ;;
    esac
    [[ "$NETWORK_MODE" == "ipv6" ]] && curl_family="-6" || curl_family="-4"
    tmp=$(mktemp -d /tmp/ss2022-xray-install.XXXXXX) || return 1
    zip="$tmp/$asset"
    url="https://github.com/XTLS/Xray-core/releases/download/v${XRAY_VERSION}/${asset}"
    echo -e "${YELLOW}>> 下载 Xray-core ${XRAY_VERSION} 官方稳定版并校验 SHA256...${PLAIN}"
    if ! curl $curl_family -fL --retry 3 --connect-timeout 15 --max-time 300 -o "$zip" "$url"; then
        rm -rf "$tmp"; echo -e "${RED}[错误] Xray 下载失败。${PLAIN}"; return 1
    fi
    actual=$(sha256sum "$zip" | awk '{print $1}')
    if [[ "$actual" != "$sha" ]]; then
        rm -rf "$tmp"; echo -e "${RED}[错误] Xray SHA256 校验失败。${PLAIN}"; return 1
    fi
    unzip -q "$zip" xray -d "$tmp/unpack" || { rm -rf "$tmp"; return 1; }
    install -d -m 755 "$(dirname "$XRAY_BIN")" || { rm -rf "$tmp"; return 1; }
    install -m 755 "$tmp/unpack/xray" "$XRAY_BIN" || { rm -rf "$tmp"; return 1; }
    rm -rf "$tmp"
    if ! "$XRAY_BIN" version >/dev/null 2>&1; then
        echo -e "${RED}[错误] Xray 安装后无法执行。${PLAIN}"
        platform_is_alpine && ldd "$XRAY_BIN" 2>&1 || true
        return 1
    fi
    if platform_is_alpine; then
        command -v setcap >/dev/null 2>&1 || { echo -e "${RED}[错误] Alpine 缺少 setcap。${PLAIN}"; return 1; }
        setcap cap_net_bind_service=+ep "$XRAY_BIN" || { echo -e "${RED}[错误] 无法为 Xray 设置低端口 capability。${PLAIN}"; return 1; }
        "$XRAY_BIN" version >/dev/null 2>&1 || { echo -e "${RED}[错误] Xray 设置 capability 后无法执行。${PLAIN}"; return 1; }
    fi
    write_xray_service || return 1
    echo -e "${GREEN}✔ Xray-core ${XRAY_VERSION} 已安装并通过固定 SHA256 校验。${PLAIN}"
}
generate_xray_reality_keypair() {
    local out private public
    out=$("$XRAY_BIN" x25519 2>/dev/null) || return 1
    private=$(printf '%s\n' "$out" | awk -F': *' '/^PrivateKey:/ {print $2; exit}')
    public=$(printf '%s\n' "$out" | awk -F': *' '/^Password \(PublicKey\):/ {print $2; exit}')
    # 兼容旧版 Xray 输出
    [[ -n "$private" ]] || private=$(printf '%s\n' "$out" | awk -F': *' '/^Private key:/ {print $2; exit}')
    [[ -n "$public" ]] || public=$(printf '%s\n' "$out" | awk -F': *' '/^Public key:/ {print $2; exit}')
    [[ -n "$public" ]] || public=$(printf '%s\n' "$out" | awk -F': *' '/^Password:/ {print $2; exit}')
    [[ -n "$private" && -n "$public" ]] || return 1
    REALITY_PRIVATE_KEY="$private"
    REALITY_PUBLIC_KEY="$public"
}

xray_port_conflict_configured() {
    local port="$1" exclude_current="${2:-no}"
    if [[ "$exclude_current" != "yes" ]] && xray_vless_exists && [[ "$(get_xray_vless_port)" == "$port" ]]; then
        return 0
    fi
    if singbox_config_port_conflict "$port" '[]'; then return 0; fi
    if [[ -f "$SNELL_CONF" ]] && [[ "$(snell_port_from_config 2>/dev/null || true)" == "$port" ]]; then return 0; fi
    return 1
}

# Opt-in, one-shot local selection from a high user-port range (normally below Linux ephemeral ports).
# The existing config/listener checks are reused. No network scans or firewall writes.
reality_random_high_port() {
    local current_port="${1:-}" port low="" high="" candidates
    command -v shuf >/dev/null 2>&1 && ss -H -lntup >/dev/null 2>&1 || return 1
    if [[ -r /proc/sys/net/ipv4/ip_local_port_range ]]; then
        read -r low high </proc/sys/net/ipv4/ip_local_port_range || true
    fi
    candidates=$(shuf -i 20000-29999 -n 20) || return 1
    while IFS= read -r port; do
        [[ "$port" =~ ^[0-9]{5}$ ]] && (( port >= 20000 && port <= 29999 )) || continue
        [[ "$port" != "$current_port" ]] || continue
        if [[ "$low" =~ ^[0-9]+$ && "$high" =~ ^[0-9]+$ ]] && (( port >= low && port <= high )); then continue; fi
        xray_port_conflict_configured "$port" no && continue
        port_in_use_by_other_process "$port" "" >/dev/null 2>&1 && continue
        printf '%s\n' "$port"; return 0
    done <<<"$candidates"
    return 1
}

ask_xray_port() {
    local prompt="$1" default="$2" current_port="${3:-}" input pid
    while true; do
        read -rp "${prompt} [默认: ${default}；r=随机高位端口]: " input || return 1
        input=${input:-$default}
        if [[ "$input" == r || "$input" == R ]]; then
            if ! input=$(reality_random_high_port "$current_port"); then
                echo "[提示] 未找到可确认空闲的随机高位端口，请手动输入。"; continue
            fi
            printf '已选择端口 %s（请确认云防火墙放行 TCP；不能保证不被全端口扫描）。\n' "$input"
        fi
        if [[ ! "$input" =~ ^[0-9]{1,5}$ ]]; then echo -e "${RED}输入无效，请输入 1-65535。${PLAIN}"; continue; fi
        input=$((10#$input))
        validate_port_number "$input" || { echo -e "${RED}输入无效，请输入 1-65535。${PLAIN}"; continue; }
        if [[ -n "$current_port" && "$input" == "$current_port" ]]; then PORT="$input"; return 0; fi
        if xray_port_conflict_configured "$input" no; then
            echo -e "${RED}[错误] 端口 ${input} 已被现有协议配置占用。${PLAIN}"; continue
        fi
        pid=$(service_main_pid "$XRAY_SERVICE_NAME" 2>/dev/null || true)
        if port_in_use_by_other_process "$input" "$pid" >/dev/null 2>&1; then
            echo -e "${RED}[错误] 端口 ${input} 已被其他进程占用。${PLAIN}"; continue
        fi
        PORT="$input"; return 0
    done
}

# Commit a candidate for this dedicated Xray service. The candidate must be in
# the same directory for atomic replacement. Existing config is preserved on failure.
xray_commit_config_candidate() {
    local candidate="$1" expected="${2:-}" backup="" actual="" had_old=0
    if [[ ! -f "$candidate" || -L "$candidate" || -L "$XRAY_CONF" ]]; then
        rm -f "$candidate"; echo "BLOCKED: 非常规配置文件。"; return 1
    fi
    if ! chown root:"$XRAY_GROUP" "$candidate" || ! chmod 640 "$candidate" ||
       ! "$XRAY_BIN" run -test -format json -config "$candidate" >/dev/null 2>&1; then
        rm -f "$candidate"; echo "BLOCKED: Xray 候选配置校验失败，原配置未变。"; return 1
    fi
    if [[ -n "$expected" ]]; then
        actual=$(sha256sum "$XRAY_CONF") || actual=""
        if [[ "${actual%% *}" != "$expected" ]]; then
            rm -f "$candidate"; echo "BLOCKED: 配置已变化，请重新打开菜单。"; return 1
        fi
    fi
    if [[ -f "$XRAY_CONF" ]]; then
        had_old=1
        backup=$(mktemp "$(dirname "$XRAY_CONF")/.config.rollback.XXXXXX") || { rm -f "$candidate"; return 1; }
        if ! cp -p "$XRAY_CONF" "$backup"; then rm -f "$candidate" "$backup"; return 1; fi
    fi
    if ! mv -f "$candidate" "$XRAY_CONF"; then rm -f "$candidate" "$backup"; return 1; fi
    if service_restart "$XRAY_SERVICE_NAME" >/dev/null 2>&1; then
        sleep 2
        if service_is_active "$XRAY_SERVICE_NAME"; then
            rm -f "$backup"
            echo "PASS: Xray 配置已校验，专用服务处于运行状态。"
            return 0
        fi
    fi
    echo "FAIL: Xray 未保持运行，正在恢复原配置。"
    if (( had_old )); then
        if mv -f "$backup" "$XRAY_CONF" && service_restart "$XRAY_SERVICE_NAME" >/dev/null 2>&1; then
            sleep 2
            if service_is_active "$XRAY_SERVICE_NAME"; then echo "ROLLBACK_PASS"; return 1; fi
        fi
        echo "ROLLBACK_FAILED: 请通过控制台检查专用 Xray 服务。"; return 1
    fi
    service_stop "$XRAY_SERVICE_NAME" >/dev/null 2>&1 || true
    rm -f "$XRAY_CONF"
    echo "ROLLBACK_NEW_CONFIG_REMOVED"
    return 1
}

write_xray_vless_config() {
    local listen="$1" port="$2" uuid="$3" sni="$4" private="$5" short_id="$6" candidate
    local conf_dir profile="${7:-}" expected=""
    if [[ -f "$XRAY_CONF" ]]; then
        expected=$(sha256sum "$XRAY_CONF") || return 1
        expected="${expected%% *}"
        # Preserve current protection during any unrelated node update.
        [[ -n "$profile" ]] || profile=$(reality_fallback_read) || return 1
    fi
    [[ -n "$profile" ]] || profile='{}'
    if [[ "$profile" != '{}' ]] && ! reality_fallback_supported; then
        echo "BLOCKED: 未确认当前 Xray 支持已有回落防护配置。"; return 1
    fi
    conf_dir=$(dirname "$XRAY_CONF")
    mkdir -p "$conf_dir" || return 1
    chown root:"$XRAY_GROUP" "$conf_dir" 2>/dev/null || true
    chmod 750 "$conf_dir"
    candidate=$(mktemp "${conf_dir}/config.tmp.json.XXXXXX") || return 1
    jq -n --arg listen "$listen" --argjson port "$port" --arg uuid "$uuid" --arg sni "$sni" --arg private "$private" --arg sid "$short_id" --argjson fallback "$profile" '{
      log:{loglevel:"warning"},
      inbounds:[{
        listen:$listen, port:$port, protocol:"vless", tag:"vless-reality-in",
        settings:{clients:[{id:$uuid,flow:"xtls-rprx-vision"}],decryption:"none"},
        streamSettings:{network:"tcp",security:"reality",realitySettings:({show:false,dest:($sni+":443"),xver:0,serverNames:[$sni],privateKey:$private,shortIds:[$sid]} + $fallback)}
      }],
      outbounds:[{protocol:"freedom",tag:"direct"}]
    }' > "$candidate" || { rm -f "$candidate"; return 1; }
    xray_commit_config_candidate "$candidate" "$expected"
}

ensure_snell_user() {
    ensure_managed_system_user "$SNELL_USER" "$SNELL_GROUP" "$SNELL_USER_MARKER" "$SNELL_GROUP_MARKER"
}
ensure_snell_config_dir() {
    ensure_project_config_dir "$SNELL_CONF_DIR" "$SNELL_GROUP" "$SNELL_DIR_MARKER"
}

snell_port_from_config() {
    [[ -f "$SNELL_CONF" ]] || return 1
    awk -F'[: ]+' '/^[[:space:]]*listen[[:space:]]*=/{gsub(/\[/,"",$0); gsub(/\]/,"",$0); print $NF; exit}' "$SNELL_CONF" 2>/dev/null
}

port_is_available_for_snell() {
    local port="$1"
    local current_port="" snell_pid=""

    current_port=$(snell_port_from_config 2>/dev/null || true)
    snell_pid=$(service_main_pid snell-v5 2>/dev/null || true)

    # 允许重新使用当前 Snell 自身端口。
    if [[ "$current_port" == "$port" && "$snell_pid" =~ ^[0-9]+$ && "$snell_pid" -gt 0 ]]; then
        if port_in_use_by_other_process "$port" "$snell_pid" >/tmp/ss2022-snell-conflict.$$ 2>/dev/null; then
            echo -e "${RED}[错误] 端口 ${port} 还被其他进程占用。${PLAIN}"
            cat /tmp/ss2022-snell-conflict.$$ 2>/dev/null || true
            rm -f /tmp/ss2022-snell-conflict.$$
            return 1
        fi
        rm -f /tmp/ss2022-snell-conflict.$$ 2>/dev/null || true
        return 0
    fi

    if [[ -f "$SINGBOX_CONF" ]] && jq -e --argjson p "$port" '.inbounds[]? | select((.listen_port // 0) == $p)' "$SINGBOX_CONF" >/dev/null 2>&1; then
        echo -e "${RED}[错误] 端口 ${port} 已被 sing-box 协议入口配置占用。${PLAIN}"
        return 1
    fi

    if port_in_use_by_other_process "$port" "" >/tmp/ss2022-snell-conflict.$$ 2>/dev/null; then
        echo -e "${RED}[错误] 端口 ${port} 已被占用：${PLAIN}"
        cat /tmp/ss2022-snell-conflict.$$ 2>/dev/null || true
        rm -f /tmp/ss2022-snell-conflict.$$
        return 1
    fi
    rm -f /tmp/ss2022-snell-conflict.$$ 2>/dev/null || true
    return 0
}

snell_binary_works() {
    local binary="$1" output=""
    [[ -x "$binary" ]] || return 1

    "$binary" --v >/dev/null 2>&1 && return 0
    "$binary" --version >/dev/null 2>&1 && return 0
    "$binary" -v >/dev/null 2>&1 && return 0

    if command -v ldd >/dev/null 2>&1; then
        output=$(ldd "$binary" 2>&1 || true)
        echo "$output" | grep -qiE 'not found|No such file|Error loading' && return 1
        [[ -n "$output" ]] && return 0
    fi
    return 1
}

install_snell_v5_core() {
    local arch sarch expected_sha url tmp zip actual candidate

    if platform_is_alpine; then
        echo -e "${RED}[错误] Snell v5 官方 Linux 二进制无法在 Alpine 3.21 + gcompat 下正常启动。${PLAIN}"
        echo -e "${YELLOW}为保持官方实现与系统安全，本脚本不注入第三方 glibc，也不改用非官方 Snell 实现。${PLAIN}"
        return 1
    fi

    snell_assert_safe_ownership || return 1
    install_dependencies || return 1

    arch=$(uname -m)
    case "$arch" in
        x86_64|amd64)
            sarch="amd64"
            expected_sha="$SNELL_SHA256_AMD64"
            ;;
        aarch64|arm64)
            sarch="aarch64"
            expected_sha="$SNELL_SHA256_ARM64"
            ;;
        *)
            echo -e "${RED}[错误] Snell v5 当前脚本仅支持 amd64 / aarch64。${PLAIN}"
            return 1
            ;;
    esac

    # 下载属于 VPS 主动外连，不能由 Snell IPv4/IPv6 入站监听模式强制选路。
    # IPv4 优先；仅下载失败时尝试 IPv6，以兼容 IPv6-only VPS。

    if [[ -x "$SNELL_BIN" ]]; then
        echo -e "${GREEN}✔ 已检测到 Snell v5 二进制；新文件通过完整校验与运行时自检后才会替换。${PLAIN}"
    fi

    tmp=$(mktemp -d /tmp/ss2022-snell-install.XXXXXX) || return 1
    zip="$tmp/snell.zip"
    candidate="${SNELL_CANDIDATE_PREFIX}.$"
    url="https://dl.nssurge.com/snell/snell-server-v${SNELL_VERSION}-linux-${sarch}.zip"

    echo -e "${YELLOW}>> 从 Surge 官方下载 Snell v${SNELL_VERSION}...${PLAIN}"
    if ! curl -fL -4 --connect-timeout 20 --max-time 120 --retry 3 --retry-delay 2 \
        -o "$zip" "$url"; then
        echo -e "${YELLOW}[提示] IPv4 下载失败，正在尝试 IPv6...${PLAIN}"
        rm -f "$zip"
        if ! curl -fL -6 --connect-timeout 20 --max-time 120 --retry 3 --retry-delay 2 \
            -o "$zip" "$url"; then
            rm -rf "$tmp"
            echo -e "${RED}[错误] Snell v5 IPv4/IPv6 下载均失败：${url}${PLAIN}"
            return 1
        fi
    fi

    actual=$(sha256sum "$zip" | awk '{print $1}')
    if [[ "$actual" != "$expected_sha" ]]; then
        echo -e "${RED}[错误] Snell v5 SHA256 校验失败，拒绝安装。${PLAIN}"
        echo -e "${YELLOW}期望: ${expected_sha}${PLAIN}"
        echo -e "${YELLOW}实际: ${actual}${PLAIN}"
        rm -rf "$tmp"
        return 1
    fi

    if ! unzip -tq "$zip" >/dev/null 2>&1; then
        echo -e "${RED}[错误] Snell 下载文件不是有效 ZIP。${PLAIN}"
        rm -rf "$tmp"
        return 1
    fi

    if unzip -Z1 "$zip" | grep -Eq '(^/|(^|/)\.\.(/|$))'; then
        echo -e "${RED}[错误] Snell ZIP 包含不安全路径，拒绝解压。${PLAIN}"
        rm -rf "$tmp"
        return 1
    fi

    unzip -oq "$zip" -d "$tmp" || {
        rm -rf "$tmp"
        return 1
    }

    if [[ ! -f "$tmp/snell-server" ]]; then
        echo -e "${RED}[错误] Snell ZIP 内未找到 snell-server。${PLAIN}"
        rm -rf "$tmp"
        return 1
    fi

    rm -f "$candidate"
    install -m 755 "$tmp/snell-server" "$candidate" || {
        rm -rf "$tmp"
        rm -f "$candidate"
        return 1
    }

    if ! snell_binary_works "$candidate"; then
        echo -e "${RED}[错误] Snell v5 官方二进制无法在当前系统正常加载/执行。${PLAIN}"
        if platform_is_alpine; then
            echo -e "${YELLOW}Surge 官方 Snell 依赖 glibc；当前 Alpine 的 gcompat 兼容层未通过运行时自检。${PLAIN}"
            echo -e "${YELLOW}为避免注入第三方 glibc 或改用非官方实现，本脚本停止部署；现有 Snell 二进制不会被覆盖。${PLAIN}"
            echo -e "${YELLOW}ldd 诊断：${PLAIN}"
            ldd "$candidate" 2>&1 || true
            apk info gcompat libstdc++ libgcc 2>&1 | head -n 30 || true
        fi
        rm -rf "$tmp"
        rm -f "$candidate"
        return 1
    fi

    mv -f "$candidate" "$SNELL_BIN" || {
        rm -rf "$tmp"
        rm -f "$candidate"
        return 1
    }
    mark_snell_project_managed || {
        rm -rf "$tmp"
        return 1
    }
    rm -rf "$tmp"

    echo -e "${GREEN}✔ Snell v${SNELL_VERSION} 官方二进制已通过 SHA256 与运行时自检。${PLAIN}"
    return 0
}

write_snell_service() {
    ensure_snell_user || return 1

    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        cat > "$SNELL_SERVICE" <<'SERVICE'
[Unit]
Description=Snell Server v5
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=snell
Group=snell
ExecStart=/usr/local/bin/snell-server-v5 -c /etc/snell/snell-v5.conf
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576
UMask=0077
NoNewPrivileges=true
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
PrivateTmp=true
ProtectHome=true
ProtectSystem=strict
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX

[Install]
WantedBy=multi-user.target
SERVICE
        service_daemon_reload || return 1
        service_enable snell-v5 || return 1
        return 0
    fi

    mkdir -p /var/log/ss2022 || return 1
    touch "$SNELL_OPENRC_LOG" || return 1
    chown "$SNELL_USER:$SNELL_GROUP" "$SNELL_OPENRC_LOG" || return 1
    chmod 640 "$SNELL_OPENRC_LOG"

    cat > "$SNELL_OPENRC_SERVICE" <<SERVICE
#!/sbin/openrc-run
description="vps-bootstrap Snell Server v5"
command="$SNELL_BIN"
command_args="-c $SNELL_CONF"
command_user="$SNELL_USER:$SNELL_GROUP"
supervisor="supervise-daemon"
pidfile="$SNELL_OPENRC_PID"
output_log="$SNELL_OPENRC_LOG"
error_log="$SNELL_OPENRC_LOG"
capabilities="^cap_net_bind_service"
no_new_privs=true
respawn_delay=5
respawn_max=0
umask=0077

depend() {
    need net
    use dns
}
SERVICE
    chmod 755 "$SNELL_OPENRC_SERVICE"
    if ! service_enable snell-v5; then
        echo -e "${RED}[错误] OpenRC 无法把 Snell v5 加入 default runlevel。${PLAIN}"
        return 1
    fi
    return 0
}

apply_snell_config() {
    local candidate="$1"
    local backup="" had_old=0

    ensure_snell_config_dir || return 1

    if [[ -f "$SNELL_CONF" ]]; then
        had_old=1
        backup=$(mktemp "/etc/snell/.ss2022-rollback.XXXXXX") || return 1
        cp -a "$SNELL_CONF" "$backup" || {
            rm -f "$backup"
            return 1
        }
    fi

    mv -f "$candidate" "$SNELL_CONF" || {
        rm -f "$candidate" "$backup"
        return 1
    }
    chown root:"$SNELL_GROUP" "$SNELL_CONF"
    chmod 640 "$SNELL_CONF"

    if ! service_restart snell-v5; then
        echo -e "${RED}[错误] Snell v5 启动失败，正在回滚配置...${PLAIN}"
        if [[ $had_old -eq 1 && -f "$backup" ]]; then
            mv -f "$backup" "$SNELL_CONF"
            chown root:"$SNELL_GROUP" "$SNELL_CONF"
            chmod 640 "$SNELL_CONF"
            service_restart snell-v5 >/dev/null 2>&1 || true
        else
            rm -f "$SNELL_CONF"
            service_stop snell-v5 >/dev/null 2>&1 || true
        fi
        return 1
    fi

    rm -f "$backup"
    return 0
}

deploy_snell_v5() {
    local snell_port psk listen_value ipv6_flag tmp

    if protocol_exists_snell; then
        echo -e "${YELLOW}Snell v5 已存在。请返回并选择“更新”或“删除”。${PLAIN}"
        pause
        return
    fi

    select_network_mode "no" || return
    install_snell_v5_core || { pause; return; }
    ensure_snell_user || { pause; return; }
    write_snell_service || { pause; return; }

    while true; do
        read -rp "请输入 Snell v5 监听端口 [默认: 63333]: " snell_port
        snell_port=${snell_port:-63333}
        if ! validate_port_number "$snell_port"; then
            echo -e "${RED}端口无效。${PLAIN}"
            continue
        fi
        port_is_available_for_snell "$snell_port" && break
    done

    psk=$(openssl rand -base64 24 | tr -d '\n') || {
        echo -e "${RED}[错误] Snell PSK 生成失败。${PLAIN}"
        pause
        return
    }

    if [[ "$NETWORK_MODE" == "ipv6" ]]; then
        listen_value="[::]:${snell_port}"
    else
        listen_value="0.0.0.0:${snell_port}"
    fi
    ipv6_flag=$(snell_ipv6_egress_flag "$NETWORK_MODE")

    ask_server_host
    ask_node_name "snell" || return

    ensure_snell_config_dir || { pause; return; }
    tmp=$(mktemp "${SNELL_CONF_DIR}/.ss2022-config.XXXXXX") || return
    chmod 600 "$tmp"
    cat > "$tmp" <<CONFIG
[snell-server]
listen = ${listen_value}
psk = ${psk}
version = 5
ipv6 = ${ipv6_flag}
obfs = off
CONFIG

    if apply_snell_config "$tmp"; then
        echo -e "${GREEN}✔ Snell v5 部署成功。${PLAIN}"
        save_mode_state "snell" "$(jq -n --arg host "$SERVER_HOST" --arg network "$NETWORK_MODE" --arg name "$NODE_NAME" '{host:$host,network:$network,name:$name}')" || true
        show_snell_details "$SERVER_HOST" "$snell_port" "$psk" "$NODE_NAME"
    else
        service_log_tail snell-v5 30 || true
    fi
    pause
}

# ==============================================================================
# [08] 节点配置查看
# ==============================================================================

view_ss2022_config() {
    local host host_v4="" host_v6="" network="" port method pass listen ip_type name
    json_has_inbound_tag "$TAG_SS" || {
        echo -e "${YELLOW}未部署 SS2022。${PLAIN}"
        return
    }

    port=$(jq -r --arg t "$TAG_SS" '.inbounds[] | select(.tag==$t) | .listen_port' "$SINGBOX_CONF")
    method=$(jq -r --arg t "$TAG_SS" '.inbounds[] | select(.tag==$t) | .method' "$SINGBOX_CONF")
    pass=$(jq -r --arg t "$TAG_SS" '.inbounds[] | select(.tag==$t) | .password' "$SINGBOX_CONF")
    listen=$(jq -r --arg t "$TAG_SS" '.inbounds[] | select(.tag==$t) | .listen' "$SINGBOX_CONF")

    host=$(get_mode_state_field "ss" "host" 2>/dev/null || true)
    if [[ -z "$host" ]]; then
        if [[ "$listen" == "::" ]]; then
            host=$(get_global_ipv6 2>/dev/null || echo "请填写IPv6地址")
        else
            host=$(get_inbound_ipv4 2>/dev/null || echo "请填写服务器地址")
        fi
    fi
    network=$(get_mode_state_field "ss" "network" 2>/dev/null || true)
    if [[ "$network" == "dual" ]]; then
        host_v4=$(get_mode_state_field "ss" "host_v4" 2>/dev/null || get_inbound_ipv4 2>/dev/null || true)
        host_v6=$(get_mode_state_field "ss" "host_v6" 2>/dev/null || get_public_ipv6 2>/dev/null || get_global_ipv6 2>/dev/null || true)
    fi
    warn_ingress_ipv4_mismatch "$host"
    [[ -z "$host_v4" || "$host_v4" == "$host" ]] || warn_ingress_ipv4_mismatch "$host_v4"
    name=$(get_node_name "ss")
    show_ss_details "$host" "$port" "$method" "$pass" "$name" "$host_v4" "$host_v6"
}

view_shadowtls_config() {
    local host host_v4="" host_v6="" network="" port method ss_pass stls_pass sni listen udp_enabled="false" udp_port="" name

    json_has_inbound_tag "$TAG_STLS" || {
        echo -e "${YELLOW}未部署 SS2022 + ShadowTLS。${PLAIN}"
        return
    }

    port=$(jq -r --arg t "$TAG_STLS" '.inbounds[] | select(.tag==$t) | .listen_port' "$SINGBOX_CONF")
    stls_pass=$(jq -r --arg t "$TAG_STLS" '.inbounds[] | select(.tag==$t) | .users[0].password' "$SINGBOX_CONF")
    sni=$(jq -r --arg t "$TAG_STLS" '.inbounds[] | select(.tag==$t) | .handshake.server' "$SINGBOX_CONF")
    listen=$(jq -r --arg t "$TAG_STLS" '.inbounds[] | select(.tag==$t) | .listen' "$SINGBOX_CONF")
    method=$(jq -r --arg t "$TAG_STLS_BACKEND" '.inbounds[] | select(.tag==$t) | .method' "$SINGBOX_CONF")
    ss_pass=$(jq -r --arg t "$TAG_STLS_BACKEND" '.inbounds[] | select(.tag==$t) | .password' "$SINGBOX_CONF")

    if json_has_inbound_tag "$TAG_STLS_UDP"; then
        udp_enabled="true"
        udp_port=$(get_inbound_port "$TAG_STLS_UDP")
    fi

    host=$(get_mode_state_field "shadowtls" "host" 2>/dev/null || true)
    if [[ -z "$host" ]]; then
        if [[ "$listen" == "::" ]]; then
            host=$(get_global_ipv6 2>/dev/null || echo "请填写IPv6地址")
        else
            host=$(get_inbound_ipv4 2>/dev/null || echo "请填写服务器地址")
        fi
    fi
    network=$(get_mode_state_field "shadowtls" "network" 2>/dev/null || true)
    if [[ "$network" == "dual" ]]; then
        host_v4=$(get_mode_state_field "shadowtls" "host_v4" 2>/dev/null || get_inbound_ipv4 2>/dev/null || true)
        host_v6=$(get_mode_state_field "shadowtls" "host_v6" 2>/dev/null || get_public_ipv6 2>/dev/null || get_global_ipv6 2>/dev/null || true)
    fi
    warn_ingress_ipv4_mismatch "$host"
    [[ -z "$host_v4" || "$host_v4" == "$host" ]] || warn_ingress_ipv4_mismatch "$host_v4"
    name=$(get_node_name "shadowtls")
    show_shadowtls_details "$host" "$port" "$method" "$ss_pass" "$stls_pass" "$sni" "$udp_enabled" "$udp_port" "$name" "$host_v4" "$host_v6"
}

view_vless_config() {
    local host port uuid sni private public short_id listen out name
    if ! xray_vless_exists; then
        if json_has_inbound_tag "$TAG_VLESS"; then
            echo -e "${YELLOW}检测到旧 sing-box VLESS Reality。当前版本请删除后重新部署为 Xray 版。${PLAIN}"
        else
            echo -e "${YELLOW}未部署 VLESS Reality。${PLAIN}"
        fi
        return
    fi
    port=$(get_xray_vless_port)
    uuid=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .settings.clients[0].id' "$XRAY_CONF")
    sni=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .streamSettings.realitySettings.serverNames[0]' "$XRAY_CONF")
    private=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .streamSettings.realitySettings.privateKey' "$XRAY_CONF")
    short_id=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .streamSettings.realitySettings.shortIds[0]' "$XRAY_CONF")
    listen=$(jq -r '.inbounds[] | select(.tag=="vless-reality-in") | .listen' "$XRAY_CONF")
    host=$(get_mode_state_field "vless" "host" 2>/dev/null || true)
    public=$(get_mode_state_field "vless" "public_key" 2>/dev/null || true)
    if [[ -z "$public" && -n "$private" ]]; then
        out=$("$XRAY_BIN" x25519 -i "$private" 2>/dev/null || true)
        public=$(printf '%s
' "$out" | awk -F': *' '/^Password \(PublicKey\):/ {print $2; exit}')
        [[ -n "$public" ]] || public=$(printf '%s
' "$out" | awk -F': *' '/^Public key:/ {print $2; exit}')
    fi
    if [[ -z "$host" ]]; then
        if [[ "$listen" == "::" ]]; then
            host=$(get_global_ipv6 2>/dev/null || echo "请填写IPv6地址")
        else
            host=$(get_inbound_ipv4 2>/dev/null || echo "请填写服务器地址")
        fi
    fi
    warn_ingress_ipv4_mismatch "$host"
    name=$(get_node_name "vless")
    show_vless_details "$host" "$port" "$uuid" "$sni" "$public" "$short_id" "$name"
}

view_snell_config() {
    local host port psk listen name

    [[ -f "$SNELL_CONF" ]] || {
        echo -e "${YELLOW}未部署 Snell v5。${PLAIN}"
        return
    }

    port=$(snell_port_from_config)
    psk=$(awk -F'=' '/^[[:space:]]*psk[[:space:]]*=/{sub(/^[[:space:]]*/,"",$2); sub(/[[:space:]]*$/,"",$2); print $2; exit}' "$SNELL_CONF")
    listen=$(awk -F'=' '/^[[:space:]]*listen[[:space:]]*=/{print $2; exit}' "$SNELL_CONF")

    host=$(get_mode_state_field "snell" "host" 2>/dev/null || true)
    if [[ -z "$host" ]]; then
        if [[ "$listen" == *"["* ]]; then
            host=$(get_global_ipv6 2>/dev/null || echo "请填写IPv6地址")
        else
            host=$(get_inbound_ipv4 2>/dev/null || echo "请填写服务器地址")
        fi
    fi
    warn_ingress_ipv4_mismatch "$host"
    name=$(get_node_name "snell")
    show_snell_details "$host" "$port" "$psk" "$name"
}

view_config_menu() {
    while true; do
        clear
        echo -e "${CYAN}════════════════════ 查看节点配置 ════════════════════${PLAIN}"
        echo "  1. SS2022"
        echo "  2. SS2022 + ShadowTLS v3"
        echo "  3. VLESS Reality"
        echo "  4. Snell v5"
        echo "  5. 修改节点名称"
        echo "  6. Snell v6"
        echo "  7. Hysteria 2（HY2）"
        echo "  0. 返回"
        echo -e "${CYAN}═══════════════════════════════════════════════════════${PLAIN}"
        read -rp "请选择 [0-6]: " c
        case "$c" in
            1) view_ss2022_config; pause ;;
            2) view_shadowtls_config; pause ;;
            3) view_vless_config; pause ;;
            4) view_snell_config; pause ;;
            5) node_name_management ;;
            6) snell6_load && view_snell_v6_config; pause ;;
            7) hy2_load && view_hy2_config; pause ;;
            0) return ;;
            *) echo -e "${RED}输入无效。${PLAIN}"; sleep 1 ;;
        esac
    done
}

remove_singbox_mode() {
    local mode="$1"
    local tags='[]'
    case "$mode" in
        ss) tags='["ss-in"]' ;;
        stls) tags='["ss-shadowtls-in","ss-shadowtls-backend","ss-shadowtls-udp"]' ;;
        vless) tags='["vless-reality-in"]' ;;
        *) return 1 ;;
    esac
    if update_singbox_inbounds "$tags" '[]'; then
        case "$mode" in
            ss) remove_mode_state "ss" || true ;;
            stls) remove_mode_state "shadowtls" || true ;;
            vless) remove_mode_state "vless" || true ;;
        esac
        return 0
    fi
    return 1
}

# ==============================================================================
# [09] 服务端分流：WARP / Chain / Rules
# ==============================================================================

routing_init_state() {
    mkdir -p "$STATE_DIR" || return 1
    chmod 700 "$STATE_DIR"
    if [[ ! -f "$ROUTING_FILE" ]]; then
        cat > "$ROUTING_FILE" <<EOF
{
  "version": 1,
  "default_outbound": "direct",
  "global_ip_family": "default",
  "warp": {
    "proxy_host": "127.0.0.1",
    "proxy_port": ${WARP_DEFAULT_PORT},
    "profile": "auto",
    "egress_family": "auto",
    "direct_ipv4": null,
    "direct_ipv6": null
  },
  "chain_nodes": [],
  "rules": []
}
EOF
        chmod 600 "$ROUTING_FILE"
        return 0
    fi

    local tmp
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    if ! jq --argjson port "$WARP_DEFAULT_PORT" '
      .version = (.version // 1) |
      .default_outbound = (.default_outbound // "direct") |
      .global_ip_family = (.global_ip_family // "default") |
      .warp = (.warp // {}) |
      .warp.proxy_host = (.warp.proxy_host // "127.0.0.1") |
      .warp.proxy_port = (.warp.proxy_port // $port) |
      .warp.profile = (.warp.profile // "auto") |
      .warp.egress_family = (.warp.egress_family // "auto") |
      .warp.direct_ipv4 = (.warp.direct_ipv4 // null) |
      .warp.direct_ipv6 = (.warp.direct_ipv6 // null) |
      .chain_nodes = (.chain_nodes // []) |
      .rules = (.rules // [])
    ' "$ROUTING_FILE" > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$ROUTING_FILE"
    chmod 600 "$ROUTING_FILE"
}

routing_commit_node_inventory_candidate() {
    # Inventory-only change: never touch active proxy configs or restart services.
    # Caller must ensure the candidate changes only unreferenced chain nodes.
    local candidate="$1" old_active new_active
    [[ -f "$candidate" ]] || return 1
    old_active=$(jq -c '{default_outbound,rules,global_ip_family,warp}' "$ROUTING_FILE") || return 1
    new_active=$(jq -c '{default_outbound,rules,global_ip_family,warp}' "$candidate") || return 1
    if [[ "$old_active" != "$new_active" ]]; then
        echo "[错误] 节点清单操作不得修改正在使用的分流规则。"
        rm -f "$candidate"
        return 1
    fi
    jq -e 'type=="object" and (.chain_nodes|type=="array") and (.rules|type=="array")' "$candidate" >/dev/null 2>&1 || { rm -f "$candidate"; return 1; }
    chmod 600 "$candidate"
    mv -f "$candidate" "$ROUTING_FILE"
}

routing_commit_state_candidate() {
    # 原子更新 routing.json：只有 sing-box / Xray 两侧都校验并应用成功后才提交状态。
    local candidate="$1" backup rc=0
    [[ -f "$candidate" ]] || return 1
    jq -e 'type=="object" and (.chain_nodes|type=="array") and (.rules|type=="array") and (.default_outbound|type=="string")' "$candidate" >/dev/null 2>&1 || {
        echo -e "${RED}[错误] 新分流状态文件格式无效。${PLAIN}"
        rm -f "$candidate"
        return 1
    }

    backup=$(mktemp "${STATE_DIR}/routing.json.rollback.XXXXXX") || { rm -f "$candidate"; return 1; }
    cp -a "$ROUTING_FILE" "$backup" || { rm -f "$candidate" "$backup"; return 1; }

    mv -f "$candidate" "$ROUTING_FILE" || { rm -f "$backup"; return 1; }
    chmod 600 "$ROUTING_FILE"

    if ! apply_routing_config; then
        rc=1
        echo -e "${YELLOW}>> 分流状态同步失败，恢复上一版 routing.json...${PLAIN}"
        mv -f "$backup" "$ROUTING_FILE"
        chmod 600 "$ROUTING_FILE"
    else
        rm -f "$backup"
    fi
    return "$rc"
}

routing_service_name() {
    case "$1" in
        openai) echo "OpenAI / ChatGPT" ;;
        gemini) echo "Google Gemini" ;;
        claude) echo "Claude (Anthropic)" ;;
        netflix) echo "Netflix" ;;
        youtube) echo "YouTube" ;;
        google) echo "Google" ;;
        telegram) echo "Telegram" ;;
        mytvsuper) echo "MyTVSuper" ;;
        4gtv) echo "4GTV（台湾四季线上）" ;;
        appletv) echo "Apple TV+" ;;
        tiktok) echo "TikTok" ;;
        custom) echo "自定义规则" ;;
        *) echo "$1" ;;
    esac
}

routing_preset_match_json() {
    case "$1" in
        openai)
            jq -nc '{domain:[],domain_suffix:["openai.com","chatgpt.com","oaistatic.com","oaiusercontent.com"],domain_keyword:[],ip_cidr:[]}'
            ;;
        gemini)
            # 避免泛匹配 google.com/googleapis.com，保留其它 Google 服务的独立出口。
            jq -nc '{domain:[],domain_suffix:["gemini.google.com","aistudio.google.com","generativelanguage.googleapis.com","ai.google.dev"],domain_keyword:[],ip_cidr:[]}'
            ;;
        claude)
            jq -nc '{domain:[],domain_suffix:["claude.ai","anthropic.com","claude.com","claudeusercontent.com"],domain_keyword:[],ip_cidr:[]}'
            ;;
        netflix)
            jq -nc '{domain:[],domain_suffix:["netflix.com","netflix.net","nflxext.com","nflximg.com","nflximg.net","nflxso.net","nflxvideo.net"],domain_keyword:[],ip_cidr:[]}'
            ;;
        youtube)
            jq -nc '{domain:[],domain_suffix:["youtube.com","youtube-nocookie.com","youtu.be","googlevideo.com","ytimg.com","gvt2.com"],domain_keyword:["youtube"],ip_cidr:[]}'
            ;;
        google)
            jq -nc '{domain:[],domain_suffix:["google.com","googleapis.com","gstatic.com","googleusercontent.com","1e100.net"],domain_keyword:[],ip_cidr:[]}'
            ;;
        telegram)
            jq -nc '{domain:[],domain_suffix:["telegram.org","telegram.me","t.me","telesco.pe"],domain_keyword:[],ip_cidr:["149.154.160.0/20","185.76.151.0/24","91.105.192.0/23","91.108.4.0/22","91.108.8.0/22","91.108.12.0/22","91.108.16.0/22","91.108.20.0/22","91.108.56.0/22","2001:67c:4e8::/48","2001:b28:f23c::/48","2001:b28:f23d::/48","2001:b28:f23f::/48","2a0a:f280::/32"]}'
            ;;
        mytvsuper)
            jq -nc '{domain:[],domain_suffix:["mytvsuper.com","tvb.com"],domain_keyword:["nowtv100","rthklive"],ip_cidr:[]}'
            ;;
        4gtv)
            # 仅匹配 4GTV 官方站点及平台常用专属 Hinet CDN，避免泛匹配共享 CDN。
            jq -nc '{domain:["4gtvfreepc-cds.cdn.hinet.net","4gtvfreepcvod-cds.cdn.hinet.net","4gtvpc-cds.cdn.hinet.net","4gtvpcvod-cds.cdn.hinet.net"],domain_suffix:["4gtv.tv"],domain_keyword:[],ip_cidr:[]}'
            ;;
        appletv)
            jq -nc '{domain:["hls-amt.itunes.apple.com","hls.itunes.apple.com","np-edge.itunes.apple.com","play-edge.itunes.apple.com","tv.applemusic.com","uts-api.itunes.apple.com"],domain_suffix:["tv.apple.com"],domain_keyword:[],ip_cidr:[]}'
            ;;
        tiktok)
            jq -nc '{domain:["lf16-effectcdn.byteeffecttos-g.com","lf16-pkgcdn.pitaya-clientai.com","p16-tiktokcdn-com.akamaized.net"],domain_suffix:["bytedapm.com","bytegecko-i18n.com","byteintlapi.com","byteoversea.com","ibytedtos.com","ibyteimg.com","ipstatp.com","isnssdk.com","muscdn.com","musical.ly","sgpstatp.com","snssdk.com","tik-tokapi.com","tiktok.com","tiktokcdn-us.com","tiktokcdn.com","tiktokd.net","tiktokd.org","tiktokmusic.app","tiktokv.com","tiktokv.us","ttwebview.com"],domain_keyword:["tiktok","musical.ly"],ip_cidr:[]}'
            ;;
        *)
            jq -nc '{domain:[],domain_suffix:[],domain_keyword:[],ip_cidr:[]}'
            ;;
    esac
}

routing_rule_match_json() {
    local rule_json="$1" service custom_type values preset
    service=$(jq -r '.service // "custom"' <<<"$rule_json")
    if [[ "$service" != "custom" ]]; then
        routing_preset_match_json "$service"
        return
    fi
    custom_type=$(jq -r '.custom_type // "domain_suffix"' <<<"$rule_json")
    values=$(jq -c '.values // []' <<<"$rule_json")
    case "$custom_type" in
        domain) jq -nc --argjson v "$values" '{domain:$v,domain_suffix:[],domain_keyword:[],ip_cidr:[]}' ;;
        domain_suffix) jq -nc --argjson v "$values" '{domain:[],domain_suffix:$v,domain_keyword:[],ip_cidr:[]}' ;;
        domain_keyword) jq -nc --argjson v "$values" '{domain:[],domain_suffix:[],domain_keyword:$v,ip_cidr:[]}' ;;
        ip_cidr) jq -nc --argjson v "$values" '{domain:[],domain_suffix:[],domain_keyword:[],ip_cidr:$v}' ;;
        *) jq -nc '{domain:[],domain_suffix:[],domain_keyword:[],ip_cidr:[]}' ;;
    esac
}

routing_compiled_rules_json() {
    # Google 预置的 google.com/googleapis.com 会覆盖 Gemini 的专用域名。
    # 仅在 Google 位于 Gemini 之前时，将 Gemini 插入 Google 前面；
    # 其余规则次序及 routing.json 中用户保存的顺序均保持不变。
    jq -c '
      .rules as $rules |
      ($rules | map(.service) | index("google")) as $google_idx |
      ($rules | map(.service) | index("gemini")) as $gemini_idx |
      if $google_idx != null and $gemini_idx != null and $google_idx < $gemini_idx then
        $rules[$gemini_idx] as $gemini |
        ($rules | del(.[$gemini_idx]) | .[0:$google_idx] + [$gemini] + .[$google_idx:])
      else $rules end
    ' "$ROUTING_FILE"
}

routing_node_name_exists() {
    local name="$1"
    routing_init_state || return 1
    jq -e --arg name "$name" 'any(.chain_nodes[]?; .name==$name)' "$ROUTING_FILE" >/dev/null 2>&1
}

routing_preset_rule_exists() {
    local service="$1"
    routing_init_state || return 1
    [[ "$service" != "custom" ]] || return 1
    jq -e --arg service "$service" 'any(.rules[]?; .service==$service)' "$ROUTING_FILE" >/dev/null 2>&1
}

routing_resolve_outbound_ref() {
    local ref="$1" resolved
    if [[ "$ref" == "default" ]]; then
        resolved=$(jq -r '.default_outbound // "direct"' "$ROUTING_FILE" 2>/dev/null)
        [[ -n "$resolved" && "$resolved" != "default" ]] || resolved="direct"
        echo "$resolved"
    else
        echo "$ref"
    fi
}

routing_outbound_label() {
    local ref="$1" id name
    case "$ref" in
        default) echo "DEFAULT（跟随全局默认出口）" ;;
        direct) echo "DIRECT（本 VPS）" ;;
        warp) echo "WARP（$(warp_egress_label)）" ;;
        chain:*)
            id=${ref#chain:}
            name=$(jq -r --arg id "$id" '.chain_nodes[]? | select(.id==$id) | .name // empty' "$ROUTING_FILE" 2>/dev/null | head -n1)
            echo "${name:-$id}"
            ;;
        *) echo "$ref" ;;
    esac
}

routing_tag_singbox() {
    local ref
    ref=$(routing_resolve_outbound_ref "$1")
    case "$ref" in
        direct) echo "direct" ;;
        warp) echo "route-warp" ;;
        chain:*) echo "route-chain-${ref#chain:}" ;;
        *) echo "direct" ;;
    esac
}

routing_tag_xray() {
    local ref family="${2:-default}" base
    ref=$(routing_resolve_outbound_ref "$1")
    case "$ref" in
        direct) base="route-direct" ;;
        warp) base="route-warp" ;;
        chain:*) base="route-chain-${ref#chain:}" ;;
        *) base="route-direct" ;;
    esac
    case "$family" in
        ipv4) echo "${base}-v4" ;;
        ipv6) echo "${base}-v6" ;;
        *) echo "$base" ;;
    esac
}

warp_proxy_port() {
    routing_init_state || { echo "$WARP_DEFAULT_PORT"; return; }
    jq -r --argjson p "$WARP_DEFAULT_PORT" '.warp.proxy_port // $p' "$ROUTING_FILE" 2>/dev/null
}

warp_direct_ipv4_ready() {
    curl -4fsS --connect-timeout 4 --max-time 8 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | grep -q '^ip='
}

warp_direct_ipv6_ready() {
    curl -6fsS --connect-timeout 4 --max-time 8 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | grep -q '^ip='
}

warp_detect_direct_profile() {
    # 只测试系统原生网络。WARP 使用 Local Proxy，不会影响这里的 DIRECT 探测。
    WARP_DIRECT_IPV4=false
    WARP_DIRECT_IPV6=false
    WARP_PROFILE="unknown"
    WARP_RECOMMENDED_FAMILY="default"

    warp_direct_ipv4_ready && WARP_DIRECT_IPV4=true
    warp_direct_ipv6_ready && WARP_DIRECT_IPV6=true

    # 首次进入 WARP 菜单时 DNS 可能尚未初始化；此时用本机地址+默认路由作为保守兜底。
    if [[ "$WARP_DIRECT_IPV4" == false ]] && ip -4 route show default 2>/dev/null | grep -q '^default ' \
       && ip -4 addr show scope global 2>/dev/null | grep -q 'inet '; then
        WARP_DIRECT_IPV4=true
    fi
    if [[ "$WARP_DIRECT_IPV6" == false ]] && ip -6 route show default 2>/dev/null | grep -q '^default ' \
       && ip -6 addr show scope global 2>/dev/null | grep -q 'inet6 '; then
        WARP_DIRECT_IPV6=true
    fi

    if [[ "$WARP_DIRECT_IPV4" == true && "$WARP_DIRECT_IPV6" == false ]]; then
        WARP_PROFILE="supplement_ipv6"
        WARP_RECOMMENDED_FAMILY="ipv6"
    elif [[ "$WARP_DIRECT_IPV4" == false && "$WARP_DIRECT_IPV6" == true ]]; then
        WARP_PROFILE="supplement_ipv4"
        WARP_RECOMMENDED_FAMILY="ipv4"
    elif [[ "$WARP_DIRECT_IPV4" == true && "$WARP_DIRECT_IPV6" == true ]]; then
        WARP_PROFILE="dual_stack"
        WARP_RECOMMENDED_FAMILY="default"
    fi
}

warp_profile_label() {
    local profile="${1:-unknown}"
    case "$profile" in
        supplement_ipv6) echo "IPv4-only：WARP 补充 IPv6" ;;
        supplement_ipv4) echo "IPv6-only：WARP 补充 IPv4" ;;
        dual_stack) echo "原生双栈：WARP 作为可选额外出口" ;;
        *) echo "未识别 / 尚未检测" ;;
    esac
}

warp_save_detected_profile() {
    routing_init_state || return 1
    local tmp
    warp_detect_direct_profile
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    jq --arg profile "$WARP_PROFILE" \
       --argjson v4 "$WARP_DIRECT_IPV4" \
       --argjson v6 "$WARP_DIRECT_IPV6" \
       '.warp.profile=$profile | .warp.direct_ipv4=$v4 | .warp.direct_ipv6=$v6' \
       "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    mv -f "$tmp" "$ROUTING_FILE"
    chmod 600 "$ROUTING_FILE"
}

warp_show_direct_profile() {
    warp_detect_direct_profile
    echo "VPS 原生网络："
    if [[ "$WARP_DIRECT_IPV4" == true ]]; then echo -e "  IPv4 : ${GREEN}可用${PLAIN}"; else echo -e "  IPv4 : ${YELLOW}不可用${PLAIN}"; fi
    if [[ "$WARP_DIRECT_IPV6" == true ]]; then echo -e "  IPv6 : ${GREEN}可用${PLAIN}"; else echo -e "  IPv6 : ${YELLOW}不可用${PLAIN}"; fi
    echo "推荐模式：$(warp_profile_label "$WARP_PROFILE")"
    case "$WARP_PROFILE" in
        supplement_ipv6)
            echo "  DIRECT → VPS 原生 IPv4"
            echo "  WARP   → 推荐仅 IPv6（按分流规则调用）"
            ;;
        supplement_ipv4)
            echo "  DIRECT → VPS 原生 IPv6"
            echo "  WARP   → 推荐仅 IPv4（按分流规则调用）"
            ;;
        dual_stack)
            echo "  DIRECT → VPS 原生 IPv4 / IPv6"
            echo "  WARP   → 可选 IPv4 / IPv6 额外出口"
            ;;
        *)
            echo "  无法确认原生公网协议族，请先检查 VPS 网络。"
            ;;
    esac
}

warp_test_family() {
    local family="$1" port url out
    port=$(warp_proxy_port)
    [[ "$family" == "ipv6" ]] && url="https://api6.ipify.org" || url="https://api4.ipify.org"
    out=$(curl -fsS --connect-timeout 8 --max-time 15 --socks5-hostname "127.0.0.1:${port}" "$url" 2>/dev/null) || return 1
    printf '%s' "$out"
}

warp_recommended_family() {
    warp_detect_direct_profile
    printf '%s' "$WARP_RECOMMENDED_FAMILY"
}

warp_egress_family() {
    routing_init_state || { echo "auto"; return; }
    jq -r '.warp.egress_family // "auto"' "$ROUTING_FILE" 2>/dev/null
}

warp_effective_egress_family() {
    local mode
    mode=$(warp_egress_family)
    case "$mode" in
        ipv4_only|ipv6_only|dual) echo "$mode"; return ;;
    esac
    # dev15 升级兼容：旧状态尚未选择时，按 VPS 原生网络自动取“补缺”模式。
    warp_detect_direct_profile
    case "$WARP_PROFILE" in
        supplement_ipv6) echo "ipv6_only" ;;
        supplement_ipv4) echo "ipv4_only" ;;
        dual_stack) echo "dual" ;;
        *) echo "dual" ;;
    esac
}

warp_egress_label() {
    case "${1:-$(warp_effective_egress_family)}" in
        ipv6_only) echo "仅 IPv6（IPv4 保持 DIRECT）" ;;
        ipv4_only) echo "仅 IPv4（IPv6 保持 DIRECT）" ;;
        dual) echo "IPv4 + IPv6" ;;
        *) echo "自动" ;;
    esac
}

warp_family_allowed() {
    local family="$1" mode
    mode=$(warp_effective_egress_family)
    case "$mode:$family" in
        dual:ipv4|dual:ipv6|ipv4_only:ipv4|ipv6_only:ipv6) return 0 ;;
        *) return 1 ;;
    esac
}

warp_effective_rule_family() {
    local requested="${1:-default}" mode
    mode=$(warp_effective_egress_family)
    case "$mode" in
        ipv4_only) echo "ipv4" ;;
        ipv6_only) echo "ipv6" ;;
        *) echo "$requested" ;;
    esac
}

routing_global_ip_family() {
    routing_init_state >/dev/null 2>&1 || { echo "default"; return; }
    jq -r '.global_ip_family // "default"' "$ROUTING_FILE" 2>/dev/null
}

routing_ip_family_label() {
    case "${1:-default}" in
        ipv4) echo "仅 IPv4" ;;
        ipv6) echo "仅 IPv6" ;;
        *) echo "双栈 / 默认" ;;
    esac
}

routing_effective_family() {
    local requested="${1:-default}" ref="${2:-direct}" family global actual_ref
    global=$(routing_global_ip_family)
    family="$requested"
    [[ "$family" == "default" ]] && family="$global"
    actual_ref=$(routing_resolve_outbound_ref "$ref")
    if [[ "$actual_ref" == "warp" ]]; then
        family=$(warp_effective_rule_family "$family")
    fi
    echo "$family"
}

warp_choose_egress_family() {
    warp_detect_direct_profile
    local c default_choice recommendation

    case "$WARP_PROFILE" in
        supplement_ipv6)
            default_choice=2
            recommendation="推荐：仅 WARP IPv6；VPS 原生 IPv4 继续 DIRECT"
            ;;
        supplement_ipv4)
            default_choice=1
            recommendation="推荐：仅 WARP IPv4；VPS 原生 IPv6 继续 DIRECT"
            ;;
        dual_stack)
            default_choice=3
            recommendation="推荐：WARP IPv4 + IPv6 双栈"
            ;;
        *)
            echo -e "${RED}[错误] 无法识别 VPS 原生 IPv4/IPv6，不能安全选择 WARP 出口模式。${PLAIN}"
            return 1
            ;;
    esac

    echo -e "${CYAN}请选择 WARP 实际出口模式：${PLAIN}"
    echo ""
    case "$WARP_PROFILE" in
        supplement_ipv4) echo "  1. 仅启用 WARP IPv4（推荐；VPS IPv6 继续 DIRECT）" ;;
        *)               echo "  1. 仅启用 WARP IPv4" ;;
    esac
    case "$WARP_PROFILE" in
        supplement_ipv6) echo "  2. 仅启用 WARP IPv6（推荐；VPS IPv4 继续 DIRECT）" ;;
        *)               echo "  2. 仅启用 WARP IPv6" ;;
    esac
    case "$WARP_PROFILE" in
        dual_stack) echo "  3. WARP IPv4 + IPv6 双栈（推荐）" ;;
        *)          echo "  3. WARP IPv4 + IPv6 双栈" ;;
    esac
    echo "  0. 取消"
    echo ""
    echo -e "${YELLOW}${recommendation}${PLAIN}"
    read -rp "请选择 [0-3，默认 ${default_choice}]: " c
    c=${c:-$default_choice}
    case "$c" in
        1) WARP_SELECTED_EGRESS="ipv4_only" ;;
        2) WARP_SELECTED_EGRESS="ipv6_only" ;;
        3) WARP_SELECTED_EGRESS="dual" ;;
        0) return 1 ;;
        *) echo -e "${RED}[错误] 无效选择。${PLAIN}"; return 1 ;;
    esac

    echo ""
    echo -e "已选择：${GREEN}$(warp_egress_label "$WARP_SELECTED_EGRESS")${PLAIN}"
}

warp_save_egress_family() {
    local mode="$1" tmp
    case "$mode" in ipv4_only|ipv6_only|dual) ;; *) return 1 ;; esac
    routing_init_state || return 1
    if [[ "$mode" != "dual" ]] && [[ "$(jq -r '.default_outbound' "$ROUTING_FILE")" == "warp" ]]; then
        echo -e "${RED}[错误] 当前全局默认出口仍是 WARP。请先改为 DIRECT 或落地节点，再启用单地址族 WARP。${PLAIN}"
        return 1
    fi
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    jq --arg mode "$mode" '.warp.egress_family=$mode' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    mv -f "$tmp" "$ROUTING_FILE"
    chmod 600 "$ROUTING_FILE"
}

warp_proxy_ready() {
    local port
    command -v warp-cli >/dev/null 2>&1 || return 1
    port=$(warp_proxy_port)
    ss -H -ltn 2>/dev/null | awk -v p=":${port}" '$4 ~ p"$" {found=1} END{exit !found}' || return 1
    warp-cli --accept-tos status 2>/dev/null | grep -qi 'Connected' || return 1
    return 0
}

warp_is_referenced() {
    routing_init_state || return 1
    jq -e '.default_outbound=="warp" or any(.rules[]?; .outbound=="warp")' "$ROUTING_FILE" >/dev/null 2>&1
}

routing_node_is_referenced() {
    local id="$1"
    routing_init_state || return 1
    jq -e --arg ref "chain:${id}" '.default_outbound==$ref or any(.rules[]?; .outbound==$ref)' "$ROUTING_FILE" >/dev/null 2>&1
}

url_decode_simple() {
    # SIP002 URI userinfo uses percent-encoding; a literal + is part of a Base64 key, not a space.
    local data="$1"
    printf '%b' "${data//%/\\x}"
}

base64url_decode() {
    local s="$1" mod
    s=${s//-/+}; s=${s//_/\/}
    mod=$(( ${#s} % 4 ))
    [[ $mod -eq 2 ]] && s+="=="
    [[ $mod -eq 3 ]] && s+="="
    printf '%s' "$s" | base64 -d 2>/dev/null
}

parse_ss_uri() {
    # 兼容三类常见 Shadowsocks URI:
    #   1) SIP002: ss://BASE64URL(method:password)@host:port
    #   2) 明文 userinfo: ss://method:password@host:port
    #   3) 旧格式: ss://BASE64(method:password@host:port)
    #
    # query/fragment 不参与核心解析；若 query 中含 plugin=，由调用方决定是否接受。
    local raw="$1" uri query="" userinfo hostport decoded host port method pass full
    [[ "$raw" == ss://* ]] || return 1
    uri=${raw#ss://}
    uri=${uri%%#*}
    if [[ "$uri" == *"?"* ]]; then
        query=${uri#*\?}
        uri=${uri%%\?*}
    fi

    if [[ "$uri" == *"@"* ]]; then
        userinfo=${uri%@*}
        hostport=${uri##*@}
        if [[ "$userinfo" == *:* ]]; then
            decoded=$(url_decode_simple "$userinfo")
        else
            decoded=$(base64url_decode "$userinfo") || return 1
        fi
    else
        full=$(base64url_decode "$uri") || return 1
        [[ "$full" == *"@"* ]] || return 1
        decoded=${full%@*}
        hostport=${full##*@}
    fi

    method=${decoded%%:*}
    pass=${decoded#*:}
    [[ "$decoded" == *:* && -n "$method" && -n "$pass" ]] || return 1

    if [[ "$hostport" =~ ^\[([^]]+)\]:([0-9]+)$ ]]; then
        host=${BASH_REMATCH[1]}; port=${BASH_REMATCH[2]}
    elif [[ "$hostport" =~ ^([^:]+):([0-9]+)$ ]]; then
        host=${BASH_REMATCH[1]}; port=${BASH_REMATCH[2]}
    else
        return 1
    fi
    validate_port_number "$port" || return 1

    CHAIN_SERVER="$host"
    CHAIN_PORT="$port"
    CHAIN_METHOD="$method"
    CHAIN_PASSWORD="$pass"
    CHAIN_SS_QUERY="$query"
}

normalize_standard_ss_method() {
    case "$1" in
        chacha20-poly1305) echo "chacha20-ietf-poly1305" ;;
        xchacha20-poly1305) echo "xchacha20-ietf-poly1305" ;;
        *) echo "$1" ;;
    esac
}

# Shadowsocks 落地能力判断：
# - SS2022 与常见 AEAD 优先由 Xray 原生直连；
# - aes-192-gcm / Legacy 等 Xray 不支持的方法，才通过 sing-box 本地 Bridge。
singbox_supports_standard_ss_method() {
    case "$1" in
        aes-128-gcm|aes-192-gcm|aes-256-gcm|chacha20-ietf-poly1305|xchacha20-ietf-poly1305|\
        aes-128-ctr|aes-192-ctr|aes-256-ctr|aes-128-cfb|aes-192-cfb|aes-256-cfb|\
        rc4-md5|chacha20-ietf|xchacha20) return 0 ;;
        *) return 1 ;;
    esac
}

xray_supports_ss_method() {
    case "$1" in
        2022-blake3-aes-128-gcm|2022-blake3-aes-256-gcm|2022-blake3-chacha20-poly1305|\
        aes-128-gcm|aes-256-gcm|chacha20-ietf-poly1305|xchacha20-ietf-poly1305) return 0 ;;
        *) return 1 ;;
    esac
}

standard_ss_method_is_legacy() {
    case "$1" in
        aes-128-ctr|aes-192-ctr|aes-256-ctr|aes-128-cfb|aes-192-cfb|aes-256-cfb|rc4-md5|chacha20-ietf|xchacha20) return 0 ;;
        *) return 1 ;;
    esac
}

validate_standard_ss_outbound() {
    local method="$1" pass="$2"
    singbox_supports_standard_ss_method "$method" || return 1
    [[ -n "$pass" ]]
}

# 为需要 sing-box Bridge 的标准 SS 节点分配稳定的本地 SOCKS 端口。
# 40000 预留给 WARP；Bridge 使用 41000-41999。
allocate_ss_bridge_port() {
    local p used
    routing_init_state || return 1
    for p in $(seq 41000 41999); do
        used=$(jq -r --argjson p "$p" 'any(.chain_nodes[]?; (.bridge_port // 0) == $p)' "$ROUTING_FILE" 2>/dev/null || echo false)
        [[ "$used" == "true" ]] && continue
        if command -v ss >/dev/null 2>&1 && ss -lntH 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)$p$"; then
            continue
        fi
        echo "$p"
        return 0
    done
    return 1
}

routing_has_bridge_nodes() {
    [[ -f "$ROUTING_FILE" ]] || return 1
    jq -e 'any(.chain_nodes[]?; .type=="shadowsocks" and (.bridge_required // false)==true)' "$ROUTING_FILE" >/dev/null 2>&1
}

# 当 VLESS/Xray 需要使用 Xray 不支持的标准 SS 算法时，sing-box 是必要依赖。
# 不静默安装：第一次明确告诉用户原因并确认。
ensure_singbox_for_ss_bridge() {
    [[ -x "$SINGBOX_BIN" && -f "$SINGBOX_CONF" ]] && return 0

    echo -e "${YELLOW}========================================${PLAIN}"
    echo -e "${YELLOW} 需要安装 sing-box（本地 SS Bridge）${PLAIN}"
    echo -e "${YELLOW}========================================${PLAIN}"
    echo "当前标准 Shadowsocks 落地算法无法由 Xray 原生连接。"
    echo "VLESS Reality 需要通过本机 SOCKS Bridge 交给 sing-box 转发。"
    echo ""
    echo "将安装 sing-box ${SINGBOX_VERSION}，仅作为本脚本组件使用。"
    echo "不会因此额外开放公网 SS2022 端口。"
    local ans
    read -rp "是否继续安装？[y/N]: " ans
    [[ "$ans" =~ ^[Yy]$ ]] || {
        echo -e "${YELLOW}[取消] 未安装 sing-box，标准 SS 落地节点未添加。${PLAIN}"
        return 1
    }

    install_singbox_core || return 1
    ensure_base_singbox_config || return 1
    echo -e "${GREEN}✔ sing-box 已安装，本地 Bridge 依赖就绪。${PLAIN}"
    return 0
}

chain_node_type_label() {
    case "$1" in
        ss2022|shadowsocks) echo "Shadowsocks" ;;
        socks5) echo "SOCKS5" ;;
        vless_reality) echo "VLESS Reality" ;;
        vless_tls) echo "VLESS TLS + Vision" ;;
        *) echo "$1" ;;
    esac
}

# 导入的 SS2022 落地节点不在 Bash 层重复校验/重编码 PSK。
# ss:// 解析后保留 password 原值，由 Xray / sing-box 自身配置校验负责协议合法性。

routing_choose_outbound() {
    local prompt="${1:-请选择出口}" nodes count idx choice i id name type
    routing_init_state || return 1
    nodes=$(jq -c '.chain_nodes' "$ROUTING_FILE")
    count=$(jq 'length' <<<"$nodes")
    echo "$prompt"
    echo "  1. DIRECT（当前 VPS 本身出口）"
    if warp_proxy_ready; then
        echo "  2. WARP（Cloudflare Local Proxy / $(warp_egress_label)）"
    else
        echo "  2. WARP（当前不可用，请先安装/连接）"
    fi
    i=0
    while [[ $i -lt $count ]]; do
        name=$(jq -r ".[$i].name" <<<"$nodes")
        type=$(jq -r ".[$i].type" <<<"$nodes")
        printf '  %d. %s [%s]\n' "$((i+3))" "$name" "$(chain_node_type_label "$type")"
        i=$((i+1))
    done
    read -rp "请选择: " choice
    case "$choice" in
        1) SELECTED_OUTBOUND="direct"; return 0 ;;
        2)
            if warp_proxy_ready; then SELECTED_OUTBOUND="warp"; return 0; fi
            echo -e "${RED}[错误] WARP 当前不可用。${PLAIN}"; return 1
            ;;
        *)
            [[ "$choice" =~ ^[0-9]+$ ]] || return 1
            idx=$((choice-3))
            [[ $idx -ge 0 && $idx -lt $count ]] || return 1
            id=$(jq -r ".[$idx].id" <<<"$nodes")
            SELECTED_OUTBOUND="chain:${id}"
            return 0
            ;;
    esac
}

routing_choose_ip_family() {
    local c default_choice=1 recommended="default" mode

    if [[ "${SELECTED_OUTBOUND:-}" == "warp" ]]; then
        mode=$(warp_effective_egress_family)
        case "$mode" in
            ipv4_only)
                SELECTED_IP_FAMILY="ipv4"
                echo -e "WARP 当前模式：${GREEN}仅 IPv4${PLAIN}；该规则已固定使用 IPv4。"
                return 0
                ;;
            ipv6_only)
                SELECTED_IP_FAMILY="ipv6"
                echo -e "WARP 当前模式：${GREEN}仅 IPv6${PLAIN}；该规则已固定使用 IPv6。"
                return 0
                ;;
            dual)
                recommended=$(warp_recommended_family)
                [[ "$recommended" == "ipv4" ]] && default_choice=2
                [[ "$recommended" == "ipv6" ]] && default_choice=3
                ;;
        esac
    fi

    echo "请选择 IP 地址族："
    echo "  1. 默认（不强制）"
    [[ "$recommended" == "ipv4" ]] && echo "  2. 仅 IPv4（WARP 补全推荐）" || echo "  2. 仅 IPv4"
    [[ "$recommended" == "ipv6" ]] && echo "  3. 仅 IPv6（WARP 补全推荐）" || echo "  3. 仅 IPv6"
    read -rp "请选择 [1-3，默认 ${default_choice}]: " c
    c=${c:-$default_choice}
    case "$c" in
        1) SELECTED_IP_FAMILY="default" ;;
        2) SELECTED_IP_FAMILY="ipv4" ;;
        3) SELECTED_IP_FAMILY="ipv6" ;;
        *) return 1 ;;
    esac
}

build_singbox_routing_candidate() {
    local output="$1" outbounds='[]' rules='[{"action":"sniff","timeout":"300ms"}]' bridge_inbounds='[]' nodes count i node type tag ref default_ref default_tag port
    local compiled_rules rule_count r rmatch family outbound domains suffix keywords ips part action global_family global_strategy
    [[ -f "$SINGBOX_CONF" && -x "$SINGBOX_BIN" ]] || return 2
    routing_init_state || return 1
    global_family=$(routing_global_ip_family)

    # Preserve a verified, explicitly enabled IPv6-first direct dial strategy.
    # This project currently pins sing-box 1.13.x, where direct.domain_strategy
    # is supported. Do not impose it on servers which never opted into it.
    # The existing sing-box config is already syntax-checked before being active.
    local existing_direct_strategy
    existing_direct_strategy=$(jq -r '(.outbounds // []) | map(select(.type=="direct" and .tag=="direct")) | first | .domain_strategy // ""' "$SINGBOX_CONF") || return 1
    if [[ "$existing_direct_strategy" == "prefer_ipv6" ]]; then
        outbounds=$(jq -nc '[{"type":"direct","tag":"direct","domain_strategy":"prefer_ipv6"}]')
    else
        outbounds=$(jq -nc '[{"type":"direct","tag":"direct"}]')
    fi
    port=$(warp_proxy_port)
    outbounds=$(jq -c --argjson p "$port" '. + [{"type":"socks","tag":"route-warp","server":"127.0.0.1","server_port":$p}]' <<<"$outbounds")

    nodes=$(jq -c '.chain_nodes' "$ROUTING_FILE")
    count=$(jq 'length' <<<"$nodes")
    i=0
    while [[ $i -lt $count ]]; do
        node=$(jq -c ".[$i]" <<<"$nodes")
        type=$(jq -r '.type' <<<"$node")
        tag="route-chain-$(jq -r '.id' <<<"$node")"
        case "$type" in
            ss2022|shadowsocks)
                if chain_node_needs_warp_underlay "$node"; then
                    outbounds=$(jq -c --arg tag "$tag" --arg server "$(jq -r '.server' <<<"$node")" --argjson port "$(jq -r '.port' <<<"$node")" --arg method "$(jq -r '.method' <<<"$node")" --arg pass "$(jq -r '.password' <<<"$node")" --arg ds "$(chain_node_singbox_resolve_strategy "$node")" '. + [({type:"shadowsocks",tag:$tag,server:$server,server_port:$port,method:$method,password:$pass,detour:"route-warp"} + (if $ds!="" then {domain_resolver:{server:"local-dns",strategy:$ds}} else {} end))]' <<<"$outbounds")
                else
                    outbounds=$(jq -c --arg tag "$tag" --arg server "$(jq -r '.server' <<<"$node")" --argjson port "$(jq -r '.port' <<<"$node")" --arg method "$(jq -r '.method' <<<"$node")" --arg pass "$(jq -r '.password' <<<"$node")" --arg ds "$(chain_node_singbox_resolve_strategy "$node")" '. + [({type:"shadowsocks",tag:$tag,server:$server,server_port:$port,method:$method,password:$pass} + (if $ds!="" then {domain_resolver:{server:"local-dns",strategy:$ds}} else {} end))]' <<<"$outbounds")
                fi
                if [[ "$type" == "shadowsocks" && "$(jq -r '.bridge_required // false' <<<"$node")" == "true" ]]; then
                    local bridge_port bridge_tag
                    bridge_port=$(jq -r '.bridge_port // 0' <<<"$node")
                    [[ "$bridge_port" =~ ^[0-9]+$ && "$bridge_port" -gt 0 ]] || {
                        echo -e "${RED}[错误] 标准 SS 节点缺少有效 bridge_port。${PLAIN}" >&2
                        return 1
                    }
                    bridge_tag="route-bridge-in-$(jq -r '.id' <<<"$node")"
                    bridge_inbounds=$(jq -c --arg tag "$bridge_tag" --argjson p "$bridge_port" '. + [{type:"socks",tag:$tag,listen:"127.0.0.1",listen_port:$p}]' <<<"$bridge_inbounds")
                    rules=$(jq -c --arg inbound "$bridge_tag" --arg out "$tag" '. + [{inbound:[$inbound],action:"route",outbound:$out}]' <<<"$rules")
                fi
                ;;
            vless_tls)
                outbounds=$(jq -c --arg tag "$tag" --argjson node "$node" --arg ds "$(chain_node_singbox_resolve_strategy "$node")" --argjson warp "$(chain_node_needs_warp_underlay "$node" && echo true || echo false)" '. + [({type:"vless",tag:$tag,server:$node.server,server_port:$node.port,uuid:$node.uuid,flow:($node.flow // ""),tls:{enabled:true,server_name:$node.sni,utls:{enabled:true,fingerprint:($node.fingerprint // "chrome")}}} + (if $warp then {detour:"route-warp"} else {} end) + (if $ds!="" then {domain_resolver:{server:"local-dns",strategy:$ds}} else {} end))]' <<<"$outbounds")
                ;;
            vless_reality)
                outbounds=$(jq -c --arg tag "$tag" --argjson node "$node" --arg ds "$(chain_node_singbox_resolve_strategy "$node")" --argjson warp "$(chain_node_needs_warp_underlay "$node" && echo true || echo false)" '. + [({type:"vless",tag:$tag,server:$node.server,server_port:$node.port,uuid:$node.uuid,flow:($node.flow // ""),tls:{enabled:true,server_name:$node.sni,utls:{enabled:true,fingerprint:($node.fingerprint // "chrome")},reality:{enabled:true,public_key:$node.public_key,short_id:($node.short_id // "")}}} + (if $warp then {detour:"route-warp"} else {} end) + (if $ds!="" then {domain_resolver:{server:"local-dns",strategy:$ds}} else {} end))]' <<<"$outbounds")
                ;;
            socks5)
                outbounds=$(jq -c --arg tag "$tag" --arg server "$(jq -r '.server' <<<"$node")" --argjson port "$(jq -r '.port' <<<"$node")" --arg user "$(jq -r '.username // ""' <<<"$node")" --arg pass "$(jq -r '.password // ""' <<<"$node")" '. + [({type:"socks",tag:$tag,server:$server,server_port:$port} + (if $user!="" then {username:$user,password:$pass} else {} end))]' <<<"$outbounds")
                ;;
            *)
                echo -e "${RED}[错误] 未知落地节点类型: ${type}${PLAIN}" >&2
                return 1
                ;;
        esac
        i=$((i+1))
    done

    compiled_rules=$(routing_compiled_rules_json) || return 1
    rule_count=$(jq 'length' <<<"$compiled_rules")
    i=0
    while [[ $i -lt $rule_count ]]; do
        r=$(jq -c ".[$i]" <<<"$compiled_rules")
        rmatch=$(routing_rule_match_json "$r")
        outbound=$(jq -r '.outbound' <<<"$r")
        family=$(routing_effective_family "$(jq -r '.ip_family // "default"' <<<"$r")" "$outbound")
        action=$(routing_tag_singbox "$outbound")
        domains=$(jq -c '.domain' <<<"$rmatch")
        suffix=$(jq -c '.domain_suffix' <<<"$rmatch")
        keywords=$(jq -c '.domain_keyword' <<<"$rmatch")
        ips=$(jq -c '.ip_cidr' <<<"$rmatch")

        for part in domain domain_suffix domain_keyword; do
            local arr
            arr=$(jq -c ".$part" <<<"$rmatch")
            [[ $(jq 'length' <<<"$arr") -gt 0 ]] || continue
            if [[ "$family" == "ipv4" || "$family" == "ipv6" ]]; then
                local strategy
                [[ "$family" == "ipv4" ]] && strategy="ipv4_only" || strategy="ipv6_only"
                rules=$(jq -c --arg key "$part" --argjson vals "$arr" --arg strategy "$strategy" '. + [({action:"resolve",strategy:$strategy} + {($key):$vals})]' <<<"$rules")
            fi
            rules=$(jq -c --arg key "$part" --argjson vals "$arr" --arg out "$action" '. + [({action:"route",outbound:$out} + {($key):$vals})]' <<<"$rules")
        done

        if [[ $(jq 'length' <<<"$ips") -gt 0 ]]; then
            if [[ "$family" == "ipv4" ]]; then
                ips=$(jq -c '[.[] | select(contains(":")|not)]' <<<"$ips")
            elif [[ "$family" == "ipv6" ]]; then
                ips=$(jq -c '[.[] | select(contains(":"))]' <<<"$ips")
            fi
            if [[ $(jq 'length' <<<"$ips") -gt 0 ]]; then
                rules=$(jq -c --argjson vals "$ips" --arg out "$action" '. + [{ip_cidr:$vals,action:"route",outbound:$out}]' <<<"$rules")
            fi
        fi
        i=$((i+1))
    done

    if [[ "$global_family" == "ipv4" || "$global_family" == "ipv6" ]]; then
        [[ "$global_family" == "ipv4" ]] && global_strategy="ipv4_only" || global_strategy="ipv6_only"
        rules=$(jq -c --arg strategy "$global_strategy" '. + [{action:"resolve",strategy:$strategy}]' <<<"$rules")
    fi

    default_ref=$(jq -r '.default_outbound' "$ROUTING_FILE")
    default_tag=$(routing_tag_singbox "$default_ref")
    jq --argjson outs "$outbounds" --argjson rules "$rules" --argjson bridges "$bridge_inbounds" --arg final "$default_tag" '
      .dns = (.dns // {}) |
      .dns.servers = ((.dns.servers // []) as $servers |
        if any($servers[]?; ((.tag // "") == "local-dns"))
        then ($servers | map(
          if (type == "object") and ((.type // "") == "local") and ((.tag // "") == "local-dns")
          then . + {prefer_go:true}
          else .
          end
        ))
        else $servers + [{type:"local",tag:"local-dns",prefer_go:true}]
        end) |
      .inbounds = (((.inbounds // []) | map(select(((.tag // "") | startswith("route-bridge-in-")) | not))) + $bridges) |
      .outbounds = $outs |
      .route = (.route // {}) |
      .route.rules = $rules |
      .route.final = $final |
      .route.default_domain_resolver = (.route.default_domain_resolver // "local-dns")
    ' "$SINGBOX_CONF" > "$output"
}

xray_outbound_for_node() {
    local node="$1" tag="$2" family="${3:-default}" type strategy="AsIs" server_strategy
    type=$(jq -r '.type' <<<"$node")
    server_strategy=$(chain_node_xray_server_strategy "$node")
    [[ "$family" == "ipv4" ]] && strategy="ForceIPv4"
    [[ "$family" == "ipv6" ]] && strategy="ForceIPv6"
    case "$type" in
        ss2022)
            if chain_node_needs_warp_underlay "$node"; then
                jq -nc --arg tag "$tag" --arg address "$(jq -r '.server' <<<"$node")" --argjson port "$(jq -r '.port' <<<"$node")" --arg method "$(jq -r '.method' <<<"$node")" --arg pass "$(jq -r '.password' <<<"$node")" --arg ts "$strategy" --arg ss "$server_strategy" '{protocol:"shadowsocks",tag:$tag,targetStrategy:$ts,settings:{address:$address,port:$port,method:$method,password:$pass},streamSettings:{sockopt:{dialerProxy:"route-warp",domainStrategy:$ss}}}'
            else
                jq -nc --arg tag "$tag" --arg address "$(jq -r '.server' <<<"$node")" --argjson port "$(jq -r '.port' <<<"$node")" --arg method "$(jq -r '.method' <<<"$node")" --arg pass "$(jq -r '.password' <<<"$node")" --arg ts "$strategy" --arg ss "$server_strategy" '{protocol:"shadowsocks",tag:$tag,targetStrategy:$ts,settings:{address:$address,port:$port,method:$method,password:$pass},streamSettings:{sockopt:{domainStrategy:$ss}}}'
            fi
            ;;
        shadowsocks)
            local method bridge_required bridge_port
            method=$(jq -r '.method' <<<"$node")
            bridge_required=$(jq -r '.bridge_required // false' <<<"$node")
            if [[ "$bridge_required" == "true" ]] || ! xray_supports_ss_method "$method"; then
                bridge_port=$(jq -r '.bridge_port // 0' <<<"$node")
                [[ "$bridge_port" =~ ^[0-9]+$ && "$bridge_port" -gt 0 ]] || return 1
                jq -nc --arg tag "$tag" --argjson port "$bridge_port" --arg ts "$strategy" '{protocol:"socks",tag:$tag,targetStrategy:$ts,settings:{address:"127.0.0.1",port:$port}}'
            else
                if chain_node_needs_warp_underlay "$node"; then
                    jq -nc --arg tag "$tag" --arg address "$(jq -r '.server' <<<"$node")" --argjson port "$(jq -r '.port' <<<"$node")" --arg method "$method" --arg pass "$(jq -r '.password' <<<"$node")" --arg ts "$strategy" --arg ss "$server_strategy" '{protocol:"shadowsocks",tag:$tag,targetStrategy:$ts,settings:{address:$address,port:$port,method:$method,password:$pass},streamSettings:{sockopt:{dialerProxy:"route-warp",domainStrategy:$ss}}}'
                else
                    jq -nc --arg tag "$tag" --arg address "$(jq -r '.server' <<<"$node")" --argjson port "$(jq -r '.port' <<<"$node")" --arg method "$method" --arg pass "$(jq -r '.password' <<<"$node")" --arg ts "$strategy" --arg ss "$server_strategy" '{protocol:"shadowsocks",tag:$tag,targetStrategy:$ts,settings:{address:$address,port:$port,method:$method,password:$pass},streamSettings:{sockopt:{domainStrategy:$ss}}}'
                fi
            fi
            ;;
        vless_tls)
            jq -nc --arg tag "$tag" --argjson node "$node" --arg ts "$strategy" --arg ss "$server_strategy" --argjson warp "$(chain_node_needs_warp_underlay "$node" && echo true || echo false)" '{protocol:"vless",tag:$tag,targetStrategy:$ts,settings:{vnext:[{address:$node.server,port:$node.port,users:[{id:$node.uuid,encryption:"none",flow:($node.flow // "")}]}]},streamSettings:{network:"tcp",security:"tls",tlsSettings:{serverName:$node.sni,allowInsecure:false,fingerprint:($node.fingerprint // "chrome")},sockopt:({domainStrategy:$ss} + (if $warp then {dialerProxy:"route-warp"} else {} end))}}'
            ;;
        vless_reality)
            jq -nc --arg tag "$tag" --argjson node "$node" --arg ts "$strategy" --arg ss "$server_strategy" --argjson warp "$(chain_node_needs_warp_underlay "$node" && echo true || echo false)" ' {protocol:"vless",tag:$tag,targetStrategy:$ts,settings:{vnext:[{address:$node.server,port:$node.port,users:[{id:$node.uuid,encryption:"none",flow:($node.flow // "")}]}]},streamSettings:{network:"tcp",security:"reality",realitySettings:{serverName:$node.sni,publicKey:$node.public_key,shortId:($node.short_id // ""),fingerprint:($node.fingerprint // "chrome"),spiderX:($node.spider_x // "/")},sockopt:({domainStrategy:$ss} + (if $warp then {dialerProxy:"route-warp"} else {} end))}}'
            ;;
        socks5)
            jq -nc --arg tag "$tag" --arg address "$(jq -r '.server' <<<"$node")" --argjson port "$(jq -r '.port' <<<"$node")" --arg user "$(jq -r '.username // ""' <<<"$node")" --arg pass "$(jq -r '.password // ""' <<<"$node")" --arg ts "$strategy" '{protocol:"socks",tag:$tag,targetStrategy:$ts,settings:({address:$address,port:$port} + (if $user!="" then {user:$user,pass:$pass} else {} end))}'
            ;;
        *)
            return 1
            ;;
    esac
}

xray_direct_outbound() {
    local tag="$1" family="${2:-default}" ds="AsIs"
    [[ "$family" == "ipv4" ]] && ds="UseIPv4"
    [[ "$family" == "ipv6" ]] && ds="UseIPv6"
    jq -nc --arg tag "$tag" --arg ds "$ds" '{protocol:"freedom",tag:$tag,settings:{domainStrategy:$ds}}'
}

xray_warp_outbound() {
    local tag="$1" family="${2:-default}" ts="AsIs" port
    [[ "$family" == "ipv4" ]] && ts="ForceIPv4"
    [[ "$family" == "ipv6" ]] && ts="ForceIPv6"
    port=$(warp_proxy_port)
    jq -nc --arg tag "$tag" --argjson port "$port" --arg ts "$ts" '{protocol:"socks",tag:$tag,targetStrategy:$ts,settings:{address:"127.0.0.1",port:$port}}'
}

# VLESS 部署完成后，如果已有标准 SS 节点需要 Bridge，则确保 sing-box 依赖存在。
ensure_existing_bridges_for_vless() {
    routing_init_state || return 1
    routing_has_bridge_nodes || return 0
    [[ -x "$SINGBOX_BIN" && -f "$SINGBOX_CONF" ]] && return 0
    ensure_singbox_for_ss_bridge
}

build_xray_routing_candidate() {
    local output="$1" outbounds='[]' rules='[]' nodes count i node ref family base match
    local compiled_rules rule_count r rmatch domains suffix keywords ips xdomains tag part arr default_ref default_tag global_family default_family
    [[ -f "$XRAY_CONF" && -x "$XRAY_BIN" ]] || return 2
    routing_init_state || return 1
    global_family=$(routing_global_ip_family)

    outbounds=$(jq -nc --argjson a "$(xray_direct_outbound route-direct default)" --argjson b "$(xray_direct_outbound route-direct-v4 ipv4)" --argjson c "$(xray_direct_outbound route-direct-v6 ipv6)" --argjson d "$(xray_warp_outbound route-warp default)" --argjson e "$(xray_warp_outbound route-warp-v4 ipv4)" --argjson f "$(xray_warp_outbound route-warp-v6 ipv6)" '[$a,$b,$c,$d,$e,$f]')

    nodes=$(jq -c '.chain_nodes' "$ROUTING_FILE")
    count=$(jq 'length' <<<"$nodes")
    i=0
    while [[ $i -lt $count ]]; do
        node=$(jq -c ".[$i]" <<<"$nodes")
        local nid b o4 o6
        nid=$(jq -r '.id' <<<"$node")
        b=$(xray_outbound_for_node "$node" "route-chain-${nid}" default)
        o4=$(xray_outbound_for_node "$node" "route-chain-${nid}-v4" ipv4)
        o6=$(xray_outbound_for_node "$node" "route-chain-${nid}-v6" ipv6)
        outbounds=$(jq -c --argjson a "$b" --argjson b "$o4" --argjson c "$o6" '. + [$a,$b,$c]' <<<"$outbounds")
        i=$((i+1))
    done

    compiled_rules=$(routing_compiled_rules_json) || return 1
    rule_count=$(jq 'length' <<<"$compiled_rules")
    i=0
    while [[ $i -lt $rule_count ]]; do
        r=$(jq -c ".[$i]" <<<"$compiled_rules")
        rmatch=$(routing_rule_match_json "$r")
        ref=$(jq -r '.outbound' <<<"$r")
        family=$(routing_effective_family "$(jq -r '.ip_family // "default"' <<<"$r")" "$ref")
        tag=$(routing_tag_xray "$ref" "$family")
        xdomains='[]'
        domains=$(jq -c '.domain' <<<"$rmatch")
        suffix=$(jq -c '.domain_suffix' <<<"$rmatch")
        keywords=$(jq -c '.domain_keyword' <<<"$rmatch")
        xdomains=$(jq -c --argjson a "$domains" --argjson b "$suffix" --argjson c "$keywords" '$a|map("full:"+.) + ($b|map("domain:"+.)) + ($c|map("keyword:"+.))' <<<"{}")
        if [[ $(jq 'length' <<<"$xdomains") -gt 0 ]]; then
            rules=$(jq -c --argjson d "$xdomains" --arg tag "$tag" '. + [{type:"field",domain:$d,outboundTag:$tag}]' <<<"$rules")
        fi
        ips=$(jq -c '.ip_cidr' <<<"$rmatch")
        if [[ "$family" == "ipv4" ]]; then ips=$(jq -c '[.[]|select(contains(":")|not)]' <<<"$ips"); fi
        if [[ "$family" == "ipv6" ]]; then ips=$(jq -c '[.[]|select(contains(":"))]' <<<"$ips"); fi
        if [[ $(jq 'length' <<<"$ips") -gt 0 ]]; then
            rules=$(jq -c --argjson ip "$ips" --arg tag "$tag" '. + [{type:"field",ip:$ip,outboundTag:$tag}]' <<<"$rules")
        fi
        i=$((i+1))
    done

    default_ref=$(jq -r '.default_outbound' "$ROUTING_FILE")
    default_family=$(routing_effective_family "$global_family" "$default_ref")
    default_tag=$(routing_tag_xray "$default_ref" "$default_family")
    rules=$(jq -c --arg tag "$default_tag" '. + [{type:"field",network:"tcp,udp",outboundTag:$tag}]' <<<"$rules")

    jq --argjson outs "$outbounds" --argjson rules "$rules" '
      .inbounds = ((.inbounds // []) | map(
        if .tag == "vless-reality-in" then
          .sniffing = {enabled:true,destOverride:["http","tls","quic"],routeOnly:true}
        else . end
      )) |
      .outbounds = $outs |
      .routing = {domainStrategy:"AsIs",rules:$rules}
    ' "$XRAY_CONF" > "$output"
}

apply_routing_config() {
    routing_init_state || return 1
    local sb_tmp="" xr_tmp="" sb_backup="" xr_backup="" sb_active=0 xr_active=0 failed=0

    if [[ -f "$SINGBOX_CONF" && -x "$SINGBOX_BIN" ]]; then
        sb_tmp=$(mktemp "/etc/sing-box/.ss2022-routing.json.XXXXXX") || return 1
        build_singbox_routing_candidate "$sb_tmp" || { rm -f "$sb_tmp"; return 1; }
        echo -e "${YELLOW}>> 校验 sing-box 分流配置...${PLAIN}"
        if ! "$SINGBOX_BIN" check -c "$sb_tmp"; then
            echo -e "${RED}[错误] sing-box 分流配置校验失败，未应用任何修改。${PLAIN}"
            rm -f "$sb_tmp"
            return 1
        fi
        sb_active=1
    fi

    if [[ -f "$XRAY_CONF" && -x "$XRAY_BIN" ]]; then
        xr_tmp=$(mktemp "/etc/ss2022-xray/config.routing.json.XXXXXX") || { rm -f "$sb_tmp"; return 1; }
        build_xray_routing_candidate "$xr_tmp" || { rm -f "$sb_tmp" "$xr_tmp"; return 1; }
        chown root:"$XRAY_GROUP" "$xr_tmp" 2>/dev/null || true
        chmod 640 "$xr_tmp"
        echo -e "${YELLOW}>> 校验 Xray 分流配置...${PLAIN}"
        if ! "$XRAY_BIN" run -test -format json -config "$xr_tmp"; then
            echo -e "${RED}[错误] Xray 分流配置校验失败，未应用任何修改。${PLAIN}"
            rm -f "$sb_tmp" "$xr_tmp"
            return 1
        fi
        xr_active=1
    fi

    if [[ $sb_active -eq 0 && $xr_active -eq 0 ]]; then
        echo -e "${YELLOW}[提示] 当前尚未部署 SS2022/ShadowTLS/VLESS；分流状态已保存，部署节点后会自动生效。${PLAIN}"
        return 0
    fi

    if [[ $sb_active -eq 1 ]]; then
        sb_backup=$(mktemp "/etc/sing-box/.ss2022-routing-rollback.json.XXXXXX") || { rm -f "$sb_tmp" "$xr_tmp"; return 1; }
        cp -a "$SINGBOX_CONF" "$sb_backup" || return 1
    fi
    if [[ $xr_active -eq 1 ]]; then
        xr_backup=$(mktemp "/etc/ss2022-xray/config.routing.rollback.json.XXXXXX") || { rm -f "$sb_tmp" "$xr_tmp" "$sb_backup"; return 1; }
        cp -a "$XRAY_CONF" "$xr_backup" || return 1
    fi

    if [[ $sb_active -eq 1 ]]; then
        mv -f "$sb_tmp" "$SINGBOX_CONF" || failed=1
        chown root:"$SINGBOX_GROUP" "$SINGBOX_CONF" 2>/dev/null || true
        chmod 640 "$SINGBOX_CONF"
    fi
    if [[ $failed -eq 0 && $xr_active -eq 1 ]]; then
        mv -f "$xr_tmp" "$XRAY_CONF" || failed=1
        chown root:"$XRAY_GROUP" "$XRAY_CONF" 2>/dev/null || true
        chmod 640 "$XRAY_CONF"
    fi

    if [[ $failed -eq 0 && $sb_active -eq 1 ]] && ! service_restart sing-box; then failed=1; fi
    if [[ $failed -eq 0 && $xr_active -eq 1 ]] && ! service_restart "$XRAY_SERVICE_NAME"; then failed=1; fi

    if [[ $failed -ne 0 ]]; then
        echo -e "${RED}[错误] 分流配置应用失败，正在回滚 sing-box / Xray...${PLAIN}"
        if [[ $sb_active -eq 1 && -f "$sb_backup" ]]; then mv -f "$sb_backup" "$SINGBOX_CONF"; chown root:"$SINGBOX_GROUP" "$SINGBOX_CONF" 2>/dev/null || true; chmod 640 "$SINGBOX_CONF"; service_restart sing-box >/dev/null 2>&1 || true; fi
        if [[ $xr_active -eq 1 && -f "$xr_backup" ]]; then mv -f "$xr_backup" "$XRAY_CONF"; chown root:"$XRAY_GROUP" "$XRAY_CONF" 2>/dev/null || true; chmod 640 "$XRAY_CONF"; service_restart "$XRAY_SERVICE_NAME" >/dev/null 2>&1 || true; fi
        rm -f "$sb_tmp" "$xr_tmp" "$sb_backup" "$xr_backup"
        return 1
    fi

    rm -f "$sb_backup" "$xr_backup"
    echo -e "${GREEN}✔ 分流配置已通过双核心校验并安全应用。${PLAIN}"
}

warp_package_is_project_managed() {
    [[ -f "$WARP_MANAGED_MARKER" ]]
}

warp_repo_is_project_managed() {
    [[ -f "$WARP_REPO_MANAGED_MARKER" ]] && return 0
    # v1 legacy marker represented both the package and the repository assets.
    [[ -f "$WARP_MANAGED_MARKER" && ! -f "$WARP_OWNERSHIP_V2_MARKER" ]] && return 0
    return 1
}

warp_remove_managed_install_assets() {
    local package_managed=0 repo_managed=0
    warp_package_is_project_managed && package_managed=1 || true
    warp_repo_is_project_managed && repo_managed=1 || true

    if [[ $package_managed -eq 1 && "$PLATFORM_PKG" == "apt" ]]; then
        pkg_remove cloudflare-warp >/dev/null 2>&1 || true
    fi
    if [[ $repo_managed -eq 1 && "$PLATFORM_PKG" == "apt" ]]; then
        rm -f "$WARP_APT_SOURCE" "$WARP_APT_KEYRING"
    fi
    rm -f "$WARP_MANAGED_MARKER" "$WARP_REPO_MANAGED_MARKER" "$WARP_OWNERSHIP_V2_MARKER"
}

warp_install_client() {
    local codename port
    routing_init_state || return 1
    port=$(warp_proxy_port)

    echo -e "${CYAN}══════════════ WARP 双栈补全检测 ══════════════${PLAIN}"
    warp_show_direct_profile
    echo ""
    if [[ "$WARP_PROFILE" == "unknown" ]]; then
        echo -e "${RED}[错误] IPv4 / IPv6 原生公网连接均未检测成功，暂不安装 WARP。${PLAIN}"
        return 1
    fi
    echo -e "${YELLOW}[说明] Cloudflare Local Proxy 本身可能同时具备 IPv4/IPv6 能力；本脚本会在路由层严格限制为你选择的出口地址族。${PLAIN}"
    echo ""
    warp_choose_egress_family || { echo "已取消。"; return 0; }
    echo ""

    # 让 IPv6-only VPS 也能通过 APT 正常安装 Cloudflare 官方客户端。
    if [[ "$WARP_DIRECT_IPV4" == false && "$WARP_DIRECT_IPV6" == true ]]; then
        prepare_ipv6_env no || return 1
    else
        prepare_ipv4_env no || return 1
    fi

    if ! command -v warp-cli >/dev/null 2>&1; then
        echo -e "${YELLOW}>> 安装 Cloudflare 官方 WARP Linux 客户端...${PLAIN}"
        apt-get install -y curl ca-certificates gnupg lsb-release || return 1

        if [[ -e "$WARP_APT_SOURCE" || -e "$WARP_APT_KEYRING" ]]; then
            if [[ ! -f "$WARP_APT_SOURCE" || ! -f "$WARP_APT_KEYRING" ]] ||
               ! grep -Fq 'https://pkg.cloudflareclient.com/' "$WARP_APT_SOURCE" ||
               ! grep -Fq 'signed-by=/usr/share/keyrings/cloudflare-warp-archive-keyring.gpg' "$WARP_APT_SOURCE"; then
                echo -e "${RED}[错误] 检测到服务器已有不完整或非标准 Cloudflare APT 仓库配置。${PLAIN}"
                echo -e "${YELLOW}为避免覆盖外部软件源，脚本不会修改现有 source/keyring；请先自行检查后重试。${PLAIN}"
                return 1
            fi
            echo -e "${YELLOW}[提示] 检测到服务器已有 Cloudflare 官方 APT 仓库，当前仅复用，不接管其 ownership。${PLAIN}"
        else
            touch "$WARP_OWNERSHIP_V2_MARKER" "$WARP_REPO_MANAGED_MARKER" || return 1
            chmod 600 "$WARP_OWNERSHIP_V2_MARKER" "$WARP_REPO_MANAGED_MARKER"
            curl -fsSL https://pkg.cloudflareclient.com/pubkey.gpg | gpg --yes --dearmor --output "$WARP_APT_KEYRING" || return 1
            codename=$(. /etc/os-release 2>/dev/null; echo "${VERSION_CODENAME:-}")
            [[ -n "$codename" ]] || codename=$(lsb_release -cs 2>/dev/null || true)
            [[ -n "$codename" ]] || { echo -e "${RED}[错误] 无法识别 Debian/Ubuntu 发行版代号。${PLAIN}"; return 1; }
            echo "deb [signed-by=${WARP_APT_KEYRING}] https://pkg.cloudflareclient.com/ ${codename} main" > "$WARP_APT_SOURCE"
        fi

        apt-get update -y || return 1
        touch "$WARP_OWNERSHIP_V2_MARKER" "$WARP_MANAGED_MARKER" || return 1
        chmod 600 "$WARP_OWNERSHIP_V2_MARKER" "$WARP_MANAGED_MARKER"
        apt-get install -y cloudflare-warp || return 1
    fi

    systemctl enable --now warp-svc >/dev/null 2>&1 || true
    sleep 1
    if ! warp-cli --accept-tos registration show >/dev/null 2>&1; then
        echo -e "${YELLOW}>> 注册 WARP Consumer 客户端...${PLAIN}"
        warp-cli --accept-tos registration new || return 1
    fi
    warp-cli --accept-tos tunnel protocol set MASQUE >/dev/null 2>&1 || true
    warp-cli --accept-tos mode proxy || return 1
    warp-cli --accept-tos proxy port "$port" || return 1
    warp-cli --accept-tos connect || return 1
    local n=0
    while [[ $n -lt 15 ]]; do
        if warp_proxy_ready; then
            warp_save_detected_profile || true
            if ! warp_save_egress_family "$WARP_SELECTED_EGRESS"; then
                echo -e "${RED}[错误] WARP 已连接，但出口模式保存失败。${PLAIN}"
                return 1
            fi
            echo -e "${GREEN}✔ WARP Local Proxy 已连接：127.0.0.1:${port}${PLAIN}"
            echo -e "${GREEN}✔ 已启用 WARP 出口：$(warp_egress_label)${PLAIN}"
            warp_test_exit
            return 0
        fi
        sleep 1; n=$((n+1))
    done
    echo -e "${RED}[错误] WARP 已配置，但 15 秒内未进入 Connected 状态。${PLAIN}"
    warp-cli --accept-tos status 2>/dev/null || true
    return 1
}

warp_show_status() {
    local port mode
    port=$(warp_proxy_port)
    mode=$(warp_effective_egress_family)
    echo -e "${CYAN}════════════════ WARP 状态 ════════════════${PLAIN}"
    warp_show_direct_profile
    echo ""
    if ! command -v warp-cli >/dev/null 2>&1; then
        echo "Cloudflare WARP：未安装"
        return
    fi
    warp-cli --accept-tos status 2>/dev/null || true
    echo ""
    warp-cli --accept-tos settings 2>/dev/null | grep -Ei 'mode|proxy|protocol' || true
    echo ""
    echo "Local Proxy: 127.0.0.1:${port}"
    echo "脚本出口模式: $(warp_egress_label "$mode")"
    if warp_proxy_ready; then
        echo -e "状态: ${GREEN}可用${PLAIN}"
        local v4="" v6=""
        case "$mode" in
            ipv6_only)
                v6=$(warp_test_family ipv6 2>/dev/null || true)
                echo -e "WARP IPv4: ${YELLOW}未启用（IPv4 保持 DIRECT）${PLAIN}"
                [[ -n "$v6" ]] && echo -e "WARP IPv6: ${GREEN}${v6}${PLAIN}" || echo -e "WARP IPv6: ${RED}测试失败${PLAIN}"
                ;;
            ipv4_only)
                v4=$(warp_test_family ipv4 2>/dev/null || true)
                [[ -n "$v4" ]] && echo -e "WARP IPv4: ${GREEN}${v4}${PLAIN}" || echo -e "WARP IPv4: ${RED}测试失败${PLAIN}"
                echo -e "WARP IPv6: ${YELLOW}未启用（IPv6 保持 DIRECT）${PLAIN}"
                ;;
            *)
                v4=$(warp_test_family ipv4 2>/dev/null || true)
                v6=$(warp_test_family ipv6 2>/dev/null || true)
                [[ -n "$v4" ]] && echo -e "WARP IPv4: ${GREEN}${v4}${PLAIN}" || echo -e "WARP IPv4: ${YELLOW}不可用${PLAIN}"
                [[ -n "$v6" ]] && echo -e "WARP IPv6: ${GREEN}${v6}${PLAIN}" || echo -e "WARP IPv6: ${YELLOW}不可用${PLAIN}"
                ;;
        esac
    else
        echo -e "状态: ${YELLOW}未就绪${PLAIN}"
    fi
}

warp_test_exit() {
    local v4="" v6="" mode
    warp_proxy_ready || { echo -e "${RED}[错误] WARP Local Proxy 当前不可用。${PLAIN}"; return 1; }
    mode=$(warp_effective_egress_family)
    case "$mode" in
        ipv6_only)
            echo -e "${YELLOW}>> 测试 WARP IPv6 出口（IPv4 不使用 WARP）...${PLAIN}"
            v6=$(warp_test_family ipv6 2>/dev/null || true)
            [[ -n "$v6" ]] || { echo -e "${RED}[错误] WARP IPv6 测试失败。${PLAIN}"; return 1; }
            echo -e "${GREEN}✔ WARP IPv6: ${v6}${PLAIN}"
            echo "  IPv4 保持 VPS DIRECT，不经过 WARP。"
            ;;
        ipv4_only)
            echo -e "${YELLOW}>> 测试 WARP IPv4 出口（IPv6 不使用 WARP）...${PLAIN}"
            v4=$(warp_test_family ipv4 2>/dev/null || true)
            [[ -n "$v4" ]] || { echo -e "${RED}[错误] WARP IPv4 测试失败。${PLAIN}"; return 1; }
            echo -e "${GREEN}✔ WARP IPv4: ${v4}${PLAIN}"
            echo "  IPv6 保持 VPS DIRECT，不经过 WARP。"
            ;;
        *)
            echo -e "${YELLOW}>> 分别测试 WARP IPv4 / IPv6 出口...${PLAIN}"
            v4=$(warp_test_family ipv4 2>/dev/null || true)
            v6=$(warp_test_family ipv6 2>/dev/null || true)
            [[ -n "$v4" ]] && echo -e "${GREEN}✔ WARP IPv4: ${v4}${PLAIN}" || echo -e "${YELLOW}○ WARP IPv4: 不可用${PLAIN}"
            [[ -n "$v6" ]] && echo -e "${GREEN}✔ WARP IPv6: ${v6}${PLAIN}" || echo -e "${YELLOW}○ WARP IPv6: 不可用${PLAIN}"
            [[ -n "$v4" || -n "$v6" ]] || return 1
            ;;
    esac
}

warp_reregister() {
    command -v warp-cli >/dev/null 2>&1 || { echo -e "${YELLOW}WARP 未安装。${PLAIN}"; return 1; }
    warp-cli --accept-tos disconnect >/dev/null 2>&1 || true
    warp-cli --accept-tos registration delete >/dev/null 2>&1 || true
    warp-cli --accept-tos registration new || return 1
    warp-cli --accept-tos tunnel protocol set MASQUE >/dev/null 2>&1 || true
    warp-cli --accept-tos mode proxy || return 1
    warp-cli --accept-tos proxy port "$(warp_proxy_port)" || return 1
    warp-cli --accept-tos connect || return 1
    sleep 2
    warp_test_exit
}

warp_uninstall_client() {
    local package_managed=0 repo_managed=0
    if warp_is_referenced; then
        echo -e "${RED}[错误] 当前默认出口或分流规则仍引用 WARP。请先修改这些规则再卸载。${PLAIN}"
        return 1
    fi

    warp_package_is_project_managed && package_managed=1 || true
    warp_repo_is_project_managed && repo_managed=1 || true

    if command -v warp-cli >/dev/null 2>&1; then
        warp-cli --accept-tos disconnect >/dev/null 2>&1 || true
        [[ $package_managed -eq 1 ]] && warp-cli --accept-tos registration delete >/dev/null 2>&1 || true
    elif [[ $package_managed -eq 0 && $repo_managed -eq 0 ]]; then
        echo -e "${YELLOW}WARP 未安装。${PLAIN}"
        return 0
    fi

    if [[ $package_managed -eq 1 || $repo_managed -eq 1 ]]; then
        warp_remove_managed_install_assets
        echo -e "${GREEN}✔ 已清理由 ss2022.sh 管理的 Cloudflare WARP 资产；外部 APT 仓库配置保持不变。${PLAIN}"
    else
        echo -e "${YELLOW}[提示] WARP 不是由本脚本安装，仅执行断开，不删除软件包或软件源。${PLAIN}"
    fi
}

warp_management() {
    if platform_is_alpine; then
        platform_feature_unavailable "Cloudflare WARP 官方客户端"
        pause
        return
    fi
    while true; do
        clear
        warp_show_status
        echo ""
        echo "  1. 安装 / 配置 WARP 出口模式（Local Proxy）"
        echo "  2. 测试当前 WARP 出口"
        echo "  3. 重新检测 VPS 原生 IPv4 / IPv6"
        echo "  4. 重连 WARP"
        echo "  5. 重新注册 WARP"
        echo "  6. 卸载 WARP"
        echo "  0. 返回"
        read -rp "请选择 [0-7]: " c
        case "$c" in
            1) warp_install_client; pause ;;
            2) warp_test_exit; pause ;;
            3) warp_save_detected_profile; echo ""; warp_show_direct_profile; pause ;;
            4) if command -v warp-cli >/dev/null; then warp-cli --accept-tos disconnect >/dev/null 2>&1 || true; warp-cli --accept-tos connect; sleep 2; warp_test_exit; else echo "WARP 未安装。"; fi; pause ;;
            5) warp_reregister; pause ;;
            6) warp_uninstall_client; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

chain_add_shadowsocks() {
    local name mode uri server port method pass id node tmp bridge_required=false bridge_port=0 ss_kind="standard"
    read -rp "节点名称（例如 US-SS）: " name
    [[ -n "$name" ]] || return 1
    if routing_node_name_exists "$name"; then
        echo -e "${RED}[错误] 落地节点名称 ${name} 已存在，请使用唯一名称。${PLAIN}"
        return 1
    fi

    echo "  1. 粘贴 ss:// URI（自动识别 SS2022 / 标准 Shadowsocks）"
    echo "  2. 手动输入"
    read -rp "请选择 [1-2，默认 1]: " mode
    mode=${mode:-1}

    if [[ "$mode" == "1" ]]; then
        read -rp "请粘贴 Shadowsocks ss:// URI: " uri
        if ! parse_ss_uri "$uri"; then
            echo -e "${RED}[错误] 无法解析该 ss:// URI。${PLAIN}"
            return 1
        fi
        if [[ "${CHAIN_SS_QUERY:-}" == *"plugin="* ]]; then
            echo -e "${RED}[错误] 当前 Shadowsocks 落地暂不支持 SIP003 插件（如 v2ray-plugin / obfs）。${PLAIN}"
            return 1
        fi
        server="$CHAIN_SERVER"
        port="$CHAIN_PORT"
        method="$CHAIN_METHOD"
        pass="$CHAIN_PASSWORD"
    else
        read -rp "服务器地址/域名: " server
        read -rp "端口: " port
        validate_port_number "$port" || { echo -e "${RED}[错误] 端口无效。${PLAIN}"; return 1; }
        echo "请选择 Shadowsocks 加密算法："
        echo ""
        echo "【SS2022】"
        echo "  1. 2022-blake3-aes-128-gcm"
        echo "  2. 2022-blake3-aes-256-gcm"
        echo "  3. 2022-blake3-chacha20-poly1305"
        echo ""
        echo "【标准 AEAD】"
        echo "  4. aes-128-gcm"
        echo "  5. aes-192-gcm"
        echo "  6. aes-256-gcm"
        echo "  7. chacha20-ietf-poly1305"
        echo "  8. xchacha20-ietf-poly1305"
        echo ""
        echo "【兼容旧算法】"
        echo "  9. aes-128-ctr"
        echo " 10. aes-192-ctr"
        echo " 11. aes-256-ctr"
        echo " 12. aes-128-cfb"
        echo " 13. aes-192-cfb"
        echo " 14. aes-256-cfb"
        echo " 15. rc4-md5"
        echo " 16. chacha20-ietf"
        echo " 17. xchacha20"
        read -rp "请选择 [1-17]: " mode
        case "$mode" in
            1) method="2022-blake3-aes-128-gcm" ;;
            2) method="2022-blake3-aes-256-gcm" ;;
            3) method="2022-blake3-chacha20-poly1305" ;;
            4) method="aes-128-gcm" ;;
            5) method="aes-192-gcm" ;;
            6) method="aes-256-gcm" ;;
            7) method="chacha20-ietf-poly1305" ;;
            8) method="xchacha20-ietf-poly1305" ;;
            9) method="aes-128-ctr" ;;
            10) method="aes-192-ctr" ;;
            11) method="aes-256-ctr" ;;
            12) method="aes-128-cfb" ;;
            13) method="aes-192-cfb" ;;
            14) method="aes-256-cfb" ;;
            15) method="rc4-md5" ;;
            16) method="chacha20-ietf" ;;
            17) method="xchacha20" ;;
            *) return 1 ;;
        esac
        read -rsp "Shadowsocks 密码 / Key: " pass
        echo ""
    fi

    method=$(normalize_standard_ss_method "$method")
    [[ "$method" == 2022-blake3-* ]] && ss_kind="ss2022"

    echo ""
    echo "检测到 Shadowsocks 节点："
    echo "服务器 : ${server}"
    echo "端口   : ${port}"
    echo "算法   : ${method}"
    echo "类型   : $([[ "$ss_kind" == "ss2022" ]] && echo 'SS2022' || echo '标准 Shadowsocks')"
    echo "密码   : $([[ -n "$pass" ]] && echo '已解析' || echo '解析失败')"

    if [[ "$ss_kind" == "ss2022" ]]; then
        if [[ -z "$pass" ]]; then
            echo -e "${RED}[错误] ss:// URI 密码解析失败或密码为空。${PLAIN}"
            return 1
        fi
        if ! xray_supports_ss_method "$method"; then
            echo -e "${RED}[错误] 当前 Xray 不支持该 SS2022 算法: ${method}${PLAIN}"
            return 1
        fi
        echo -e "${GREEN}✔ 已识别 SS2022；保留节点原始 password，由协议核心执行合法性校验。${PLAIN}"
        id="n$(date +%s)${RANDOM}"
        node=$(jq -nc --arg id "$id" --arg name "$name" --arg server "$server" --argjson port "$port" --arg method "$method" --arg pass "$pass" \
            '{id:$id,name:$name,type:"ss2022",server:$server,port:$port,method:$method,password:$pass}')
        tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
        jq --argjson n "$node" '.chain_nodes += [$n]' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
        routing_commit_state_candidate "$tmp" || return 1
        echo -e "${GREEN}✔ Shadowsocks 落地节点 ${name} 已添加（SS2022）。${PLAIN}"
        if xray_vless_exists; then
            echo -e "${GREEN}  VLESS/Xray: Xray 原生直连${PLAIN}"
        fi
        return 0
    fi

    if ! singbox_supports_standard_ss_method "$method"; then
        echo -e "${RED}[错误] 当前 sing-box 不支持该标准 Shadowsocks 算法: ${method}${PLAIN}"
        return 1
    fi
    if [[ -z "$pass" ]]; then
        echo -e "${RED}[错误] ss:// URI 密码解析失败或密码为空。${PLAIN}"
        return 1
    fi

    if standard_ss_method_is_legacy "$method"; then
        echo -e "${YELLOW}[提示] ${method} 属于兼容旧算法；可用于既有节点，新部署建议优先使用 AEAD/SS2022。${PLAIN}"
    fi
    if [[ ${#pass} -lt 16 ]]; then
        echo -e "${YELLOW}[提示] 当前密码少于 16 个字符；节点仍可使用，但建议落地端设置更强密码。${PLAIN}"
    fi

    # Xray 不原生支持的标准 SS 算法，通过 sing-box 本地 SOCKS Bridge 兼容。
    if ! xray_supports_ss_method "$method"; then
        bridge_required=true
        bridge_port=$(allocate_ss_bridge_port) || {
            echo -e "${RED}[错误] 无法分配本地 SS Bridge 端口。${PLAIN}"
            return 1
        }
        echo -e "${YELLOW}[提示] Xray 不原生支持 ${method}；VLESS 路径将自动使用 sing-box 本地 Bridge（127.0.0.1:${bridge_port}）。${PLAIN}"
        if xray_vless_exists && [[ ! -x "$SINGBOX_BIN" || ! -f "$SINGBOX_CONF" ]]; then
            ensure_singbox_for_ss_bridge || return 1
        fi
    fi

    id="n$(date +%s)${RANDOM}"
    node=$(jq -nc --arg id "$id" --arg name "$name" --arg server "$server" --argjson port "$port" --arg method "$method" --arg pass "$pass" --argjson bridge "$bridge_required" --argjson bport "$bridge_port" \
        '{id:$id,name:$name,type:"shadowsocks",server:$server,port:$port,method:$method,password:$pass,bridge_required:$bridge,bridge_port:(if $bridge then $bport else null end)}')
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    jq --argjson n "$node" '.chain_nodes += [$n]' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    routing_commit_state_candidate "$tmp" || return 1
    echo -e "${GREEN}✔ Shadowsocks 落地节点 ${name} 已添加（标准 Shadowsocks）。${PLAIN}"
    if [[ "$bridge_required" == "true" ]]; then
        echo -e "${GREEN}  VLESS/Xray: 本地 sing-box Bridge${PLAIN}"
    else
        echo -e "${GREEN}  VLESS/Xray: Xray 原生直连${PLAIN}"
    fi
}
chain_add_vless_reality() {
    local name uri authority params uuid host port sni pbk sid fp flow spx id node tmp query key val
    read -rp "节点名称（例如 HK-VLESS）: " name
    [[ -n "$name" ]] || return 1
    routing_node_name_exists "$name" && { echo "[错误] 节点名称已存在"; return 1; }
    read -rp "粘贴 VLESS TLS / Reality 的 vless:// 链接: " uri
    [[ "$uri" == vless://* ]] || { echo "[错误] 不是 vless:// 链接"; return 1; }
    uri=${uri#vless://}
    uri=${uri%%#*}
    authority=${uri%%\?*}
    [[ "$authority" != "$uri" && "$authority" == *@* ]] || { echo "[错误] 缺少 VLESS 参数"; return 1; }
    uuid=${authority%@*}
    host=${authority#*@}
    if [[ "$host" == \[*\]:* ]]; then
        port=${host##*:}
        host=${host#\[}; host=${host%%\]*}
    else
        port=${host##*:}
        host=${host%:*}
    fi
    [[ "$uuid" =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ && -n "$host" ]] || { echo "[错误] UUID/服务器地址无效"; return 1; }
    validate_port_number "$port" || return 1
    params=${uri#*\?}
    local security="" transport="tcp" encryption="none"
    sni="" pbk="" sid="" fp="chrome" flow="" spx="/"
    local -a parts
    IFS='&' read -ra parts <<<"$params"
    for query in "${parts[@]}"; do
        key=${query%%=*}; val=${query#*=}
        val=$(url_decode_simple "$val")
        case "$key" in
            security) security="$val" ;;
            type) transport="$val" ;;
            encryption) encryption="$val" ;;
            sni|serverName) sni="$val" ;;
            pbk|publicKey) pbk="$val" ;;
            sid|shortId) sid="$val" ;;
            fp|fingerprint) fp="$val" ;;
            flow) flow="$val" ;;
            spx|spiderX) spx="$val" ;;
        esac
    done
    # Some URI exporters omit default fields; require pbk to infer Reality.
    security=${security,,}
    transport=${transport,,}
    encryption=${encryption,,}
    # Some clients export Reality as security=tls with pbk present.
    # A valid Reality public key is mandatory before normalizing tls -> reality.
    if [[ "$security" == "tls" && "$pbk" =~ ^[A-Za-z0-9_-]{43}$ ]]; then
        security="reality"
    fi
    [[ -z "$security" && -n "$pbk" ]] && security="reality"
    [[ "$transport" == "raw" ]] && transport="tcp"
    if [[ "$security" != "reality" && "$security" != "tls" || "$transport" != "tcp" || "$encryption" != "none" ]]; then
        echo "[错误] 仅支持 VLESS TLS / Reality + TCP + none（security=${security:-缺失}, type=${transport:-缺失}, encryption=${encryption:-缺失}）"
        return 1
    fi
    [[ -n "$sni" && "$sni" != *[[:space:]]* ]] || { echo "[错误] SNI 无效"; return 1; }
    if [[ "$security" == "reality" ]]; then
        [[ "$pbk" =~ ^[A-Za-z0-9_-]{43}$ && "$sid" =~ ^([[:xdigit:]]{2}){0,8}$ ]] || { echo "[错误] Reality 公钥或 Short ID 无效"; return 1; }
    elif [[ -n "$pbk" || -n "$sid" ]]; then
        echo "[错误] TLS 节点不能混入 Reality 参数"; return 1
    fi
    [[ "$flow" == "" || "$flow" == "xtls-rprx-vision" ]] || { echo "[错误] 不支持的 flow"; return 1; }
    [[ "$fp" =~ ^[a-zA-Z0-9_-]+$ && "$spx" == /* ]] || return 1
    if [[ ! -x "$XRAY_BIN" ]]; then
        echo "[提示] VLESS 落地实连测试需要 Xray-core，当前未安装。"
        echo "[提示] 安装会注册 Xray 服务，但不会主动重启 sing-box。"
        local install_answer
        read -rp "现在下载并安装官方 Xray-core？[y/N]: " install_answer
        if [[ "$install_answer" =~ ^[Yy]$ ]]; then
            install_xray_core || { echo "[错误] Xray-core 安装失败，节点尚未保存"; return 1; }
        else
            echo "[提示] 暂不安装 Xray-core；仍可保存节点，稍后安装再测试。"
        fi
    fi
    [[ -x "$XRAY_BIN" || -x "$SINGBOX_BIN" ]] || { echo "[错误] 请先安装 Xray 或 sing-box 核心"; return 1; }
    id="n$(date +%s)${RANDOM}"
    local node_type="vless_reality"
    [[ "$security" == "tls" ]] && node_type="vless_tls"
    node=$(jq -nc --arg type "$node_type" --arg id "$id" --arg name "$name" --arg server "$host" --argjson port "$port" --arg uuid "$uuid" --arg sni "$sni" --arg pbk "$pbk" --arg sid "$sid" --arg fp "$fp" --arg flow "$flow" --arg spx "$spx" '{id:$id,name:$name,type:$type,server:$server,port:$port,uuid:$uuid,sni:$sni,public_key:$pbk,short_id:$sid,fingerprint:$fp,flow:$flow,spider_x:$spx}')
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    jq --argjson n "$node" '.chain_nodes += [$n]' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    routing_commit_node_inventory_candidate "$tmp" || return 1
    echo "✔ VLESS $security 节点已保存（未重启代理服务）。请先测试，确认可用后再启用分流。"
}

chain_add_socks5() {
    local name server port auth user="" pass="" id node tmp
    echo -e "${YELLOW}[提示] SOCKS5 本身不加密；公网落地优先建议使用 Shadowsocks，SOCKS5 仅用于可信或已受保护的链路。${PLAIN}"
    read -rp "节点名称（例如 HK-SOCKS）: " name
    [[ -n "$name" ]] || return 1
    if routing_node_name_exists "$name"; then echo -e "${RED}[错误] 落地节点名称 ${name} 已存在，请使用唯一名称。${PLAIN}"; return 1; fi
    read -rp "服务器地址/域名: " server
    read -rp "端口: " port
    validate_port_number "$port" || { echo -e "${RED}[错误] 端口无效。${PLAIN}"; return 1; }
    read -rp "是否需要用户名/密码认证？[y/N]: " auth
    if [[ "$auth" =~ ^[Yy]$ ]]; then read -rp "用户名: " user; read -rsp "密码: " pass; echo ""; fi
    id="n$(date +%s)${RANDOM}"
    node=$(jq -nc --arg id "$id" --arg name "$name" --arg server "$server" --argjson port "$port" --arg user "$user" --arg pass "$pass" '{id:$id,name:$name,type:"socks5",server:$server,port:$port,username:$user,password:$pass}')
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    jq --argjson n "$node" '.chain_nodes += [$n]' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    routing_commit_state_candidate "$tmp" || return 1
    echo -e "${GREEN}✔ SOCKS5 落地节点 ${name} 已添加。${PLAIN}"
}

chain_list_nodes() {
    routing_init_state || return 1
    local count i node
    count=$(jq '.chain_nodes|length' "$ROUTING_FILE")
    echo -e "${CYAN}════════════════ 落地节点 ════════════════${PLAIN}"
    if [[ $count -eq 0 ]]; then echo "暂无落地节点。"; return; fi
    i=0
    while [[ $i -lt $count ]]; do
        node=$(jq -c ".chain_nodes[$i]" "$ROUTING_FILE")
        printf '  %d. %s [%s] %s:%s\n' "$((i+1))" "$(jq -r '.name' <<<"$node")" "$(chain_node_type_label "$(jq -r '.type' <<<"$node")")" "$(jq -r '.server' <<<"$node")" "$(jq -r '.port' <<<"$node")"
        i=$((i+1))
    done
}

chain_select_id() {
    local count c
    routing_init_state || return 1
    count=$(jq '.chain_nodes|length' "$ROUTING_FILE")
    [[ $count -gt 0 ]] || { echo "暂无落地节点。"; return 1; }
    chain_list_nodes
    read -rp "请选择节点编号: " c
    [[ "$c" =~ ^[0-9]+$ && $c -ge 1 && $c -le $count ]] || return 1
    SELECTED_NODE_ID=$(jq -r ".chain_nodes[$((c-1))].id" "$ROUTING_FILE")
}

ip_echo_url_for_family() {
    case "${1:-default}" in
        ipv4) echo "https://api4.ipify.org" ;;
        ipv6) echo "https://api6.ipify.org" ;;
        *) echo "https://api.ipify.org" ;;
    esac
}

chain_node_recommended_test_family() {
    local node="$1" server=""
    local has4=0 has6=0

    server=$(jq -r '.server // empty' <<<"$node")
    [[ -n "$server" ]] || {
        echo "unknown"
        return
    }

    # IPv6 字面量（ss:// 中解析后通常已去掉 []）
    if [[ "$server" == *:* ]]; then
        echo "ipv6"
        return
    fi

    # IPv4 字面量
    if [[ "$server" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        echo "ipv4"
        return
    fi

    # 域名：分别检查 A / AAAA。
    if command -v getent >/dev/null 2>&1; then
        getent ahostsv4 "$server" >/dev/null 2>&1 && has4=1
        getent ahostsv6 "$server" >/dev/null 2>&1 && has6=1

        if [[ $has4 -eq 1 && $has6 -eq 1 ]]; then
            echo "dual"
            return
        fi
        if [[ $has4 -eq 1 ]]; then
            echo "ipv4"
            return
        fi
        if [[ $has6 -eq 1 ]]; then
            echo "ipv6"
            return
        fi
    fi

    echo "unknown"
}

chain_node_effective_connect_family() {
    local node="$1" detected
    detected=$(chain_node_recommended_test_family "$node")

    case "$detected" in
        ipv4|ipv6)
            echo "$detected"
            ;;
        dual)
            # 双栈落地优先使用 VPS 原生地址族。
            # 原生 IPv4 优先于 WARP 补充 IPv6，避免 Go/AsIs 优先 AAAA 后超时。
            if warp_direct_ipv4_ready; then
                echo "ipv4"
            elif warp_direct_ipv6_ready; then
                echo "ipv6"
            elif warp_proxy_ready && warp_family_allowed ipv4 && warp_test_family ipv4 >/dev/null 2>&1; then
                echo "ipv4"
            elif warp_proxy_ready && warp_family_allowed ipv6 && warp_test_family ipv6 >/dev/null 2>&1; then
                echo "ipv6"
            else
                echo "default"
            fi
            ;;
        *)
            echo "default"
            ;;
    esac
}

chain_node_xray_server_strategy() {
    local family
    family=$(chain_node_effective_connect_family "$1")
    case "$family" in
        ipv4) echo "ForceIPv4" ;;
        ipv6) echo "ForceIPv6" ;;
        *) echo "AsIs" ;;
    esac
}

chain_node_singbox_resolve_strategy() {
    local family
    family=$(chain_node_effective_connect_family "$1")
    case "$family" in
        ipv4) echo "ipv4_only" ;;
        ipv6) echo "ipv6_only" ;;
        *) echo "" ;;
    esac
}

chain_node_needs_warp_underlay() {
    local node="$1" family
    family=$(chain_node_effective_connect_family "$node")
    case "$family" in
        ipv6)
            warp_direct_ipv6_ready && return 1
            warp_proxy_ready && warp_family_allowed ipv6 && warp_test_family ipv6 >/dev/null 2>&1
            ;;
        ipv4)
            warp_direct_ipv4_ready && return 1
            warp_proxy_ready && warp_family_allowed ipv4 && warp_test_family ipv4 >/dev/null 2>&1
            ;;
        *) return 1 ;;
    esac
}

curl_chain_test_via_local_socks() {
    local port="$1" family="$2" primary="$3" fallback endpoint out
    case "$family" in
        ipv4) fallback="https://4.ident.me" ;;
        ipv6) fallback="https://6.ident.me" ;;
        dual|unknown|*) fallback="https://ident.me" ;;
    esac
    : > /tmp/ss2022-chain-curl.err
    for endpoint in "$primary" "$fallback"; do
        printf '[%s]\n' "$endpoint" >> /tmp/ss2022-chain-curl.err
        if out=$(curl -fsS --connect-timeout 8 --max-time 15 \
            --socks5-hostname "127.0.0.1:${port}" "$endpoint" \
            2>>/tmp/ss2022-chain-curl.err); then
            printf '%s\n' "$out"
            return 0
        fi
    done
    return 1
}

test_shadowsocks_node_with_singbox() {
    local node="$1" family="${2:-default}" port cfg pid out rc=1 n=19080 url warp_port use_warp=false sb_ds
    url=$(ip_echo_url_for_family "$family")
    sb_ds=$(chain_node_singbox_resolve_strategy "$node")
    [[ -x "$SINGBOX_BIN" ]] || { echo -e "${YELLOW}[提示] 未安装 sing-box，无法执行 Shadowsocks 落地实连测试。${PLAIN}"; return 1; }
    chain_node_needs_warp_underlay "$node" && use_warp=true
    while ss -H -ltn 2>/dev/null | grep -q ":${n} "; do n=$((n+1)); [[ $n -lt 19150 ]] || return 1; done
    port=$n
    cfg=$(mktemp /tmp/ss2022-chain-test.json.XXXXXX) || return 1
    if [[ "$use_warp" == true ]]; then
        warp_port=$(warp_proxy_port)
        jq -n --arg server "$(jq -r '.server' <<<"$node")" --argjson sport "$(jq -r '.port' <<<"$node")" --arg method "$(jq -r '.method' <<<"$node")" --arg pass "$(jq -r '.password' <<<"$node")" --argjson lp "$port" --argjson wp "$warp_port" --arg ds "$sb_ds" \
          '{log:{level:"warn"},dns:{servers:[{type:"local",tag:"local-dns",prefer_go:true}]},inbounds:[{type:"socks",tag:"test-in",listen:"127.0.0.1",listen_port:$lp}],outbounds:[{type:"socks",tag:"test-warp",server:"127.0.0.1",server_port:$wp},({type:"shadowsocks",tag:"test-out",server:$server,server_port:$sport,method:$method,password:$pass,detour:"test-warp"} + (if $ds!="" then {domain_resolver:{server:"local-dns",strategy:$ds}} else {} end))],route:{final:"test-out",default_domain_resolver:"local-dns"}}' > "$cfg"
        echo -e "${YELLOW}节点接入链路: WARP（VPS 缺少该地址族的原生出口）${PLAIN}"
    else
        jq -n --arg server "$(jq -r '.server' <<<"$node")" --argjson sport "$(jq -r '.port' <<<"$node")" --arg method "$(jq -r '.method' <<<"$node")" --arg pass "$(jq -r '.password' <<<"$node")" --argjson lp "$port" --arg ds "$sb_ds" \
          '{log:{level:"warn"},dns:{servers:[{type:"local",tag:"local-dns",prefer_go:true}]},inbounds:[{type:"socks",tag:"test-in",listen:"127.0.0.1",listen_port:$lp}],outbounds:[({type:"shadowsocks",tag:"test-out",server:$server,server_port:$sport,method:$method,password:$pass} + (if $ds!="" then {domain_resolver:{server:"local-dns",strategy:$ds}} else {} end))],route:{final:"test-out",default_domain_resolver:"local-dns"}}' > "$cfg"
    fi
    "$SINGBOX_BIN" check -c "$cfg" >/dev/null 2>&1 || { rm -f "$cfg"; return 1; }
    "$SINGBOX_BIN" run -c "$cfg" >/tmp/ss2022-chain-test.log 2>&1 & pid=$!
    sleep 1
    out=$(curl_chain_test_via_local_socks "$port" "$family" "$url") && rc=0
    kill "$pid" >/dev/null 2>&1 || true
    wait "$pid" 2>/dev/null || true
    rm -f "$cfg"
    if [[ $rc -eq 0 ]]; then
        echo -e "${GREEN}✔ 落地节点可用，出口 IP: ${out}${PLAIN}"
        return 0
    fi
    echo -e "${RED}[错误] Shadowsocks 落地节点测试失败。${PLAIN}"
    [[ -s /tmp/ss2022-chain-curl.err ]] && { echo "curl:"; tail -n 3 /tmp/ss2022-chain-curl.err; }
    tail -n 10 /tmp/ss2022-chain-test.log 2>/dev/null || true
    return 1
}

test_shadowsocks_node_with_xray() {
    local node="$1" family="${2:-default}" port cfg pid out rc=1 n=19180 url method strategy="AsIs" server_strategy warp_port use_warp=false
    url=$(ip_echo_url_for_family "$family")
    server_strategy=$(chain_node_xray_server_strategy "$node")
    [[ -x "$XRAY_BIN" ]] || { echo -e "${YELLOW}[提示] 未安装 Xray，无法使用 Xray 执行 Shadowsocks 落地实连测试。${PLAIN}"; return 1; }
    method=$(jq -r '.method' <<<"$node")
    xray_supports_ss_method "$method" || { echo -e "${YELLOW}[提示] Xray 不原生支持 ${method}，应改由 sing-box 测试。${PLAIN}"; return 1; }
    [[ "$family" == "ipv4" ]] && strategy="ForceIPv4"
    [[ "$family" == "ipv6" ]] && strategy="ForceIPv6"
    chain_node_needs_warp_underlay "$node" && use_warp=true
    while ss -H -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)${n}$"; do n=$((n+1)); [[ $n -lt 19250 ]] || return 1; done
    port=$n
    cfg=$(mktemp /tmp/ss2022-xray-chain-test.json.XXXXXX) || return 1
    if [[ "$use_warp" == true ]]; then
        warp_port=$(warp_proxy_port)
        jq -n --arg server "$(jq -r '.server' <<<"$node")" --argjson sport "$(jq -r '.port' <<<"$node")" --arg method "$method" --arg pass "$(jq -r '.password' <<<"$node")" --argjson lp "$port" --argjson wp "$warp_port" --arg ts "$strategy" --arg ss "$server_strategy" '{
          log:{loglevel:"warning"},
          inbounds:[{listen:"127.0.0.1",port:$lp,protocol:"socks",tag:"test-in",settings:{auth:"noauth",udp:true}}],
          outbounds:[
            {protocol:"socks",tag:"test-warp",settings:{address:"127.0.0.1",port:$wp}},
            {protocol:"shadowsocks",tag:"test-out",targetStrategy:$ts,settings:{address:$server,port:$sport,method:$method,password:$pass},streamSettings:{sockopt:{dialerProxy:"test-warp",domainStrategy:$ss}}}
          ],
          routing:{rules:[{type:"field",inboundTag:["test-in"],outboundTag:"test-out"}]}
        }' > "$cfg"
        echo -e "${YELLOW}节点接入链路: WARP（VPS 缺少该地址族的原生出口）${PLAIN}"
    else
        jq -n --arg server "$(jq -r '.server' <<<"$node")" --argjson sport "$(jq -r '.port' <<<"$node")" --arg method "$method" --arg pass "$(jq -r '.password' <<<"$node")" --argjson lp "$port" --arg ts "$strategy" --arg ss "$server_strategy" '{
          log:{loglevel:"warning"},
          inbounds:[{listen:"127.0.0.1",port:$lp,protocol:"socks",tag:"test-in",settings:{auth:"noauth",udp:true}}],
          outbounds:[{protocol:"shadowsocks",tag:"test-out",targetStrategy:$ts,settings:{address:$server,port:$sport,method:$method,password:$pass},streamSettings:{sockopt:{domainStrategy:$ss}}}],
          routing:{rules:[{type:"field",inboundTag:["test-in"],outboundTag:"test-out"}]}
        }' > "$cfg"
    fi
    "$XRAY_BIN" run -test -format json -config "$cfg" >/dev/null 2>&1 || { rm -f "$cfg"; return 1; }
    "$XRAY_BIN" run -format json -config "$cfg" >/tmp/ss2022-xray-chain-test.log 2>&1 & pid=$!
    sleep 1
    out=$(curl_chain_test_via_local_socks "$port" "$family" "$url") && rc=0
    kill "$pid" >/dev/null 2>&1 || true
    wait "$pid" 2>/dev/null || true
    rm -f "$cfg"
    if [[ $rc -eq 0 ]]; then
        echo -e "${GREEN}✔ 落地节点可用，出口 IP: ${out}${PLAIN}"
        return 0
    fi
    echo -e "${RED}[错误] Shadowsocks 落地节点测试失败。${PLAIN}"
    [[ -s /tmp/ss2022-chain-curl.err ]] && { echo "curl:"; tail -n 3 /tmp/ss2022-chain-curl.err; }
    tail -n 10 /tmp/ss2022-xray-chain-test.log 2>/dev/null || true
    return 1
}

test_shadowsocks_node_auto() {
    local node="$1" family="${2:-default}" method
    method=$(jq -r '.method' <<<"$node")

    # 能由 Xray 原生处理时优先用 Xray 测试，和 VLESS 实际链式路径保持一致。
    if [[ -x "$XRAY_BIN" ]] && xray_supports_ss_method "$method"; then
        test_shadowsocks_node_with_xray "$node" "$family"
        return $?
    fi
    if [[ -x "$SINGBOX_BIN" ]]; then
        test_shadowsocks_node_with_singbox "$node" "$family"
        return $?
    fi

    echo -e "${YELLOW}[提示] 当前没有可用于 ${method} 的 Shadowsocks 核心。${PLAIN}"
    return 1
}

test_vless_reality_node() {
    local node="$1" family="${2:-default}" port cfg pid out rc=1 n=19260 url outbound warp=false
    [[ -x "$XRAY_BIN" ]] || { echo "[错误] VLESS 实连测试需要 Xray-core"; return 1; }
    url=$(ip_echo_url_for_family "$family")
    while ss -H -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)${n}$"; do n=$((n+1)); [[ $n -lt 19320 ]] || return 1; done
    port=$n
    cfg=$(mktemp /tmp/ss2022-vless-chain-test.json.XXXXXX) || return 1
    outbound=$(xray_outbound_for_node "$node" "test-out" "$family") || { rm -f "$cfg"; return 1; }
    chain_node_needs_warp_underlay "$node" && warp=true
    if [[ "$warp" == true ]]; then
        outbound=$(jq -c '.streamSettings.sockopt.dialerProxy="test-warp"' <<<"$outbound") || { rm -f "$cfg"; return 1; }
    fi
    jq -n --argjson p "$port" --argjson out "$outbound" --argjson warp "$warp" --argjson wp "$(warp_proxy_port)" '{
      log:{loglevel:"warning"},
      inbounds:[{listen:"127.0.0.1",port:$p,protocol:"socks",tag:"test-in",settings:{auth:"noauth",udp:true}}],
      outbounds:([$out] + (if $warp then [{protocol:"socks",tag:"test-warp",settings:{address:"127.0.0.1",port:$wp}}] else [] end)),
      routing:{rules:[{type:"field",inboundTag:["test-in"],outboundTag:"test-out"}]}
    }' > "$cfg" || { rm -f "$cfg"; return 1; }
    chmod 600 "$cfg"
    "$XRAY_BIN" run -test -format json -config "$cfg" >/dev/null 2>&1 || { echo "[错误] Xray Reality 配置校验失败"; rm -f "$cfg"; return 1; }
    "$XRAY_BIN" run -format json -config "$cfg" >/tmp/ss2022-vless-chain-test.log 2>&1 & pid=$!
    sleep 1
    out=$(curl_chain_test_via_local_socks "$port" "$family" "$url") && rc=0
    kill "$pid" >/dev/null 2>&1 || true
    wait "$pid" 2>/dev/null || true
    rm -f "$cfg"
    if [[ "$rc" == 0 ]]; then echo "✔ VLESS 落地可用，出口 IP: $out"; return 0; fi
    local test_type
    test_type=$(jq -r '.type // "unknown"' <<<"$node")
    echo "[错误] VLESS ${test_type#vless_} 落地连接失败（TCP 接入成功不代表 TLS/VLESS 握手成功）"
    echo "[提示] 请核对服务端 TLS 证书与 SNI、Vision flow 及节点传输参数。"
    [[ -s /tmp/ss2022-chain-curl.err ]] && tail -n 3 /tmp/ss2022-chain-curl.err
    tail -n 5 /tmp/ss2022-vless-chain-test.log 2>/dev/null || true
    return 1
}

chain_test_node() {
    chain_select_id || return 1
    local node type server port user pass out family detected_family url
    node=$(jq -c --arg id "$SELECTED_NODE_ID" '.chain_nodes[]|select(.id==$id)' "$ROUTING_FILE")
    type=$(jq -r '.type' <<<"$node")
    detected_family=$(chain_node_recommended_test_family "$node")
    family=$(chain_node_effective_connect_family "$node")
    case "$family" in
        ipv4) url=$(ip_echo_url_for_family ipv4) ;;
        ipv6) url=$(ip_echo_url_for_family ipv6) ;;
        dual|unknown) url=$(ip_echo_url_for_family default) ;;
        *) family="unknown"; url=$(ip_echo_url_for_family default) ;;
    esac

    echo -e "${YELLOW}>> 测试 $(jq -r '.name' <<<"$node")...${PLAIN}"
    case "$detected_family" in
        ipv4) echo -e "检测地址族: ${CYAN}IPv4-only / IPv4 地址${PLAIN}，使用 IPv4 接入测试。" ;;
        ipv6) echo -e "检测地址族: ${CYAN}IPv6-only / IPv6 地址${PLAIN}，使用 IPv6 接入测试。" ;;
        dual)
            if [[ "$family" == "ipv4" ]]; then
                echo -e "检测地址族: ${CYAN}IPv4 + IPv6 双栈${PLAIN}，优先使用 IPv4 接入测试。"
            elif [[ "$family" == "ipv6" ]]; then
                echo -e "检测地址族: ${CYAN}IPv4 + IPv6 双栈${PLAIN}，优先使用 IPv6 接入测试。"
            else
                echo -e "检测地址族: ${CYAN}IPv4 + IPv6 双栈${PLAIN}，使用默认接入测试。"
            fi
            ;;
        unknown) echo -e "检测地址族: ${YELLOW}地址族无法确定${PLAIN}，使用默认接入测试。" ;;
    esac

    case "$type" in
        ss2022|shadowsocks)
            test_shadowsocks_node_auto "$node" "$family"
            ;;
        vless_tls|vless_reality)
            test_vless_reality_node "$node" "$family"
            ;;
        socks5)
            server=$(jq -r '.server' <<<"$node")
            port=$(jq -r '.port' <<<"$node")
            user=$(jq -r '.username // ""' <<<"$node")
            pass=$(jq -r '.password // ""' <<<"$node")
            if [[ -n "$user" ]]; then
                out=$(curl -fsS --connect-timeout 8 --max-time 15 \
                    --proxy-user "${user}:${pass}" \
                    --socks5-hostname "${server}:${port}" \
                    "$url" 2>/dev/null) || {
                        echo -e "${RED}[错误] SOCKS5 测试失败。${PLAIN}"
                        return 1
                    }
            else
                out=$(curl -fsS --connect-timeout 8 --max-time 15 \
                    --socks5-hostname "${server}:${port}" \
                    "$url" 2>/dev/null) || {
                        echo -e "${RED}[错误] SOCKS5 测试失败。${PLAIN}"
                        return 1
                    }
            fi
            echo -e "${GREEN}✔ 落地节点可用，出口 IP: ${out}${PLAIN}"
            ;;
        *)
            echo -e "${RED}[错误] 未知落地节点类型: ${type}${PLAIN}"
            return 1
            ;;
    esac
}

chain_delete_node() {
    chain_select_id || return 1
    local id="$SELECTED_NODE_ID" name tmp yes
    name=$(jq -r --arg id "$id" '.chain_nodes[]|select(.id==$id)|.name' "$ROUTING_FILE")
    if routing_node_is_referenced "$id"; then echo -e "${RED}[错误] ${name} 仍被默认出口或分流规则引用，不能删除。${PLAIN}"; return 1; fi
    read -rp "确认删除落地节点 ${name}？[y/N]: " yes
    [[ "$yes" =~ ^[Yy]$ ]] || return 0
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    jq --arg id "$id" '.chain_nodes |= map(select(.id!=$id))' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    routing_commit_node_inventory_candidate "$tmp" || return 1
    echo -e "${GREEN}✔ 已删除 ${name}。${PLAIN}"
}

routing_set_default_outbound() {
    routing_choose_outbound "请选择全局默认出口（未命中特殊规则的流量使用此出口）：" || return 1
    local tmp label yes profile
    label=$(routing_outbound_label "$SELECTED_OUTBOUND")

    if [[ "$SELECTED_OUTBOUND" == "warp" ]]; then
        local warp_mode
        warp_mode=$(warp_effective_egress_family)
        if [[ "$warp_mode" == "ipv4_only" || "$warp_mode" == "ipv6_only" ]]; then
            echo -e "${RED}[错误] 当前 WARP 为“$(warp_egress_label "$warp_mode")”模式，不能设为全局默认出口。${PLAIN}"
            echo "请保持默认出口为 DIRECT，只在需要的分流规则中调用 WARP。"
            return 1
        fi
    fi

    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    jq --arg out "$SELECTED_OUTBOUND" '.default_outbound=$out' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    if ! routing_commit_state_candidate "$tmp"; then echo -e "${RED}[错误] 默认出口配置应用失败，已恢复原配置。${PLAIN}"; return 1; fi
    echo -e "${GREEN}✔ 默认出口已设置为：${label}${PLAIN}"
}

chain_management() {
    while true; do
        clear; routing_init_state || return
        local def count
        def=$(jq -r '.default_outbound' "$ROUTING_FILE"); count=$(jq '.chain_nodes|length' "$ROUTING_FILE")
        echo -e "${CYAN}════════════════ 落地节点管理 ════════════════${PLAIN}"
        echo "默认出口 : $(routing_outbound_label "$def")"
        echo "落地节点 : ${count} 个"
        echo ""
        echo "  1. 添加落地节点"
        echo "  2. 查看落地节点"
        echo "  3. 删除落地节点"
        echo "  4. 测试落地节点"
        echo "  5. 设置默认出口"
        echo "  0. 返回"
        read -rp "请选择 [0-5]: " c
        case "$c" in
            1)
                echo "  1. Shadowsocks（自动识别 SS2022 / 标准 SS）"
                echo "  2. SOCKS5"
                echo "  3. VLESS TLS / Reality（自动识别 vless://）"
                read -rp "节点类型 [1-3]: " t
                [[ "$t" == "1" ]] && chain_add_shadowsocks
                [[ "$t" == "2" ]] && chain_add_socks5
                [[ "$t" == "3" ]] && chain_add_vless_reality
                pause ;;
            2) chain_list_nodes; pause ;;
            3) chain_delete_node; pause ;;
            4) chain_test_node; pause ;;
            5) routing_set_default_outbound; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

routing_add_rule() {
    routing_init_state || return 1
    local c service name custom_type values='[]' v id rule tmp
    echo "请选择服务："
    echo "  1. OpenAI / ChatGPT"
    echo "  2. Netflix"
    echo "  3. YouTube"
    echo "  4. Google"
    echo "  5. Telegram"
    echo "  6. MyTVSuper"
    echo "  7. Apple TV+"
    echo "  8. TikTok"
    echo "  9. Google Gemini"
    echo " 10. Claude (Anthropic)"
    echo " 11. 4GTV（台湾四季线上）"
    echo " 12. 自定义域名 / IP"
    echo "  0. 返回"
    read -rp "请选择 [0-12]: " c
    case "$c" in
        1) service=openai ;; 2) service=netflix ;; 3) service=youtube ;; 4) service=google ;;
        5) service=telegram ;; 6) service=mytvsuper ;; 7) service=appletv ;; 8) service=tiktok ;;
        9) service=gemini ;; 10) service=claude ;; 11) service=4gtv ;;
        12) service=custom ;;
        0) return 0 ;;
        *) return 1 ;;
    esac
    name=$(routing_service_name "$service")
    if [[ "$service" != "custom" ]] && routing_preset_rule_exists "$service"; then
        echo -e "${RED}[错误] ${name} 已存在分流规则。请先修改或删除现有规则，避免重复匹配。${PLAIN}"
        return 1
    fi
    if [[ "$service" == "custom" ]]; then
        echo "自定义匹配类型："
        echo "  1. 精确域名"
        echo "  2. 域名后缀"
        echo "  3. 域名关键字"
        echo "  4. IP / CIDR"
        read -rp "请选择 [1-4]: " c
        case "$c" in 1) custom_type=domain;; 2) custom_type=domain_suffix;; 3) custom_type=domain_keyword;; 4) custom_type=ip_cidr;; *) return 1;; esac
        read -rp "请输入匹配值（多个用英文逗号分隔）: " v
        values=$(printf '%s' "$v" | jq -R 'split(",")|map(gsub("^\\s+|\\s+$";""))|map(select(length>0))')
        [[ $(jq 'length' <<<"$values") -gt 0 ]] || return 1
        read -rp "规则名称 [默认: 自定义规则]: " name
        name=${name:-自定义规则}
    fi
    routing_choose_outbound "请选择该规则的实际出口：" || return 1
    routing_choose_ip_family || return 1
    id="r$(date +%s)${RANDOM}"
    rule=$(jq -nc --arg id "$id" --arg name "$name" --arg service "$service" --arg ctype "${custom_type:-}" --argjson vals "$values" --arg out "$SELECTED_OUTBOUND" --arg fam "$SELECTED_IP_FAMILY" '{id:$id,name:$name,service:$service,custom_type:$ctype,values:$vals,outbound:$out,ip_family:$fam}')
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    jq --argjson r "$rule" '.rules += [$r]' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    routing_commit_state_candidate "$tmp" || return 1
    echo -e "${GREEN}✔ 分流规则已添加：${name} → $(routing_outbound_label "$SELECTED_OUTBOUND") / ${SELECTED_IP_FAMILY}${PLAIN}"
}

routing_list_rules() {
    routing_init_state || return 1
    local count i r
    count=$(jq '.rules|length' "$ROUTING_FILE")
    echo -e "${CYAN}════════════════ 当前分流规则 ════════════════${PLAIN}"
    printf '%-4s %-24s %-22s %-10s\n' "序号" "服务" "出口" "地址族"
    printf '%s\n' "----------------------------------------------------------------"
    if [[ $count -eq 0 ]]; then echo "暂无特殊规则；所有流量使用全局默认出口。"; fi
    i=0
    while [[ $i -lt $count ]]; do
        r=$(jq -c ".rules[$i]" "$ROUTING_FILE")
        printf '%-4s %-24s %-22s %-10s\n' "$((i+1))" "$(jq -r '.name' <<<"$r")" "$(routing_outbound_label "$(jq -r '.outbound' <<<"$r")")" "$(jq -r '.ip_family' <<<"$r")"
        i=$((i+1))
    done
    echo ""
    echo "默认出口: $(routing_outbound_label "$(jq -r '.default_outbound' "$ROUTING_FILE")")"
}

routing_select_rule_index() {
    local count c
    routing_init_state || return 1
    count=$(jq '.rules|length' "$ROUTING_FILE")
    [[ $count -gt 0 ]] || { echo "暂无分流规则。"; return 1; }
    routing_list_rules
    read -rp "请选择规则编号: " c
    [[ "$c" =~ ^[0-9]+$ && $c -ge 1 && $c -le $count ]] || return 1
    SELECTED_RULE_INDEX=$((c-1))
}

routing_modify_rule() {
    routing_select_rule_index || return 1
    local idx="$SELECTED_RULE_INDEX" c tmp service custom_type values v n
    service=$(jq -r ".rules[$idx].service" "$ROUTING_FILE")
    echo "  1. 修改出口"
    echo "  2. 修改 IP 地址族"
    echo "  3. 修改规则名称"
    if [[ "$service" == "custom" ]]; then echo "  4. 修改自定义匹配条件"; fi
    read -rp "请选择: " c
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    case "$c" in
        1)
            routing_choose_outbound "请选择新出口：" || { rm -f "$tmp"; return 1; }
            jq --argjson idx "$idx" --arg out "$SELECTED_OUTBOUND" '.rules[$idx].outbound=$out | .rules[$idx].family_only=false' "$ROUTING_FILE" > "$tmp" ;;
        2)
            SELECTED_OUTBOUND=$(jq -r ".rules[$idx].outbound" "$ROUTING_FILE")
            routing_choose_ip_family || { rm -f "$tmp"; return 1; }
            jq --argjson idx "$idx" --arg fam "$SELECTED_IP_FAMILY" '.rules[$idx].ip_family=$fam' "$ROUTING_FILE" > "$tmp" ;;
        3)
            read -rp "新名称: " n; [[ -n "$n" ]] || { rm -f "$tmp"; return 1; }
            jq --argjson idx "$idx" --arg n "$n" '.rules[$idx].name=$n' "$ROUTING_FILE" > "$tmp" ;;
        4)
            [[ "$service" == "custom" ]] || { rm -f "$tmp"; return 1; }
            echo "自定义匹配类型："
            echo "  1. 精确域名"
            echo "  2. 域名后缀"
            echo "  3. 域名关键字"
            echo "  4. IP / CIDR"
            read -rp "请选择 [1-4]: " c
            case "$c" in 1) custom_type=domain;; 2) custom_type=domain_suffix;; 3) custom_type=domain_keyword;; 4) custom_type=ip_cidr;; *) rm -f "$tmp"; return 1;; esac
            read -rp "请输入匹配值（多个用英文逗号分隔）: " v
            values=$(printf '%s' "$v" | jq -R 'split(",")|map(gsub("^\\s+|\\s+$";""))|map(select(length>0))')
            [[ $(jq 'length' <<<"$values") -gt 0 ]] || { rm -f "$tmp"; return 1; }
            jq --argjson idx "$idx" --arg ctype "$custom_type" --argjson vals "$values" '.rules[$idx].custom_type=$ctype | .rules[$idx].values=$vals' "$ROUTING_FILE" > "$tmp" ;;
        *) rm -f "$tmp"; return 1 ;;
    esac
    routing_commit_state_candidate "$tmp"
}

routing_delete_rule() {
    routing_select_rule_index || return 1
    local idx="$SELECTED_RULE_INDEX" name tmp yes
    name=$(jq -r ".rules[$idx].name" "$ROUTING_FILE")
    read -rp "确认删除规则 ${name}？[y/N]: " yes
    [[ "$yes" =~ ^[Yy]$ ]] || return 0
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    jq --argjson idx "$idx" 'del(.rules[$idx])' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    routing_commit_state_candidate "$tmp"
}

routing_move_rule() {
    routing_select_rule_index || return 1
    local idx="$SELECTED_RULE_INDEX" count c new tmp
    count=$(jq '.rules|length' "$ROUTING_FILE")
    echo "  1. 上移"
    echo "  2. 下移"
    read -rp "请选择 [1-2]: " c
    [[ "$c" == "1" && $idx -gt 0 ]] && new=$((idx-1))
    [[ "$c" == "2" && $idx -lt $((count-1)) ]] && new=$((idx+1))
    [[ -n "${new:-}" ]] || { echo "无法继续移动。"; return 1; }
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
    jq --argjson a "$idx" --argjson b "$new" '.rules as $r | .rules[$a]=$r[$b] | .rules[$b]=$r[$a]' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    routing_commit_state_candidate "$tmp"
}

routing_global_ip_family_management() {
    local c family tmp
    while true; do
        routing_init_state || return 1
        clear
        echo -e "${CYAN}════════════ 全局业务出口地址族 ════════════${PLAIN}"
        echo "当前模式: $(routing_ip_family_label "$(routing_global_ip_family)")"
        echo "说明: 仅控制 vps-bootstrap 承载的 SS2022 / ShadowTLS / VLESS 分流业务出口，不关闭系统网卡地址。"
        echo "应用单独指定 IPv4 / IPv6 时，应用规则优先于这里的全局模式。"
        echo ""
        echo "  1. 双栈 / 默认"
        echo "  2. 仅 IPv4"
        echo "  3. 仅 IPv6"
        echo "  0. 返回"
        read -rp "请选择 [0-3]: " c
        case "$c" in
            1) family="default" ;;
            2) family="ipv4" ;;
            3) family="ipv6" ;;
            0) return 0 ;;
            *) sleep 1; continue ;;
        esac

        if ! server_tool_ip_family_mode_allows "$family"; then
            echo -e "${RED}[冲突] 当前系统协议族关闭策略不允许使用 $(routing_ip_family_label "$family")。${PLAIN}"
            pause
            continue
        fi

        tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1
        jq --arg fam "$family" '.global_ip_family=$fam' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
        if routing_commit_state_candidate "$tmp"; then
            echo -e "${GREEN}✔ 全局业务出口地址族已设置为：$(routing_ip_family_label "$family")。${PLAIN}"
        else
            echo -e "${RED}[错误] 地址族配置应用失败，已恢复上一版配置。${PLAIN}"
        fi
        pause
    done
}

routing_app_family_rule_index() {
    local service="$1"
    jq -r --arg service "$service" '.rules | to_entries[]? | select(.value.service==$service) | .key' "$ROUTING_FILE" 2>/dev/null | head -n1
}

routing_app_family_list() {
    local service idx rule fam out i=1
    printf '%-4s %-22s %-28s %-12s\n' "序号" "应用 / 服务" "出口" "地址族"
    printf '%s\n' "----------------------------------------------------------------------------"
    for service in openai netflix youtube google telegram mytvsuper appletv tiktok gemini claude 4gtv; do
        idx=$(routing_app_family_rule_index "$service")
        if [[ -n "$idx" ]]; then
            rule=$(jq -c --argjson idx "$idx" '.rules[$idx]' "$ROUTING_FILE")
            fam=$(jq -r '.ip_family // "default"' <<<"$rule")
            out=$(jq -r '.outbound // "default"' <<<"$rule")
        else
            fam="default"
            out="default"
        fi
        printf '%-4s %-22s %-28s %-12s\n' "$i" "$(routing_service_name "$service")" "$(routing_outbound_label "$out")" "$(routing_ip_family_label "$fam")"
        i=$((i+1))
    done
}

routing_set_app_family() {
    local service="$1" family="$2" idx tmp id name rule family_only
    routing_init_state || return 1

    if ! server_tool_ip_family_mode_allows "$family"; then
        echo -e "${RED}[冲突] 当前系统协议族关闭策略不允许使用 $(routing_ip_family_label "$family")。${PLAIN}"
        return 1
    fi

    idx=$(routing_app_family_rule_index "$service")
    tmp=$(mktemp "${STATE_DIR}/routing.json.tmp.XXXXXX") || return 1

    if [[ -z "$idx" ]]; then
        if [[ "$family" == "default" ]]; then
            rm -f "$tmp"
            echo -e "${GREEN}✔ $(routing_service_name "$service") 已经跟随全局地址族。${PLAIN}"
            return 0
        fi
        id="r$(date +%s)${RANDOM}"
        name=$(routing_service_name "$service")
        rule=$(jq -nc --arg id "$id" --arg name "$name" --arg service "$service" --arg fam "$family" '{id:$id,name:$name,service:$service,custom_type:"",values:[],outbound:"default",ip_family:$fam,family_only:true}')
        jq --argjson r "$rule" '.rules += [$r]' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
    else
        family_only=$(jq -r --argjson idx "$idx" '.rules[$idx].family_only // false' "$ROUTING_FILE")
        if [[ "$family" == "default" && "$family_only" == "true" ]]; then
            jq --argjson idx "$idx" 'del(.rules[$idx])' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
        else
            jq --argjson idx "$idx" --arg fam "$family" '.rules[$idx].ip_family=$fam' "$ROUTING_FILE" > "$tmp" || { rm -f "$tmp"; return 1; }
        fi
    fi

    routing_commit_state_candidate "$tmp"
}

routing_app_family_test_one() {
    local service="$1" idx rule configured_family ref effective_family resolved_ref name rc4=1 rc6=1
    routing_init_state || return 1

    name=$(routing_service_name "$service")
    idx=$(routing_app_family_rule_index "$service")
    if [[ -n "$idx" ]]; then
        rule=$(jq -c --argjson idx "$idx" '.rules[$idx]' "$ROUTING_FILE")
        configured_family=$(jq -r '.ip_family // "default"' <<<"$rule")
        ref=$(jq -r '.outbound // "default"' <<<"$rule")
    else
        configured_family="default"
        ref="default"
    fi

    effective_family=$(routing_effective_family "$configured_family" "$ref")
    resolved_ref=$(routing_resolve_outbound_ref "$ref")

    echo ""
    echo -e "${CYAN}════════════ ${name} 地址族出口测试 ════════════${PLAIN}"
    echo "规则设置     : $(routing_ip_family_label "$configured_family")"
    echo "全局地址族   : $(routing_ip_family_label "$(routing_global_ip_family)")"
    echo "实际生效     : $(routing_ip_family_label "$effective_family")"
    echo "规则出口     : $(routing_outbound_label "$ref")"
    if [[ "$ref" == "default" ]]; then
        echo "实际出口     : $(routing_outbound_label "$resolved_ref")"
    fi
    echo ""

    if ! server_tool_ip_family_mode_allows "$effective_family"; then
        echo -e "${RED}[冲突] 当前系统协议族状态不允许使用 $(routing_ip_family_label "$effective_family")。${PLAIN}"
        return 1
    fi

    case "$effective_family" in
        ipv4)
            echo -e "${YELLOW}>> 正在通过该应用实际出口验证 IPv4...${PLAIN}"
            if routing_test_exit_ref "$ref" ipv4; then
                echo -e "${GREEN}✔ ${name}: IPv4 出口验证通过。${PLAIN}"
                return 0
            fi
            echo -e "${RED}✘ ${name}: 规则要求 IPv4，但 IPv4 出口验证失败。${PLAIN}"
            return 1
            ;;
        ipv6)
            echo -e "${YELLOW}>> 正在通过该应用实际出口验证 IPv6...${PLAIN}"
            if routing_test_exit_ref "$ref" ipv6; then
                echo -e "${GREEN}✔ ${name}: IPv6 出口验证通过。${PLAIN}"
                return 0
            fi
            echo -e "${RED}✘ ${name}: 规则要求 IPv6，但 IPv6 出口验证失败。${PLAIN}"
            return 1
            ;;
        *)
            echo -e "${YELLOW}当前未强制单一地址族，分别探测该出口的 IPv4 / IPv6。${PLAIN}"
            routing_test_exit_ref "$ref" ipv4 && rc4=0
            routing_test_exit_ref "$ref" ipv6 && rc6=0
            echo ""
            if [[ $rc4 -eq 0 && $rc6 -eq 0 ]]; then
                echo -e "${GREEN}✔ ${name}: 当前出口 IPv4 / IPv6 均可用。${PLAIN}"
                return 0
            elif [[ $rc4 -eq 0 ]]; then
                echo -e "${YELLOW}○ ${name}: 当前出口仅检测到 IPv4 可用；规则本身未强制地址族。${PLAIN}"
                return 0
            elif [[ $rc6 -eq 0 ]]; then
                echo -e "${YELLOW}○ ${name}: 当前出口仅检测到 IPv6 可用；规则本身未强制地址族。${PLAIN}"
                return 0
            fi
            echo -e "${RED}✘ ${name}: IPv4 / IPv6 出口均验证失败。${PLAIN}"
            return 1
            ;;
    esac
}

routing_app_family_management() {
    local c service family fc
    while true; do
        routing_init_state || return 1
        clear
        echo -e "${CYAN}════════════ 应用 IPv4 / IPv6 分流 ════════════${PLAIN}"
        echo "未单独指定的应用跟随全局业务出口地址族。"
        echo "已有分流规则会保留原出口，只修改其 IP 地址族；新建的地址族规则默认跟随全局默认出口。"
        echo ""
        routing_app_family_list
        echo ""
        echo " 12. 自定义域名 / IP（进入现有分流规则管理）"
        echo "  0. 返回"
        read -rp "请选择应用 [0-12]: " c
        case "$c" in
            1) service=openai ;; 2) service=netflix ;; 3) service=youtube ;; 4) service=google ;;
            5) service=telegram ;; 6) service=mytvsuper ;; 7) service=appletv ;; 8) service=tiktok ;;
            9) service=gemini ;; 10) service=claude ;; 11) service=4gtv ;;
            12) routing_rule_management; continue ;;
            0) return 0 ;;
            *) sleep 1; continue ;;
        esac

        echo ""
        echo "$(routing_service_name "$service") 地址族："
        echo "  1. 默认（跟随全局）"
        echo "  2. 仅 IPv4"
        echo "  3. 仅 IPv6"
        echo "  4. 测试当前地址族出口"
        echo "  0. 取消"
        read -rp "请选择 [0-4]: " fc
        case "$fc" in
            1) family=default ;;
            2) family=ipv4 ;;
            3) family=ipv6 ;;
            4)
                routing_app_family_test_one "$service" || true
                pause
                continue
                ;;
            0) continue ;;
            *) continue ;;
        esac
        if routing_set_app_family "$service" "$family"; then
            echo -e "${GREEN}✔ $(routing_service_name "$service") 地址族已设置为：$(routing_ip_family_label "$family")。${PLAIN}"
        fi
        pause
    done
}

routing_rule_management() {
    while true; do
        clear
        routing_list_rules
        echo ""
        echo "  1. 新增规则"
        echo "  2. 修改规则"
        echo "  3. 删除规则"
        echo "  4. 调整规则优先级"
        echo "  5. 设置全局默认出口"
        echo "  0. 返回"
        read -rp "请选择 [0-5]: " c
        case "$c" in
            1) routing_add_rule; pause ;;
            2) routing_modify_rule; pause ;;
            3) routing_delete_rule; pause ;;
            4) routing_move_rule; pause ;;
            5) routing_set_default_outbound; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

routing_show_config() {
    routing_init_state || return 1
    local def count i r
    echo -e "${CYAN}════════════════ 当前分流配置 ════════════════${PLAIN}"
    echo ""
    echo "【入口】"
    protocol_exists_singbox_tag "$TAG_SS" && echo "  SS2022                : 服务端分流 ✓" || echo "  SS2022                : 未部署"
    protocol_exists_singbox_tag "$TAG_STLS" && echo "  SS2022 + ShadowTLS     : 服务端分流 ✓" || echo "  SS2022 + ShadowTLS     : 未部署"
    xray_vless_exists && echo "  VLESS Reality          : 服务端分流 ✓" || echo "  VLESS Reality          : 未部署"
    protocol_exists_snell && echo "  Snell v5               : 官方 snell-server；服务端分流 —（请用 Surge Rules）" || echo "  Snell v5               : 未部署"
    echo ""
    echo "【默认出口】"
    def=$(jq -r '.default_outbound' "$ROUTING_FILE")
    echo "  $(routing_outbound_label "$def")"
    echo "  地址族: $(routing_ip_family_label "$(routing_global_ip_family)")"
    echo ""
    echo "【WARP】"
    if warp_proxy_ready; then echo "  Running / 127.0.0.1:$(warp_proxy_port)"; else echo "  未连接"; fi
    echo ""
    echo "【落地节点】"
    chain_list_nodes
    echo ""
    echo "【规则】"
    routing_list_rules
}

routing_test_exit_ref() {
    local ref="$1" family="${2:-default}" label out="" rc=1 url requested_ref
    requested_ref="$ref"
    ref=$(routing_resolve_outbound_ref "$ref")
    if [[ "$requested_ref" == "default" ]]; then
        label="DEFAULT → $(routing_outbound_label "$ref")"
    else
        label=$(routing_outbound_label "$ref")
    fi
    url=$(ip_echo_url_for_family "$family")
    if [[ "$ref" == "direct" ]]; then
        if [[ "$family" == "ipv4" ]]; then out=$(curl -4fsS --connect-timeout 6 --max-time 10 "$url" 2>/dev/null) && rc=0
        elif [[ "$family" == "ipv6" ]]; then out=$(curl -6fsS --connect-timeout 6 --max-time 10 "$url" 2>/dev/null) && rc=0
        else out=$(curl -fsS --connect-timeout 6 --max-time 10 "$url" 2>/dev/null) && rc=0; fi
    elif [[ "$ref" == "warp" ]]; then
        if warp_proxy_ready; then
            out=$(curl -fsS --connect-timeout 8 --max-time 15 --socks5-hostname "127.0.0.1:$(warp_proxy_port)" "$url" 2>/dev/null) && rc=0
        fi
    elif [[ "$ref" == chain:* ]]; then
        local id=${ref#chain:} node type server sport user pass
        node=$(jq -c --arg id "$id" '.chain_nodes[]? | select(.id==$id)' "$ROUTING_FILE")
        [[ -n "$node" ]] || return 1
        type=$(jq -r '.type' <<<"$node")
        case "$type" in
            socks5)
                server=$(jq -r '.server' <<<"$node"); sport=$(jq -r '.port' <<<"$node"); user=$(jq -r '.username // ""' <<<"$node"); pass=$(jq -r '.password // ""' <<<"$node")
                if [[ -n "$user" ]]; then out=$(curl -fsS --connect-timeout 8 --max-time 15 --proxy-user "${user}:${pass}" --socks5-hostname "${server}:${sport}" "$url" 2>/dev/null) && rc=0
                else out=$(curl -fsS --connect-timeout 8 --max-time 15 --socks5-hostname "${server}:${sport}" "$url" 2>/dev/null) && rc=0; fi
                ;;
            ss2022|shadowsocks)
                test_shadowsocks_node_auto "$node" "$family" && return 0 || return 1
                ;;
            *)
                return 1
                ;;
        esac
    fi
    if [[ $rc -eq 0 ]]; then echo -e "${GREEN}✔ ${label} / ${family}: ${out}${PLAIN}"; return 0; fi
    echo -e "${RED}✘ ${label} / ${family}: 测试失败${PLAIN}"; return 1
}

routing_test_effect() {
    routing_init_state || return 1
    echo -e "${CYAN}════════════════ 基础出口测试 ════════════════${PLAIN}"
    routing_test_exit_ref direct ipv4 || true
    if ip -6 route show default 2>/dev/null | grep -q default; then routing_test_exit_ref direct ipv6 || true; fi
    if warp_proxy_ready; then
        routing_test_exit_ref warp ipv4 || true
        routing_test_exit_ref warp ipv6 || true
    fi
    local count i id rule_count r ref fam key tested='|' node
    count=$(jq '.chain_nodes|length' "$ROUTING_FILE")
    i=0
    while [[ $i -lt $count ]]; do
        id=$(jq -r ".chain_nodes[$i].id" "$ROUTING_FILE")
        node=$(jq -c ".chain_nodes[$i]" "$ROUTING_FILE")
        fam=$(chain_node_effective_connect_family "$node")
        routing_test_exit_ref "chain:${id}" "$fam" || true
        i=$((i+1))
    done

    echo ""
    echo -e "${CYAN}════════════════ 规则出口验证 ════════════════${PLAIN}"
    rule_count=$(jq '.rules|length' "$ROUTING_FILE")
    if [[ $rule_count -eq 0 ]]; then
        echo "暂无特殊规则；未命中规则的流量使用全局默认出口：$(routing_outbound_label "$(jq -r '.default_outbound' "$ROUTING_FILE")")"
    else
        i=0
        while [[ $i -lt $rule_count ]]; do
            r=$(jq -c ".rules[$i]" "$ROUTING_FILE")
            ref=$(jq -r '.outbound' <<<"$r")
            fam=$(routing_effective_family "$(jq -r '.ip_family // "default"' <<<"$r")" "$ref")
            key="${ref}@${fam}"
            echo "$(jq -r '.name' <<<"$r") → $(routing_outbound_label "$ref") / $(routing_ip_family_label "$fam")"
            if [[ "$tested" != *"|${key}|"* ]]; then
                routing_test_exit_ref "$ref" "$fam" || true
                tested+="${key}|"
            else
                echo "  （同一出口/地址族已在上方验证）"
            fi
            i=$((i+1))
        done
    fi
    echo ""
    echo -e "${YELLOW}[说明] 规则出口验证会验证“目标出口 + 地址族”是否可用；服务域名匹配仍以运行时规则命中为准。${PLAIN}"
    echo -e "${YELLOW}WARP Local Proxy 为应用层代理；当前实现不保证 QUIC/UDP 经 WARP 分流。${PLAIN}"
}

# Stable IPv6-first SS2022 direct egress: verified on JP-sososo-v6.
# Embedded helper avoids extra downloads (including for private repositories).
# Only acts on sing-box and never changes WARP/system routes.
ss2022_ipv6_first_stable_helper() {
    command -v python3 >/dev/null 2>&1 || { echo "[STOP] 缺少 python3"; return 1; }
    python3 - "${1:-status}" <<'SS2022_IPV6_FIRST_STABLE_PY'
#!/usr/bin/env python3
"""vps-bootstrap SS2022 native IPv6-first, WARP-IPv4 fallback.

Runs in-process from the ss2022.sh menu. No installer, network download, node
credential access or global route manipulation. Python 3 standard library only.
"""
import copy
import datetime as dt
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess as sp
import sys
import tempfile
import time

CONF = Path("/etc/sing-box/config.json")
CORE = Path("/usr/local/bin/sing-box")
BACKUPS = Path("/var/backups/vps-bootstrap-ipv6-first")
STATE = Path("/etc/ss2022/ipv6-first-stable.json")
OLD_HELPER_RULE = {"action": "resolve", "server": "local-dns", "strategy": "prefer_ipv6"}
SERVICE = "sing-box"


def run(args, timeout=20):
    try:
        return sp.run(args, capture_output=True, text=True, timeout=timeout, check=False)
    except sp.TimeoutExpired:
        return sp.CompletedProcess(args, 124, "", "timeout")


def stop(message):
    raise RuntimeError(message)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def ip_family(raw):
    try:
        return "IPv" + str(ipaddress.ip_address(raw.strip()).version)
    except ValueError:
        return "ERROR"


def service_active():
    return run(["systemctl", "is-active", "--quiet", SERVICE]).returncode == 0


def load_config():
    if not CONF.is_file() or not CORE.is_file():
        stop("未安装 sing-box 或缺少原配置，未修改")
    conf = json.loads(CONF.read_text(encoding="utf-8"))
    if not isinstance(conf, dict):
        stop("sing-box JSON 配置结构异常，未修改")
    return conf


def direct_entry(conf):
    outs = conf.get("outbounds")
    if not isinstance(outs, list):
        stop("outbounds 缺失或不是数组，未修改")
    hits = [item for item in outs if isinstance(item, dict) and
            item.get("type") == "direct" and item.get("tag") == "direct"]
    if len(hits) != 1:
        stop("未找到唯一 direct 出站，拒绝修改自定义结构")
    direct = hits[0]
    if any(k in direct for k in ("detour", "inet4_bind_address", "inet6_bind_address",
                                "bind_interface", "routing_mark")):
        stop("direct 出站存在自定义绑定/路由，拒绝覆盖")
    if direct.get("domain_strategy") not in (None, "prefer_ipv6"):
        stop("direct 已设置其他地址族策略，拒绝覆盖")
    return direct


def network_check():
    if not shutil.which("curl") or not shutil.which("ip"):
        stop("缺少 curl/ip，未修改")
    if run(["ip", "-6", "route", "get", "2606:4700:4700::1111"]).returncode:
        stop("没有可用的原生 IPv6 路由，未修改")
    for fam, expected in (("-6", "off"), ("-4", "on")):
        result = run(["curl", fam, "--noproxy", "*", "-fsS", "--connect-timeout", "5",
                      "--max-time", "12", "https://www.cloudflare.com/cdn-cgi/trace"], 16)
        if result.returncode or ("warp=" + expected) not in result.stdout.splitlines():
            stop("IPv6 原生 / IPv4 WARP 实测不符合预期，未修改系统路由")
    print("PASS: IPv6 原生 + WARP IPv4 系统出口")


def pick_port():
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def check_config(path):
    result = run([str(CORE), "check", "-c", str(path)], 22)
    return result.returncode == 0, (result.stderr or result.stdout)[-500:]


def run_trial(original, new_strategy):
    """Isolated localhost SOCKS instance, without production inbound/secrets."""
    port = pick_port()
    test = {
        "log": {"level": "warn"},
        "dns": copy.deepcopy(original.get("dns", {})),
        "route": {"final": "direct"},
        "inbounds": [{"type": "socks", "tag": "ipv6-first-test",
                      "listen": "127.0.0.1", "listen_port": port}],
        "outbounds": [{"type": "direct", "tag": "direct"}]
    }
    if new_strategy:
        test["outbounds"][0]["domain_strategy"] = "prefer_ipv6"
    else:
        rules = original.get("route", {}).get("rules", [])
        if isinstance(rules, list) and OLD_HELPER_RULE in rules:
            test["route"]["rules"] = [copy.deepcopy(OLD_HELPER_RULE)]
    with tempfile.TemporaryDirectory(prefix="ss2022-ipv6-first-ab-") as root:
        config = Path(root) / "isolated.json"
        log_file = Path(root) / "service.log"
        config.write_text(json.dumps(test, ensure_ascii=False, indent=2) + "\n")
        valid, error = check_config(config)
        if not valid:
            stop("独立候选配置不兼容当前 sing-box：" + error)
        with log_file.open("w+") as handle:
            proc = sp.Popen([str(CORE), "run", "-c", str(config)],
                            stdin=sp.DEVNULL, stdout=handle, stderr=sp.STDOUT)
            try:
                ready = False
                for _ in range(40):
                    if proc.poll() is not None:
                        break
                    try:
                        with socket.create_connection(("127.0.0.1", port), timeout=.2):
                            ready = True
                            break
                    except OSError:
                        time.sleep(.15)
                if not ready:
                    handle.flush()
                    handle.seek(0)
                    stop("独立测试实例启动失败：" + handle.read()[-400:])
                result = {}
                for label, url in (("dual", "https://api64.ipify.org"),
                                   ("ipv4only", "https://api4.ipify.org")):
                    reply = run(["curl", "-fsS", "--noproxy", "",
                                 "--connect-timeout", "5", "--max-time", "12",
                                 "--proxy", f"socks5h://127.0.0.1:{port}", url], 16)
                    result[label] = ip_family(reply.stdout) if reply.returncode == 0 else "ERROR"
                return result
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=5)
                    except sp.TimeoutExpired:
                        proc.kill()
                        proc.wait(timeout=3)


def build_candidate(original):
    target = copy.deepcopy(original)
    direct_entry(target)["domain_strategy"] = "prefer_ipv6"
    route = target.get("route")
    if isinstance(route, dict) and isinstance(route.get("rules"), list):
        # Remove exactly the obsolete rule created by our earlier helper;
        # leave all other user routing rules untouched.
        route["rules"] = [r for r in route["rules"] if r != OLD_HELPER_RULE]
    return target


def atomic_write(path, raw):
    stat = path.stat()
    fd, tmp = tempfile.mkstemp(prefix=".ss2022-ipv6-first-", dir=path.parent)
    try:
        os.fchmod(fd, stat.st_mode & 0o7777)
        os.fchown(fd, stat.st_uid, stat.st_gid)
        with os.fdopen(fd, "wb") as output:
            output.write(raw)
            output.flush()
            os.fsync(output.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)


def write_private(path, data):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with path.open("xb") as file:
        file.write(data)
    path.chmod(0o600)


def version():
    return run([str(CORE), "version"]).stdout.splitlines()[:1]


def status():
    if not CONF.is_file() or not CORE.is_file():
        print("状态: 未安装 sing-box")
        return 0
    conf = load_config()
    print("sing-box:", version())
    print("服务:", "Running" if service_active() else "Stopped")
    outs = conf.get("outbounds", [])
    direct = [x for x in outs if isinstance(x, dict) and
              x.get("type") == "direct" and x.get("tag") == "direct"]
    current = direct[0].get("domain_strategy", "default") if len(direct) == 1 else "UNKNOWN"
    print("SS2022 direct 出站:", current)
    print("策略: IPv6 优先 / IPv4-only 走系统路由" if current == "prefer_ipv6"
          else "策略: 未启用本功能或存在自定义配置")
    print("菜单备份:", str(STATE) if STATE.exists() else "无（可能由外部脚本配置）")
    return 0


def precheck():
    if os.geteuid() != 0:
        stop("需要 root")
    conf = load_config()
    direct_entry(conf)
    if not service_active():
        stop("sing-box 服务未运行")
    if Path("/etc/ss2022/routing.json").is_file():
        routing = json.loads(Path("/etc/ss2022/routing.json").read_text())
        if routing.get("global_ip_family", "default") != "default":
            stop("工具箱全局地址族不是 default；请先改回默认（不能强制 IPv4/IPv6）")
    network_check()
    candidate = build_candidate(conf)
    with tempfile.TemporaryDirectory(prefix="ss2022-ipv6-validate-", dir=CONF.parent) as folder:
        path = Path(folder) / "candidate.json"
        path.write_text(json.dumps(candidate, ensure_ascii=False, indent=2) + "\n")
        valid, error = check_config(path)
        if not valid:
            stop("正式候选配置语法检查失败（当前核心可能不支持此参数）：" + error)
    baseline = run_trial(conf, False)
    test = run_trial(conf, True)
    print("A/B: 当前规则", baseline, " / IPv6-first 候选", test)
    if test.get("dual") != "IPv6" or test.get("ipv4only") != "IPv4":
        stop("候选实例未同时通过双栈 IPv6 / IPv4-only IPv4，未修改")
    return conf, candidate


def enable():
    original = CONF.read_bytes() if CONF.is_file() else b""
    config = load_config()
    direct = direct_entry(config)
    if direct.get("domain_strategy") == "prefer_ipv6":
        print("STABLE_BASELINE: 该 VPS 已启用 IPv6 优先；没有修改配置或重启服务")
        return 0
    if STATE.exists():
        stop("已有菜单历史启用记录，且当前策略不匹配；请先人工核对原配置，拒绝覆盖旧备份")
    old_config, candidate = precheck()
    if CONF.read_bytes() != original:
        stop("正式配置在预检期间已变化")
    new_bytes = (json.dumps(candidate, ensure_ascii=False, indent=2) + "\n").encode()
    if original == new_bytes:
        print("STABLE_BASELINE: 已是目标配置")
        return 0
    now = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
    backup = BACKUPS / ("menu-" + now + ".json")
    write_private(backup, original)
    applied = False
    try:
        atomic_write(CONF, new_bytes)
        applied = True
        restart = run(["systemctl", "restart", SERVICE], 40)
        time.sleep(2)
        if restart.returncode or not service_active():
            stop("sing-box 重启失败")
        network_check()
        # Mark only successful menu-managed changes; preserve existing backups.
        write_private(STATE, json.dumps({
            "backup": str(backup), "applied_sha256": sha(new_bytes)
        }, ensure_ascii=False).encode())
        print("APPLY_SUCCESS: SS2022 默认直连 IPv6 优先，IPv4-only 经系统 WARP")
        print("BACKUP:", backup)
        print("提示: 特殊分流规则仍按各自显式设置执行")
        return 0
    except Exception:
        if applied:
            print("ROLLBACK: 正在恢复原始 sing-box 配置")
            atomic_write(CONF, original)
            r = run(["systemctl", "restart", SERVICE], 40)
            print("ROLLBACK_PASS" if r.returncode == 0 and service_active()
                  else "ROLLBACK_NEEDS_MANUAL_REVIEW")
        raise


def rollback():
    if not STATE.is_file():
        stop("本菜单未保存回滚记录；不会覆盖手动创建的稳定基线")
    info = json.loads(STATE.read_text())
    backup = Path(info.get("backup", ""))
    if not str(backup).startswith(str(BACKUPS) + os.sep) or not backup.is_file():
        stop("备份文件缺失或路径不受管理，拒绝恢复")
    if sha(CONF.read_bytes()) != info.get("applied_sha256"):
        stop("正式配置已被其他操作更新，为避免覆盖分流变化，不自动回滚")
    old = backup.read_bytes()
    with tempfile.TemporaryDirectory(prefix="ss2022-ipv6-rollback-", dir=CONF.parent) as folder:
        check_path = Path(folder) / "original.json"
        check_path.write_bytes(old)
        valid, error = check_config(check_path)
        if not valid:
            stop("历史备份与当前核心不兼容，拒绝恢复：" + error)
    latest = CONF.read_bytes()
    try:
        atomic_write(CONF, old)
        r = run(["systemctl", "restart", SERVICE], 40)
        time.sleep(2)
        if r.returncode or not service_active():
            stop("恢复原配置后 sing-box 未启动")
    except Exception:
        atomic_write(CONF, latest)
        run(["systemctl", "restart", SERVICE], 40)
        raise
    STATE.unlink()
    print("RESTORE_SUCCESS: 已恢复菜单启用前 sing-box 配置")
    print("历史备份保留:", backup)
    return 0


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else "status"
    if action == "status":
        return status()
    if action == "precheck":
        precheck()
        print("PRECHECK_PASS: 未修改正式配置或重启服务")
        return 0
    if action == "enable":
        return enable()
    if action == "rollback":
        return rollback()
    stop("有效命令: status | precheck | enable | rollback")


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:
        print("STOP:", exc, file=sys.stderr)
        sys.exit(1)
SS2022_IPV6_FIRST_STABLE_PY
}
# Launch fscarmen's maintained upstream WARP IPv4 interface (NOT Cloudflare Local Proxy).
# On an IPv6-only VPS, leave native IPv6 in place and add only WARP IPv4.
# External installer owns its own files, services, DNS and routes. We do not
# implement, modify or override its lifecycle.
ss2022_fscarmen_warp_ipv4() {
    local src="https://gitlab.com/fscarmen/warp/-/raw/main/menu.sh" tmp output rc=0
    if [[ "$PLATFORM_PKG" != "apt" || "$PLATFORM_INIT" != "systemd" ]]; then
        echo "[STOP] 此菜单目前只对 Debian / Ubuntu + systemd 开放。"
        return 1
    fi
    [[ "$EUID" == 0 ]] || { echo "[STOP] 需要 root 权限。"; return 1; }
    for tool in curl ip bash sha256sum; do
        command -v "$tool" >/dev/null 2>&1 || { echo "[STOP] 缺少依赖: $tool"; return 1; }
    done
    if ! ip -6 route get 2606:4700:4700::1111 >/dev/null 2>&1 ||
       ! curl -6fsS --noproxy '*' --connect-timeout 5 --max-time 12 \
            https://www.cloudflare.com/cdn-cgi/trace >/dev/null; then
        echo "[STOP] 原生 IPv6 HTTPS 未通过。为避免 SSH/代理断联，不运行上游安装。"
        return 1
    fi
    output=$(curl -4fsS --noproxy '*' --connect-timeout 4 --max-time 10 \
        https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
    if grep -qx 'warp=on' <<<"$output"; then
        echo "PASS: 系统 IPv4 已经是 WARP 出口；无需重复安装。"
        echo "提示：可以返回本菜单执行“查看状态”或“启用 SS2022 IPv6 优先”。"
        return 0
    fi
    if command -v warp-cli >/dev/null 2>&1 || command -v warp-svc >/dev/null 2>&1; then
        echo "[STOP] 检测到 Cloudflare 官方 WARP Client，先通过原有菜单检查/卸载，"
        echo "       避免其路由与 fscarmen WireGuard WARP 冲突；本次未修改系统。"
        return 1
    fi
    if [[ -e /etc/wireguard/warp.conf ]] || command -v warp >/dev/null 2>&1; then
        echo "[STOP] 检测到现有 fscarmen/WARP 组件，但当前 IPv4 尚未通过 WARP 校验。"
        echo "       请先使用本菜单的“fscarmen 官方管理菜单”检查，不直接覆盖。"
        return 1
    fi
    if [[ -n "$(ip -4 route show default 2>/dev/null)" ]]; then
        echo "[STOP] 已存在 IPv4 默认路由，拒绝覆盖已有出口；请人工确认后再操作。"
        return 1
    fi
    echo "来源: $src"
    echo "模式: bash menu.sh 4（只添加系统 WARP IPv4，保留原生 IPv6）"
    echo "注意：第三方脚本可能修改系统路由、DNS，并安装软件/后台任务。"
    echo "请确认 VPS 厂商控制台可用于断网恢复；本工具不会自动卸载第三方 WARP。"
    tmp=$(mktemp /tmp/ss2022-fscarmen-warp.XXXXXX) || return 1
    if ! curl -fsSL --retry 2 --connect-timeout 10 --max-time 90 "$src" -o "$tmp"; then
        echo "[STOP] 上游脚本下载失败，未执行。"
        rm -f "$tmp"
        return 1
    fi
    if ! grep -Eiq 'fscarmen|wgcf' "$tmp" || ! bash -n "$tmp"; then
        echo "[STOP] 下载内容未通过上游脚本身份特征/语法预检，已拒绝执行。"
        rm -f "$tmp"
        return 1
    fi
    echo "上游脚本 SHA256: $(sha256sum "$tmp" | awk '{print $1}')"
    local yes
    read -rp "确认授权执行 fscarmen 上游脚本并添加 WARP IPv4？输入 YES: " yes || { rm -f "$tmp"; return 1; }
    if [[ "$yes" != YES ]]; then
        rm -f "$tmp"
        echo "已取消；未运行第三方脚本。"
        return 0
    fi
    # Upstream is run in its own process; never source it into ss2022.
    bash "$tmp" 4 || rc=$?
    rm -f "$tmp"
    if (( rc != 0 )); then
        echo "[WARN] fscarmen 返回非零状态 ($rc)，未自动修改或回滚上游路由。"
        return "$rc"
    fi
    output=$(curl -4fsS --noproxy '*' --connect-timeout 5 --max-time 15 \
        https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
    if ! grep -qx 'warp=on' <<<"$output"; then
        echo "[WARN] 上游脚本执行完毕，但 WARP IPv4 尚未通过 HTTPS 校验。"
        echo "       请使用 fscarmen 官方菜单检查；不要立即切换 SS2022。"
        return 1
    fi
    output=$(curl -6fsS --noproxy '*' --connect-timeout 5 --max-time 15 \
        https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)
    if ! grep -qx 'warp=off' <<<"$output"; then
        echo "[WARN] 不能确认 IPv6 仍是原生出口，请检查 fscarmen 配置。"
        return 1
    fi
    echo "PASS: fscarmen 系统 WARP IPv4 + 原生 IPv6 均已通过。"
    echo "下一步：返回当前菜单选择“一键启用 SS2022 IPv6 优先”。"
}
ss2022_fscarmen_warp_manage() {
    local warpbin
    if [[ "$PLATFORM_PKG" != "apt" || "$PLATFORM_INIT" != "systemd" ]]; then
        echo "[STOP] 此入口目前仅支持 Debian / Ubuntu + systemd。"
        return 1
    fi
    warpbin=$(type -P warp || true)
    if [[ -z "$warpbin" || ! -f /etc/wireguard/warp.conf ]]; then
        echo "[提示] 未检测到已安装的 fscarmen 系统 WARP；请先选“一键安装”。"
        return 1
    fi
    echo "即将进入 fscarmen 原生管理菜单：$warpbin"
    echo "注意：上游菜单中的卸载/全局/双栈选项可能影响路由、DNS 和 SSH。"
    local yes
    read -rp "确认进入上游管理菜单？输入 YES: " yes || return 1
    [[ "$yes" == YES ]] || return 0
    "$warpbin"
}

ss2022_ipv6_first_stable_menu() {
    local c yes
    if platform_is_alpine; then
        platform_feature_unavailable "SS2022 原生 IPv6 优先 + WARP IPv4 补全（systemd）"
        pause
        return
    fi
    while true; do
        clear
        echo -e "${CYAN}══════ SS2022 出站 IPv6 优先 · 稳定基线 ══════${PLAIN}"
        echo "适用：sing-box direct 出站 / 原生 IPv6 + 系统级 WARP IPv4"
        echo "说明：先由 fscarmen 官方脚本补全系统 IPv4，再启用 sing-box IPv6 优先。"
        echo "1. 查看当前策略状态（只读）"
        echo "2. 预检与独立 A/B 出口验证（只读）"
        echo "3. fscarmen 一键安装系统 WARP IPv4（官方上游）"
        echo "4. fscarmen WARP 官方管理菜单（已安装时）"
        echo "5. 一键启用 SS2022 IPv6 优先（验证通过后才应用）"
        echo "6. 恢复菜单启用前配置（需要菜单创建的备份）"
        echo "0. 返回"
        read -rp "请选择 [0-6]: " c || return
        case "$c" in
            1) ss2022_ipv6_first_stable_helper status; pause ;;
            2) ss2022_ipv6_first_stable_helper precheck; pause ;;
            3) ss2022_fscarmen_warp_ipv4; pause ;;
            4) ss2022_fscarmen_warp_manage; pause ;;
            5)
                echo "注意：仅当核心配置检查和双栈实测通过后才会重启 sing-box。"
                echo "使用独立临时 SOCKS 端口测试；正式服务可能短暂重连。"
                read -rp "确定启用？输入 YES: " yes || return
                [[ "$yes" == YES ]] && ss2022_ipv6_first_stable_helper enable
                pause ;;
            6)
                read -rp "确认从菜单备份恢复 sing-box？输入 YES: " yes || return
                [[ "$yes" == YES ]] && ss2022_ipv6_first_stable_helper rollback
                pause ;;
            0) return ;;
            *) echo "输入无效" ;;
        esac
    done
}

routing_management() {
    while true; do
        clear
        routing_init_state || return
        local def count rules warp_state="未连接"
        def=$(jq -r '.default_outbound' "$ROUTING_FILE")
        count=$(jq '.chain_nodes|length' "$ROUTING_FILE")
        rules=$(jq '.rules|length' "$ROUTING_FILE")
        warp_proxy_ready && warp_state="Running"
        echo -e "${CYAN}════════════════════ 分流管理 ════════════════════${PLAIN}"
        echo "服务端分流适用：SS2022 / SS2022+ShadowTLS / VLESS Reality"
        echo "Snell v5：保持官方 snell-server，分流请使用 Surge Rules"
        echo ""
        echo "默认出口 : $(routing_outbound_label "$def")"
        echo "地址族   : $(routing_ip_family_label "$(routing_global_ip_family)")"
        if [[ "$warp_state" == "Running" ]]; then
            warp_detect_direct_profile
            echo "WARP     : ${warp_state} / $(warp_profile_label "$WARP_PROFILE")"
        else
            echo "WARP     : ${warp_state}"
        fi
        echo "落地节点 : ${count} 个"
        echo "规则     : ${rules} 条"
        echo ""
        echo "  1. WARP Local Proxy 管理（旧 SOCKS 链式模式）"
        echo "  2. 落地节点管理"
        echo "  3. 分流规则管理"
        echo "  4. 查看当前分流配置"
        echo "  5. 测试分流效果"
        echo "  6. SS2022 IPv6 优先 / WARP IPv4 补全（稳定基线）"
        echo "  0. 返回"
        echo -e "${CYAN}══════════════════════════════════════════════════${PLAIN}"
        read -rp "请选择 [0-6]: " c
        case "$c" in
            1) warp_management ;;
            2) chain_management ;;
            3) routing_rule_management ;;
            4) routing_show_config; pause ;;
            5) routing_test_effect; pause ;;
            6) ss2022_ipv6_first_stable_menu ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

# ==============================================================================
# [10] Realm L4 端口转发
# ==============================================================================

ensure_realm_user() {
    ensure_managed_system_user "$REALM_USER" "$REALM_GROUP" "$REALM_USER_MARKER" "$REALM_GROUP_MARKER"
}
write_realm_service() {
    ensure_realm_user || return 1
    mkdir -p "$(dirname "$REALM_CONF")" "$(dirname "$REALM_BIN")" || return 1
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        cat > "$REALM_SERVICE" <<SERVICE
[Unit]
Description=ss2022.sh managed Realm L4 forwarding service
Documentation=https://github.com/zhboner/realm
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=${REALM_USER}
Group=${REALM_GROUP}
ExecStart=${REALM_BIN} -c ${REALM_CONF}
Restart=on-failure
RestartSec=3s
LimitNOFILE=1048576
UMask=0077
NoNewPrivileges=true
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK

[Install]
WantedBy=multi-user.target
SERVICE
        service_daemon_reload || return 1
        return 0
    fi
    mkdir -p /var/log/ss2022 || return 1
    touch "$REALM_OPENRC_LOG" || return 1
    chown "$REALM_USER:$REALM_GROUP" "$REALM_OPENRC_LOG" || return 1
    chmod 640 "$REALM_OPENRC_LOG"
    cat > "$REALM_OPENRC_SERVICE" <<SERVICE
#!/sbin/openrc-run
description="vps-bootstrap Realm L4 forwarding"
command="$REALM_BIN"
command_args="-c $REALM_CONF"
command_user="$REALM_USER:$REALM_GROUP"
supervisor="supervise-daemon"
pidfile="$REALM_OPENRC_PID"
output_log="$REALM_OPENRC_LOG"
error_log="$REALM_OPENRC_LOG"
respawn_delay=3
respawn_max=0
umask=0077

depend() {
    need net
    use dns
}
SERVICE
    chmod 755 "$REALM_OPENRC_SERVICE"
    return 0
}
forwarding_init_state() {
    mkdir -p "$STATE_DIR" || return 1
    chmod 700 "$STATE_DIR"
    if [[ ! -f "$FORWARDING_FILE" ]]; then
        cat > "$FORWARDING_FILE" <<'EOF'
{
  "version": 1,
  "rules": []
}
EOF
        chmod 600 "$FORWARDING_FILE"
        return 0
    fi

    if ! jq -e 'type=="object" and ((.rules // [])|type=="array")' "$FORWARDING_FILE" >/dev/null 2>&1; then
        echo -e "${RED}[错误] ${FORWARDING_FILE} 格式损坏，请先备份后修复。${PLAIN}"
        return 1
    fi

    local tmp=""
    tmp=$(mktemp "${STATE_DIR}/forwarding.json.tmp.XXXXXX") || return 1
    if ! jq '.version=(.version // 1) | .rules=(.rules // [])' "$FORWARDING_FILE" > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$FORWARDING_FILE"
    chmod 600 "$FORWARDING_FILE"
}

realm_asset_name() {
    case "$(uname -m)" in
        x86_64|amd64) echo "realm-x86_64-unknown-linux-musl.tar.gz" ;;
        aarch64|arm64) echo "realm-aarch64-unknown-linux-musl.tar.gz" ;;
        *) return 1 ;;
    esac
}

realm_fetch_asset_metadata() {
    local asset="$1" api tmp expected url
    api="https://api.github.com/repos/zhboner/realm/releases/tags/v${REALM_VERSION}"
    tmp=$(mktemp /tmp/ss2022-realm-meta.XXXXXX) || return 1

    if ! curl -fsSL --retry 2 --connect-timeout 10 --max-time 30 \
        -H 'Accept: application/vnd.github+json' "$api" -o "$tmp"; then
        rm -f "$tmp"
        return 1
    fi

    url=$(jq -r --arg a "$asset" '.assets[]? | select(.name==$a) | .browser_download_url // empty' "$tmp" | head -n1)
    expected=$(jq -r --arg a "$asset" '.assets[]? | select(.name==$a) | .digest // empty' "$tmp" | head -n1)
    rm -f "$tmp"

    expected=${expected#sha256:}
    [[ -n "$url" && "$expected" =~ ^[0-9a-fA-F]{64}$ ]] || return 1
    printf '%s\t%s\n' "$url" "$expected"
}

install_realm_core() {
    install_dependencies || return 1

    local asset="" metadata="" url="" expected="" archive="" actual="" tmpdir="" src="" download_url=""
    asset=$(realm_asset_name) || {
        echo -e "${RED}[错误] Realm 当前仅支持 x86_64 / aarch64 Linux。${PLAIN}"
        return 1
    }

    echo -e "${YELLOW}>> 获取 Realm v${REALM_VERSION} 官方 Release 校验信息...${PLAIN}"
    metadata=$(realm_fetch_asset_metadata "$asset") || {
        echo -e "${RED}[错误] 无法从 GitHub 官方 Release 获取 ${asset} 的 SHA256 digest，拒绝不校验安装。${PLAIN}"
        return 1
    }
    url=${metadata%%$'\t'*}
    expected=${metadata#*$'\t'}

    archive="/tmp/ss2022-${asset}"
    rm -f "$archive"
    local sources=(
        "$url"
        "https://ghproxy.net/${url}"
        "https://gh-proxy.com/${url}"
        "https://ghps.cc/${url}"
    )

    local ok=0
    for download_url in "${sources[@]}"; do
        echo -e "   尝试下载: ${CYAN}${download_url}${PLAIN}"
        rm -f "$archive"
        if ! curl -fL --retry 2 --retry-delay 1 --connect-timeout 10 --max-time 120 "$download_url" -o "$archive"; then
            echo -e "${YELLOW}   下载失败，尝试下一个源。${PLAIN}"
            continue
        fi
        actual=$(sha256sum "$archive" | awk '{print $1}')
        if [[ "${actual,,}" != "${expected,,}" ]]; then
            echo -e "${RED}   SHA256 校验失败，拒绝安装。${PLAIN}"
            echo "   期望: $expected"
            echo "   实际: $actual"
            continue
        fi
        if ! tar -tzf "$archive" >/dev/null 2>&1; then
            echo -e "${RED}   Realm 压缩包结构无效。${PLAIN}"
            continue
        fi
        if tar -tzf "$archive" | grep -Eq '(^/|(^|/)\.\.(/|$))'; then
            echo -e "${RED}   Realm 压缩包包含不安全路径，拒绝解压。${PLAIN}"
            continue
        fi
        ok=1
        break
    done
    [[ $ok -eq 1 ]] || { rm -f "$archive"; return 1; }

    tmpdir=$(mktemp -d /tmp/ss2022-realm-install.XXXXXX) || { rm -f "$archive"; return 1; }
    tar -xzf "$archive" -C "$tmpdir" || { rm -rf "$tmpdir" "$archive"; return 1; }
    src=$(find "$tmpdir" -type f -name realm -perm -u+x -print -quit 2>/dev/null || true)
    if [[ -z "$src" ]]; then
        src=$(find "$tmpdir" -type f -name realm -print -quit 2>/dev/null || true)
    fi
    [[ -n "$src" ]] || {
        echo -e "${RED}[错误] Realm 压缩包中未找到二进制。${PLAIN}"
        rm -rf "$tmpdir" "$archive"
        return 1
    }

    mkdir -p "$(dirname "$REALM_BIN")"
    install -m 0755 "$src" "$REALM_BIN" || { rm -rf "$tmpdir" "$archive"; return 1; }
    rm -rf "$tmpdir" "$archive"

    local installed_version=""
    installed_version=$("$REALM_BIN" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || true)
    if [[ "$installed_version" != "$REALM_VERSION" ]]; then
        echo -e "${RED}[错误] Realm 安装后版本校验失败：期望 ${REALM_VERSION}，实际 ${installed_version:-未知}。${PLAIN}"
        rm -f "$REALM_BIN"
        return 1
    fi

    if platform_is_alpine; then
        command -v setcap >/dev/null 2>&1 || { echo -e "${RED}[错误] Alpine 缺少 setcap。${PLAIN}"; return 1; }
        setcap cap_net_bind_service=+ep "$REALM_BIN" || { echo -e "${RED}[错误] 无法为 Realm 设置低端口 capability。${PLAIN}"; return 1; }
        "$REALM_BIN" --version >/dev/null 2>&1 || { echo -e "${RED}[错误] Realm 设置 capability 后无法执行。${PLAIN}"; return 1; }
    fi
    write_realm_service || return 1
    echo -e "${GREEN}✔ Realm v${REALM_VERSION} 已安装并通过 SHA256/版本校验。${PLAIN}"
}

forwarding_format_host_port() {
    local host="$1" port="$2"
    host=${host#[}
    host=${host%]}
    if [[ "$host" == *:* ]]; then
        printf '[%s]:%s' "$host" "$port"
    else
        printf '%s:%s' "$host" "$port"
    fi
}

forwarding_network_json() {
    local proto="$1" ipv6_only="${2:-false}"
    case "$proto" in
        tcp) jq -nc --argjson v6 "$ipv6_only" '{no_tcp:false,use_udp:false,ipv6_only:$v6}' ;;
        udp) jq -nc --argjson v6 "$ipv6_only" '{no_tcp:true,use_udp:true,ipv6_only:$v6}' ;;
        both) jq -nc --argjson v6 "$ipv6_only" '{no_tcp:false,use_udp:true,ipv6_only:$v6}' ;;
        *) return 1 ;;
    esac
}

realm_build_config_from_state() {
    local state="$1" out="$2"
    [[ -f "$state" ]] || return 1

    local endpoints='[]' rule="" id="" type="" family="" proto="" host=""
    local lport="" rport="" lstart="" lend="" rstart="" p="" rp=""
    local remote="" network="" ep="" listen=""
    while IFS= read -r rule; do
        [[ -n "$rule" ]] || continue
        id=$(jq -r '.id' <<<"$rule")
        type=$(jq -r '.type' <<<"$rule")
        family=$(jq -r '.listen_family' <<<"$rule")
        proto=$(jq -r '.protocol' <<<"$rule")
        host=$(jq -r '.remote_host' <<<"$rule")

        if [[ "$type" == "single" ]]; then
            lstart=$(jq -r '.listen_port' <<<"$rule")
            lend="$lstart"
            rstart=$(jq -r '.remote_port' <<<"$rule")
        else
            lstart=$(jq -r '.listen_start' <<<"$rule")
            lend=$(jq -r '.listen_end' <<<"$rule")
            rstart=$(jq -r '.remote_start' <<<"$rule")
        fi

        p="$lstart"
        while [[ "$p" -le "$lend" ]]; do
            rp=$((rstart + p - lstart))
            remote=$(forwarding_format_host_port "$host" "$rp")

            case "$family" in
                ipv4)
                    listen="0.0.0.0:${p}"
                    network=$(forwarding_network_json "$proto" false) || return 1
                    ep=$(jq -nc --arg l "$listen" --arg r "$remote" --argjson n "$network" --arg id "$id" \
                        '{listen:$l,remote:$r,network:$n}')
                    endpoints=$(jq -nc --argjson a "$endpoints" --argjson e "$ep" '$a + [$e]')
                    ;;
                ipv6)
                    listen="[::]:${p}"
                    network=$(forwarding_network_json "$proto" true) || return 1
                    ep=$(jq -nc --arg l "$listen" --arg r "$remote" --argjson n "$network" --arg id "$id" \
                        '{listen:$l,remote:$r,network:$n}')
                    endpoints=$(jq -nc --argjson a "$endpoints" --argjson e "$ep" '$a + [$e]')
                    ;;
                dual)
                    # Realm 官方语义：[::]:port + ipv6_only=false 会同时接受 IPv6 与 IPv4-mapped IPv6，
                    # 因此双栈只生成一个 endpoint，避免同端口重复 bind。
                    listen="[::]:${p}"
                    network=$(forwarding_network_json "$proto" false) || return 1
                    ep=$(jq -nc --arg l "$listen" --arg r "$remote" --argjson n "$network" --arg id "$id" \
                        '{listen:$l,remote:$r,network:$n}')
                    endpoints=$(jq -nc --argjson a "$endpoints" --argjson e "$ep" '$a + [$e]')
                    ;;
                *) return 1 ;;
            esac
            p=$((p+1))
        done
    done < <(jq -c '.rules[]?' "$state")

    jq -n --argjson eps "$endpoints" '{
      log:{level:"warn",output:"stdout"},
      network:{
        no_tcp:false,
        use_udp:false,
        tcp_timeout:5,
        udp_timeout:30,
        tcp_keepalive:15,
        tcp_keepalive_probe:3
      },
      endpoints:$eps
    }' > "$out"
    jq -e '.endpoints|type=="array"' "$out" >/dev/null 2>&1
}

forwarding_rule_interval() {
    local rule="$1"
    if [[ "$(jq -r '.type' <<<"$rule")" == "single" ]]; then
        printf '%s %s\n' "$(jq -r '.listen_port' <<<"$rule")" "$(jq -r '.listen_port' <<<"$rule")"
    else
        printf '%s %s\n' "$(jq -r '.listen_start' <<<"$rule")" "$(jq -r '.listen_end' <<<"$rule")"
    fi
}

forwarding_state_port_conflict() {
    local start="$1" end="$2" exclude_id="${3:-}" rule="" s="" e=""
    while IFS= read -r rule; do
        [[ -n "$rule" ]] || continue
        [[ -n "$exclude_id" && "$(jq -r '.id' <<<"$rule")" == "$exclude_id" ]] && continue
        read -r s e < <(forwarding_rule_interval "$rule")
        if (( start <= e && end >= s )); then
            return 0
        fi
    done < <(jq -c '.rules[]?' "$FORWARDING_FILE")
    return 1
}

forwarding_os_port_conflict_range() {
    local start="$1" end="$2" allowed_pid=""
    allowed_pid=$(service_main_pid "$REALM_SERVICE_NAME" 2>/dev/null || true)
    local p lines conflicts
    lines=$(ss -H -lntup 2>/dev/null || true)
    p="$start"
    while [[ "$p" -le "$end" ]]; do
        conflicts=$(printf '%s\n' "$lines" | awk -v p="$p" '
          {
            addr=$5; n=split(addr,a,":");
            if (a[n] == p) print
          }')
        if [[ -n "$conflicts" && "$allowed_pid" =~ ^[0-9]+$ && "$allowed_pid" -gt 0 ]]; then
            conflicts=$(printf '%s\n' "$conflicts" | grep -v "pid=${allowed_pid}," || true)
        fi
        if [[ -n "$conflicts" ]]; then
            echo -e "${RED}[错误] 端口 ${p} 已被其他进程占用：${PLAIN}"
            printf '%s\n' "$conflicts"
            return 0
        fi
        p=$((p+1))
    done
    return 1
}

forwarding_apply_state_candidate() {
    local candidate="$1" cfg_tmp="" state_backup="" cfg_backup="" old_count=0 new_count=0
    [[ -f "$candidate" ]] || return 1
    jq -e 'type=="object" and (.rules|type=="array")' "$candidate" >/dev/null 2>&1 || {
        rm -f "$candidate"
        return 1
    }

    new_count=$(jq '.rules|length' "$candidate")
    if [[ "$new_count" -gt 0 && ! -x "$REALM_BIN" ]]; then
        install_realm_core || { rm -f "$candidate"; return 1; }
    fi
    [[ "$new_count" -eq 0 ]] || write_realm_service || { rm -f "$candidate"; return 1; }

    mkdir -p /etc/ss2022-realm || { rm -f "$candidate"; return 1; }
    cfg_tmp=$(mktemp "/etc/ss2022-realm/config.json.tmp.XXXXXX") || { rm -f "$candidate"; return 1; }
    if ! realm_build_config_from_state "$candidate" "$cfg_tmp"; then
        rm -f "$candidate" "$cfg_tmp"
        echo -e "${RED}[错误] Realm 配置生成失败。${PLAIN}"
        return 1
    fi

    state_backup=$(mktemp "${STATE_DIR}/forwarding.rollback.XXXXXX") || { rm -f "$candidate" "$cfg_tmp"; return 1; }
    cp -a "$FORWARDING_FILE" "$state_backup" || { rm -f "$candidate" "$cfg_tmp" "$state_backup"; return 1; }
    old_count=$(jq '.rules|length' "$state_backup" 2>/dev/null || echo 0)

    mkdir -p "$(dirname "$REALM_CONF")"
    if [[ -f "$REALM_CONF" ]]; then
        cfg_backup=$(mktemp "/etc/ss2022-realm/config.rollback.XXXXXX") || { rm -f "$candidate" "$cfg_tmp" "$state_backup"; return 1; }
        cp -a "$REALM_CONF" "$cfg_backup"
    fi

    mv -f "$candidate" "$FORWARDING_FILE"
    chmod 600 "$FORWARDING_FILE"
    mv -f "$cfg_tmp" "$REALM_CONF"
    chown root:"$REALM_GROUP" "$REALM_CONF"
    chmod 640 "$REALM_CONF"

    if [[ "$new_count" -eq 0 ]]; then
        service_disable_now "$REALM_SERVICE_NAME"
        rm -f "$state_backup" "$cfg_backup"
        echo -e "${GREEN}✔ Realm 转发规则已清空，服务已停止。${PLAIN}"
        return 0
    fi

    service_daemon_reload || true
    service_enable "$REALM_SERVICE_NAME" >/dev/null 2>&1 || true
    if service_restart "$REALM_SERVICE_NAME" && sleep 1 && service_is_active "$REALM_SERVICE_NAME"; then
        rm -f "$state_backup" "$cfg_backup"
        echo -e "${GREEN}✔ Realm 转发配置已应用。${PLAIN}"
        return 0
    fi

    echo -e "${RED}[错误] Realm 新配置启动失败，正在恢复旧配置和旧规则...${PLAIN}"
    mv -f "$state_backup" "$FORWARDING_FILE"
    if [[ -n "$cfg_backup" && -f "$cfg_backup" ]]; then
        mv -f "$cfg_backup" "$REALM_CONF"
        chown root:"$REALM_GROUP" "$REALM_CONF" 2>/dev/null || true
        chmod 640 "$REALM_CONF"
    else
        rm -f "$REALM_CONF"
    fi
    if [[ "$old_count" -gt 0 ]]; then
        service_restart "$REALM_SERVICE_NAME" >/dev/null 2>&1 || true
    else
        service_disable_now "$REALM_SERVICE_NAME"
    fi
    service_log_tail "$REALM_SERVICE_NAME" 30 || true
    return 1
}

forwarding_choose_family() {
    local default="${1:-ipv4}" c=""
    echo "请选择监听网络：" >&2
    echo "  1. IPv4" >&2
    echo "  2. IPv6" >&2
    echo "  3. 双栈 IPv4 + IPv6" >&2
    local d=1
    [[ "$default" == "ipv6" ]] && d=2
    [[ "$default" == "dual" ]] && d=3
    read -rp "请选择 [1-3，默认 ${d}]: " c
    c=${c:-$d}
    case "$c" in
        1) echo ipv4 ;;
        2) echo ipv6 ;;
        3) echo dual ;;
        *) return 1 ;;
    esac
}

forwarding_choose_protocol() {
    local default="${1:-both}" c=""
    echo "请选择转发协议：" >&2
    echo "  1. TCP" >&2
    echo "  2. UDP" >&2
    echo "  3. TCP + UDP" >&2
    local d=3
    [[ "$default" == "tcp" ]] && d=1
    [[ "$default" == "udp" ]] && d=2
    read -rp "请选择 [1-3，默认 ${d}]: " c
    c=${c:-$d}
    case "$c" in
        1) echo tcp ;;
        2) echo udp ;;
        3) echo both ;;
        *) return 1 ;;
    esac
}

forwarding_sanitize_host() {
    local h="$1"
    h=${h#[}
    h=${h%]}
    [[ -n "$h" && "$h" != *[[:space:]]* ]] || return 1
    printf '%s' "$h"
}

forwarding_next_name() {
    local base="$1" name="" n=2
    name="$base"
    while jq -e --arg n "$name" '.rules[]? | select(.name==$n)' "$FORWARDING_FILE" >/dev/null 2>&1; do
        name="${base}-${n}"
        n=$((n+1))
    done
    echo "$name"
}

forwarding_add_single() {
    forwarding_init_state || return
    local port="" rhost="" rport="" family="" proto="" name="" candidate="" id=""
    while true; do
        read -rp "本机监听端口: " port
        validate_port_number "$port" && break
        echo -e "${RED}端口必须为 1-65535。${PLAIN}"
    done

    if forwarding_state_port_conflict "$port" "$port"; then
        echo -e "${RED}[错误] 端口 ${port} 已存在 Realm 转发规则。${PLAIN}"
        pause; return
    fi
    if forwarding_os_port_conflict_range "$port" "$port"; then
        pause; return
    fi

    family=$(forwarding_choose_family ipv4) || { echo "无效选择"; pause; return; }
    proto=$(forwarding_choose_protocol both) || { echo "无效选择"; pause; return; }

    while true; do
        read -rp "目标服务器 IP/域名: " rhost
        rhost=$(forwarding_sanitize_host "$rhost" 2>/dev/null || true)
        [[ -n "$rhost" ]] && break
        echo -e "${RED}目标地址不能为空或包含空格。${PLAIN}"
    done
    while true; do
        read -rp "目标端口 [默认: ${port}]: " rport
        rport=${rport:-$port}
        validate_port_number "$rport" && break
        echo -e "${RED}目标端口必须为 1-65535。${PLAIN}"
    done

    read -rp "规则备注 [默认: PF-${port}]: " name
    name=${name:-"PF-${port}"}
    name=$(forwarding_next_name "$name")
    id="pf-$(date +%s)-${RANDOM}"

    echo ""
    echo "确认添加：${name}"
    echo "  监听 : ${family} / ${port}"
    echo "  目标 : ${rhost}:${rport}"
    echo "  协议 : ${proto}"
    local yes=""
    read -rp "确认？[Y/n]: " yes
    [[ ! "$yes" =~ ^[Nn]$ ]] || return

    candidate=$(mktemp "${STATE_DIR}/forwarding.candidate.XXXXXX") || return
    if ! jq \
        --arg id "$id" --arg name "$name" --arg family "$family" --arg proto "$proto" \
        --arg host "$rhost" --argjson lp "$port" --argjson rp "$rport" \
        '.rules += [{id:$id,name:$name,type:"single",listen_family:$family,protocol:$proto,listen_port:$lp,remote_host:$host,remote_port:$rp}]' \
        "$FORWARDING_FILE" > "$candidate"; then
        rm -f "$candidate"; return
    fi
    forwarding_apply_state_candidate "$candidate"
    pause
}

forwarding_add_range() {
    forwarding_init_state || return
    local start="" end="" rhost="" rstart="" rend="" family="" proto="" name="" candidate="" id="" count=""
    while true; do
        read -rp "本机起始端口: " start
        validate_port_number "$start" && break
        echo -e "${RED}端口必须为 1-65535。${PLAIN}"
    done
    while true; do
        read -rp "本机结束端口: " end
        if validate_port_number "$end" && [[ "$end" -ge "$start" ]]; then break; fi
        echo -e "${RED}结束端口必须 >= 起始端口且 <= 65535。${PLAIN}"
    done
    count=$((end-start+1))
    if [[ "$count" -gt "$REALM_MAX_RANGE_PORTS" ]]; then
        echo -e "${RED}[错误] 单条端口段最多 ${REALM_MAX_RANGE_PORTS} 个端口。${PLAIN}"
        pause; return
    fi
    if forwarding_state_port_conflict "$start" "$end"; then
        echo -e "${RED}[错误] ${start}-${end} 与现有 Realm 转发规则端口重叠。${PLAIN}"
        pause; return
    fi
    if forwarding_os_port_conflict_range "$start" "$end"; then
        pause; return
    fi

    family=$(forwarding_choose_family ipv4) || { echo "无效选择"; pause; return; }
    proto=$(forwarding_choose_protocol both) || { echo "无效选择"; pause; return; }

    while true; do
        read -rp "目标服务器 IP/域名: " rhost
        rhost=$(forwarding_sanitize_host "$rhost" 2>/dev/null || true)
        [[ -n "$rhost" ]] && break
        echo -e "${RED}目标地址不能为空或包含空格。${PLAIN}"
    done
    while true; do
        read -rp "目标起始端口 [默认: ${start}]: " rstart
        rstart=${rstart:-$start}
        if validate_port_number "$rstart"; then
            rend=$((rstart+count-1))
            [[ "$rend" -le 65535 ]] && break
        fi
        echo -e "${RED}目标端口段必须落在 1-65535。${PLAIN}"
    done

    read -rp "规则备注 [默认: PF-${start}-${end}]: " name
    name=${name:-"PF-${start}-${end}"}
    name=$(forwarding_next_name "$name")
    id="pf-$(date +%s)-${RANDOM}"

    echo ""
    echo "确认添加：${name}"
    echo "  监听 : ${family} / ${start}-${end}"
    echo "  目标 : ${rhost}:${rstart}-${rend}"
    echo "  协议 : ${proto}"
    local yes=""
    read -rp "确认？[Y/n]: " yes
    [[ ! "$yes" =~ ^[Nn]$ ]] || return

    candidate=$(mktemp "${STATE_DIR}/forwarding.candidate.XXXXXX") || return
    if ! jq \
        --arg id "$id" --arg name "$name" --arg family "$family" --arg proto "$proto" \
        --arg host "$rhost" --argjson ls "$start" --argjson le "$end" --argjson rs "$rstart" \
        '.rules += [{id:$id,name:$name,type:"range",listen_family:$family,protocol:$proto,listen_start:$ls,listen_end:$le,remote_host:$host,remote_start:$rs}]' \
        "$FORWARDING_FILE" > "$candidate"; then
        rm -f "$candidate"; return
    fi
    forwarding_apply_state_candidate "$candidate"
    pause
}

forwarding_print_rules() {
    forwarding_init_state || return 1
    local count="" i=0 r="" type="" ports="" remote="" rstart="" rend="" lstart="" lend=""
    count=$(jq '.rules|length' "$FORWARDING_FILE")
    if [[ "$count" -eq 0 ]]; then
        echo "暂无 Realm 转发规则。"
        return 0
    fi
    printf "%-4s %-22s %-9s %-7s %-15s %s\n" "序号" "备注" "监听" "协议" "本机端口" "目标"
    echo "------------------------------------------------------------------------------------------------"
    while [[ "$i" -lt "$count" ]]; do
        r=$(jq -c ".rules[$i]" "$FORWARDING_FILE")
        type=$(jq -r '.type' <<<"$r")
        if [[ "$type" == "single" ]]; then
            ports=$(jq -r '.listen_port|tostring' <<<"$r")
            remote="$(jq -r '.remote_host' <<<"$r"):$(jq -r '.remote_port' <<<"$r")"
        else
            lstart=$(jq -r '.listen_start' <<<"$r"); lend=$(jq -r '.listen_end' <<<"$r")
            rstart=$(jq -r '.remote_start' <<<"$r"); rend=$((rstart+lend-lstart))
            ports="${lstart}-${lend}"
            remote="$(jq -r '.remote_host' <<<"$r"):${rstart}-${rend}"
        fi
        printf "%-4s %-22s %-9s %-7s %-15s %s\n" \
            "$((i+1))" "$(jq -r '.name' <<<"$r")" "$(jq -r '.listen_family' <<<"$r")" \
            "$(jq -r '.protocol' <<<"$r")" "$ports" "$remote"
        i=$((i+1))
    done
}

forwarding_select_rule_index() {
    forwarding_print_rules >&2
    local count="" c=""
    count=$(jq '.rules|length' "$FORWARDING_FILE")
    [[ "$count" -gt 0 ]] || return 1
    read -rp "请选择规则序号 [1-${count}]: " c
    [[ "$c" =~ ^[0-9]+$ && "$c" -ge 1 && "$c" -le "$count" ]] || return 1
    echo $((c-1))
}

forwarding_edit_rule() {
    forwarding_init_state || return
    local idx="" rule="" id="" c="" candidate="" new="" old_start="" old_end="" start="" end="" rstart="" count="" rend=""
    idx=$(forwarding_select_rule_index) || { echo "无效选择。"; pause; return; }
    rule=$(jq -c ".rules[$idx]" "$FORWARDING_FILE")
    id=$(jq -r '.id' <<<"$rule")

    while true; do
        clear
        rule=$(jq -c --arg id "$id" '.rules[] | select(.id==$id)' "$FORWARDING_FILE")
        [[ -n "$rule" ]] || return
        echo -e "${CYAN}════════════════════ 修改转发规则 ════════════════════${PLAIN}"
        echo "备注 : $(jq -r '.name' <<<"$rule")"
        echo "监听 : $(jq -r '.listen_family' <<<"$rule")"
        echo "协议 : $(jq -r '.protocol' <<<"$rule")"
        if [[ "$(jq -r '.type' <<<"$rule")" == "single" ]]; then
            echo "端口 : $(jq -r '.listen_port' <<<"$rule") → $(jq -r '.remote_host' <<<"$rule"):$(jq -r '.remote_port' <<<"$rule")"
        else
            old_start=$(jq -r '.listen_start' <<<"$rule"); old_end=$(jq -r '.listen_end' <<<"$rule")
            rstart=$(jq -r '.remote_start' <<<"$rule"); rend=$((rstart+old_end-old_start))
            echo "端口 : ${old_start}-${old_end} → $(jq -r '.remote_host' <<<"$rule"):${rstart}-${rend}"
        fi
        echo ""
        echo "  1. 修改备注"
        echo "  2. 修改监听网络"
        echo "  3. 修改转发协议"
        echo "  4. 修改目标服务器/目标端口"
        echo "  5. 修改本机监听端口/端口段"
        echo "  0. 返回"
        read -rp "请选择 [0-5]: " c
        [[ "$c" == "0" ]] && return

        candidate=$(mktemp "${STATE_DIR}/forwarding.candidate.XXXXXX") || return
        case "$c" in
            1)
                read -rp "新备注: " new
                [[ -n "$new" ]] || { rm -f "$candidate"; continue; }
                jq --arg id "$id" --arg v "$new" '(.rules[]|select(.id==$id)|.name)=$v' "$FORWARDING_FILE" > "$candidate"
                ;;
            2)
                new=$(forwarding_choose_family "$(jq -r '.listen_family' <<<"$rule")") || { rm -f "$candidate"; continue; }
                jq --arg id "$id" --arg v "$new" '(.rules[]|select(.id==$id)|.listen_family)=$v' "$FORWARDING_FILE" > "$candidate"
                ;;
            3)
                new=$(forwarding_choose_protocol "$(jq -r '.protocol' <<<"$rule")") || { rm -f "$candidate"; continue; }
                jq --arg id "$id" --arg v "$new" '(.rules[]|select(.id==$id)|.protocol)=$v' "$FORWARDING_FILE" > "$candidate"
                ;;
            4)
                local nhost="" nr=""
                read -rp "目标服务器 IP/域名 [当前: $(jq -r '.remote_host' <<<"$rule")]: " nhost
                nhost=${nhost:-$(jq -r '.remote_host' <<<"$rule")}
                nhost=$(forwarding_sanitize_host "$nhost" 2>/dev/null || true)
                [[ -n "$nhost" ]] || { rm -f "$candidate"; continue; }
                if [[ "$(jq -r '.type' <<<"$rule")" == "single" ]]; then
                    nr=$(jq -r '.remote_port' <<<"$rule")
                    read -rp "目标端口 [当前: ${nr}]: " new
                    new=${new:-$nr}
                    validate_port_number "$new" || { rm -f "$candidate"; continue; }
                    jq --arg id "$id" --arg h "$nhost" --argjson p "$new" \
                        '(.rules[]|select(.id==$id)|.remote_host)=$h | (.rules[]|select(.id==$id)|.remote_port)=$p' \
                        "$FORWARDING_FILE" > "$candidate"
                else
                    nr=$(jq -r '.remote_start' <<<"$rule")
                    count=$(( $(jq -r '.listen_end' <<<"$rule") - $(jq -r '.listen_start' <<<"$rule") + 1 ))
                    read -rp "目标起始端口 [当前: ${nr}]: " new
                    new=${new:-$nr}
                    validate_port_number "$new" || { rm -f "$candidate"; continue; }
                    [[ $((new+count-1)) -le 65535 ]] || { echo "目标端口段越界。"; rm -f "$candidate"; pause; continue; }
                    jq --arg id "$id" --arg h "$nhost" --argjson p "$new" \
                        '(.rules[]|select(.id==$id)|.remote_host)=$h | (.rules[]|select(.id==$id)|.remote_start)=$p' \
                        "$FORWARDING_FILE" > "$candidate"
                fi
                ;;
            5)
                read -r old_start old_end < <(forwarding_rule_interval "$rule")
                if [[ "$(jq -r '.type' <<<"$rule")" == "single" ]]; then
                    read -rp "新监听端口 [当前: ${old_start}]: " start
                    start=${start:-$old_start}
                    validate_port_number "$start" || { rm -f "$candidate"; continue; }
                    end="$start"
                else
                    read -rp "新起始端口 [当前: ${old_start}]: " start
                    start=${start:-$old_start}
                    read -rp "新结束端口 [当前: ${old_end}]: " end
                    end=${end:-$old_end}
                    if ! validate_port_number "$start" || ! validate_port_number "$end" || [[ "$end" -lt "$start" ]]; then
                        rm -f "$candidate"; continue
                    fi
                    count=$((end-start+1))
                    [[ "$count" -le "$REALM_MAX_RANGE_PORTS" ]] || { echo "端口段过大。"; rm -f "$candidate"; pause; continue; }
                fi
                if forwarding_state_port_conflict "$start" "$end" "$id"; then
                    echo "与其他 Realm 转发规则端口重叠。"; rm -f "$candidate"; pause; continue
                fi
                if [[ "$start" != "$old_start" || "$end" != "$old_end" ]] && forwarding_os_port_conflict_range "$start" "$end"; then
                    rm -f "$candidate"; pause; continue
                fi
                if [[ "$(jq -r '.type' <<<"$rule")" == "single" ]]; then
                    jq --arg id "$id" --argjson p "$start" '(.rules[]|select(.id==$id)|.listen_port)=$p' "$FORWARDING_FILE" > "$candidate"
                else
                    rstart=$(jq -r '.remote_start' <<<"$rule")
                    count=$((end-start+1))
                    [[ $((rstart+count-1)) -le 65535 ]] || { echo "目标端口段会越界，请先修改目标起始端口。"; rm -f "$candidate"; pause; continue; }
                    jq --arg id "$id" --argjson s "$start" --argjson e "$end" \
                        '(.rules[]|select(.id==$id)|.listen_start)=$s | (.rules[]|select(.id==$id)|.listen_end)=$e' \
                        "$FORWARDING_FILE" > "$candidate"
                fi
                ;;
            *) rm -f "$candidate"; continue ;;
        esac

        if forwarding_apply_state_candidate "$candidate"; then
            echo -e "${GREEN}✔ 规则已更新。${PLAIN}"
        fi
        pause
    done
}

forwarding_delete_rule() {
    forwarding_init_state || return
    local idx="" rule="" id="" candidate="" yes=""
    idx=$(forwarding_select_rule_index) || { echo "无效选择。"; pause; return; }
    rule=$(jq -c ".rules[$idx]" "$FORWARDING_FILE")
    id=$(jq -r '.id' <<<"$rule")
    read -rp "确认删除“$(jq -r '.name' <<<"$rule")”？[y/N]: " yes
    [[ "$yes" =~ ^[Yy]$ ]] || return
    candidate=$(mktemp "${STATE_DIR}/forwarding.candidate.XXXXXX") || return
    jq --arg id "$id" '.rules |= map(select(.id != $id))' "$FORWARDING_FILE" > "$candidate" || { rm -f "$candidate"; return; }
    forwarding_apply_state_candidate "$candidate"
    pause
}

forwarding_test_tcp_target() {
    local host="$1" port="$2" hp=""
    hp=$(forwarding_format_host_port "$host" "$port")
    local out=""
    out=$(curl -v --connect-timeout 3 --max-time 3 "telnet://${hp}" </dev/null 2>&1 || true)
    if grep -qE 'Connected to .* port|Connected to ' <<<"$out"; then
        return 0
    fi
    return 1
}

forwarding_test_rule() {
    forwarding_init_state || return
    local idx="" rule="" type="" proto="" family="" host="" lp="" rp="" ls="" le="" rs="" re="" tcp_test_port=""
    idx=$(forwarding_select_rule_index) || { echo "无效选择。"; pause; return; }
    rule=$(jq -c ".rules[$idx]" "$FORWARDING_FILE")
    type=$(jq -r '.type' <<<"$rule")
    proto=$(jq -r '.protocol' <<<"$rule")
    family=$(jq -r '.listen_family' <<<"$rule")
    host=$(jq -r '.remote_host' <<<"$rule")
    if [[ "$type" == "single" ]]; then
        lp=$(jq -r '.listen_port' <<<"$rule")
        rp=$(jq -r '.remote_port' <<<"$rule")
        echo "规则：$(jq -r '.name' <<<"$rule")  ${lp} → ${host}:${rp} (${proto}/${family})"
        tcp_test_port="$rp"
    else
        ls=$(jq -r '.listen_start' <<<"$rule"); le=$(jq -r '.listen_end' <<<"$rule")
        rs=$(jq -r '.remote_start' <<<"$rule"); re=$((rs+le-ls))
        echo "规则：$(jq -r '.name' <<<"$rule")  ${ls}-${le} → ${host}:${rs}-${re} (${proto}/${family})"
        lp="$ls"; tcp_test_port="$rs"
    fi

    echo ""
    echo "【服务状态】"
    if service_is_active "$REALM_SERVICE_NAME"; then
        echo -e "  Realm : ${GREEN}Running${PLAIN}"
    else
        echo -e "  Realm : ${RED}Stopped${PLAIN}"
    fi

    echo "【监听检查】"
    if [[ "$proto" == "tcp" || "$proto" == "both" ]]; then
        if ss -H -lntp 2>/dev/null | awk -v p="$lp" '{a=$4; n=split(a,x,":"); if(x[n]==p) ok=1} END{exit !ok}'; then
            echo -e "  TCP ${lp}: ${GREEN}✓ 已监听${PLAIN}"
        else
            echo -e "  TCP ${lp}: ${RED}✗ 未监听${PLAIN}"
        fi
    fi
    if [[ "$proto" == "udp" || "$proto" == "both" ]]; then
        if ss -H -lnup 2>/dev/null | awk -v p="$lp" '{a=$4; n=split(a,x,":"); if(x[n]==p) ok=1} END{exit !ok}'; then
            echo -e "  UDP ${lp}: ${GREEN}✓ 已监听${PLAIN}"
        else
            echo -e "  UDP ${lp}: ${RED}✗ 未监听${PLAIN}"
        fi
    fi

    if [[ "$proto" == "tcp" || "$proto" == "both" ]]; then
        echo "【目标 TCP 连通性】"
        if forwarding_test_tcp_target "$host" "$tcp_test_port"; then
            echo -e "  ${host}:${tcp_test_port}: ${GREEN}✓ TCP 可连接${PLAIN}"
        else
            echo -e "  ${host}:${tcp_test_port}: ${YELLOW}未能建立 TCP 连接（目标服务可能拒绝探测；请结合实际客户端验证）${PLAIN}"
        fi
    fi
    if [[ "$proto" == "udp" || "$proto" == "both" ]]; then
        echo -e "${YELLOW}[说明] UDP 没有通用握手，脚本只验证监听状态；最终以真实 UDP 应用流量为准。${PLAIN}"
    fi
    pause
}

forwarding_show_config() {
    forwarding_init_state || return
    forwarding_print_rules
    echo ""
    echo "Realm 二进制 : ${REALM_BIN}"
    if [[ -x "$REALM_BIN" ]]; then
        echo "Realm 版本   : $("$REALM_BIN" --version 2>/dev/null | head -n1)"
    else
        echo "Realm 版本   : 未安装"
    fi
    echo "Realm 配置   : ${REALM_CONF}"
    echo "规则状态文件 : ${FORWARDING_FILE}"
    case "$PLATFORM_INIT" in
        systemd) echo "服务管理     : systemd (${REALM_SERVICE_NAME}.service)" ;;
        openrc) echo "服务管理     : OpenRC (${REALM_OPENRC_SERVICE})" ;;
        *) echo "服务管理     : 未知" ;;
    esac
}

uninstall_realm_forwarding() {
    local yes=""
    echo -e "${YELLOW}此操作只删除 ss2022.sh 管理的 Realm 转发组件和 forwarding.json；不会删除服务器已有 realm.service 或 /usr/local/bin/realm。${PLAIN}"
    read -rp "确认卸载 Realm 转发组件？[y/N]: " yes
    [[ "$yes" =~ ^[Yy]$ ]] || return
    service_disable_now "$REALM_SERVICE_NAME"
    rm -f "$REALM_SERVICE" "$REALM_OPENRC_SERVICE" "$REALM_BIN" "$FORWARDING_FILE" "$REALM_OPENRC_PID" "$REALM_OPENRC_LOG"
    rm -rf /etc/ss2022-realm
    if [[ -f "$REALM_USER_MARKER" ]]; then
        delete_system_user "$REALM_USER"
        rm -f "$REALM_USER_MARKER"
    fi
    if [[ -f "$REALM_GROUP_MARKER" ]]; then
        delete_system_group "$REALM_GROUP"
        rm -f "$REALM_GROUP_MARKER"
    fi
    service_daemon_reload || true
    echo -e "${GREEN}✔ ss2022.sh Realm 转发组件已卸载。${PLAIN}"
    pause
}
realm_service_management() {
    while true; do
        clear
        echo -e "${CYAN}════════════════════ Realm 服务管理 ════════════════════${PLAIN}"
        echo "  1. 安装 / 重新安装固定版本 Realm v${REALM_VERSION}"
        echo "  2. 查看服务状态"
        echo "  3. 查看实时日志"
        echo "  4. 重启服务"
        echo "  5. 停止服务"
        echo "  6. 启动服务"
        echo "  7. 卸载 Realm 转发组件"
        echo "  0. 返回"
        read -rp "请选择 [0-7]: " c
        case "$c" in
            1)
                if install_realm_core; then
                    forwarding_init_state || true
                    if [[ $(jq '.rules|length' "$FORWARDING_FILE" 2>/dev/null || echo 0) -gt 0 ]]; then
                        local tmp=""
                        tmp=$(mktemp "${STATE_DIR}/forwarding.candidate.XXXXXX") || { pause; continue; }
                        cp -a "$FORWARDING_FILE" "$tmp"
                        forwarding_apply_state_candidate "$tmp" || true
                    fi
                fi
                pause
                ;;
            2) service_status_output "$REALM_SERVICE_NAME" || echo "未运行"; pause ;;
            3) service_log_follow "$REALM_SERVICE_NAME" ;;
            4) service_restart "$REALM_SERVICE_NAME" && echo "已重启" || service_log_tail "$REALM_SERVICE_NAME" 30; pause ;;
            5) service_stop "$REALM_SERVICE_NAME" && echo "已停止"; pause ;;
            6) service_start "$REALM_SERVICE_NAME" && echo "已启动" || service_log_tail "$REALM_SERVICE_NAME" 30; pause ;;
            7) uninstall_realm_forwarding ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}
forwarding_management() {
    forwarding_init_state || { pause; return; }
    while true; do
        clear
        forwarding_init_state || return
        local count="" state="未安装"
        count=$(jq '.rules|length' "$FORWARDING_FILE")
        if [[ -x "$REALM_BIN" ]]; then
            if service_is_active "$REALM_SERVICE_NAME"; then state="Running"; else state="Stopped"; fi
        fi
        echo -e "${CYAN}════════════════════ Realm 端口转发 ════════════════════${PLAIN}"
        echo "Realm     : ${state}"
        echo "版本      : v${REALM_VERSION}"
        echo "转发规则  : ${count} 条"
        echo ""
        echo "  1. 添加单端口转发"
        echo "  2. 添加端口段转发"
        echo "  3. 查看转发规则"
        echo "  4. 修改转发规则"
        echo "  5. 删除转发规则"
        echo "  6. 测试转发规则"
        echo "  7. Realm 服务管理"
        echo "  0. 返回"
        echo -e "${CYAN}═════════════════════════════════════════════════════════${PLAIN}"
        read -rp "请选择 [0-7]: " c
        case "$c" in
            1) forwarding_add_single ;;
            2) forwarding_add_range ;;
            3) clear; forwarding_show_config; pause ;;
            4) forwarding_edit_rule ;;
            5) forwarding_delete_rule ;;
            6) forwarding_test_rule ;;
            7) realm_service_management ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

# ==============================================================================
# [11] 服务运维与彻底卸载
# ==============================================================================

show_service_status() {
    echo ""
    echo -e "$YELLOW【sing-box】$PLAIN"
    service_status_output sing-box | head -n 15 || echo "未安装/未加载"
    echo ""
    echo -e "$YELLOW【ss2022-xray / VLESS Reality】$PLAIN"
    service_status_output "$XRAY_SERVICE_NAME" | head -n 15 || echo "未安装/未加载"
    echo ""
    echo -e "$YELLOW【Snell v5】$PLAIN"
    service_status_output snell-v5 | head -n 15 || echo "未安装/未加载"
    echo "【Snell v6】"
    service_status_output "$SNELL6_SERVICE_NAME" | head -n 15 || echo "未安装/未加载"
    echo "【Hysteria 2】"
    service_status_output "$HY2_SERVICE_NAME" | head -n 15 || echo "未安装/未加载"
    echo ""
    echo -e "$YELLOW【Realm 端口转发】$PLAIN"
    service_status_output "$REALM_SERVICE_NAME" | head -n 15 || echo "未安装/未加载"
    echo ""
    echo -e "$YELLOW【监听端口】$PLAIN"
    ss -lntup 2>/dev/null | grep -E 'sing-box|xray|snell-server|hysteria|ss2022-realm|realm' || echo "未检测到相关监听"
}
full_uninstall() {
    local yes="" singbox_managed=0 snell_managed=0 snell6_managed=0 hy2_managed_flag=0 proxy_link_managed=0
    local warp_package_managed=0 warp_repo_managed=0
    singbox_is_project_managed && singbox_managed=1 || true
    snell_is_project_managed && snell_managed=1 || true
    [[ -f "$SNELL6_MANAGED_MARKER" ]] && snell6_managed=1 || true
    [[ -f "$HY2_MANAGED_MARKER" ]] && hy2_managed_flag=1 || true
    proxy_shortcut_is_project_managed && proxy_link_managed=1 || true
    warp_package_is_project_managed && warp_package_managed=1 || true
    warp_repo_is_project_managed && warp_repo_managed=1 || true
    echo -e "${RED}========== 完全卸载 ss2022.sh ==========${PLAIN}"
    echo ""
    echo -e "${RED}此操作会删除本脚本管理的协议核心、节点/分流/端口转发配置与服务。不会删除服务器原有 xray.service 或 realm.service。${PLAIN}"
    echo -e "${YELLOW}[保留] 服务器工具中由你主动设置的 BBR、DNS、SSH 端口和 IPv4/IPv6 地址优先级不会自动回滚。${PLAIN}"
    echo -e "${YELLOW}[说明] 这些属于服务器系统设置；自动恢复可能改变网络或 SSH 可达性，需要时请在卸载前通过对应菜单手动恢复。${PLAIN}"
    echo -e "${YELLOW}[保留] DDNS-go 为独立服务；完全卸载工具箱不会停用 DDNS，请在 IPv4/IPv6 → DDNS-go 菜单单独卸载。${PLAIN}"
    echo ""
    read -rp "确认彻底卸载？请输入 DELETE: " yes
    [[ "$yes" == "DELETE" ]] || { echo "已取消。"; sleep 1; return; }

    google_location_remove || return 1
    if snell_warp_uid_owned; then
        snell_warp_uid_remove || return 1
    fi
    if snell_warp_bridge_owned; then
        snell_warp_bridge_remove || return 1
    fi

    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        [[ $singbox_managed -eq 1 ]] && systemctl disable --now sing-box >/dev/null 2>&1 || true
        [[ $snell_managed -eq 1 ]] && systemctl disable --now snell-v5 >/dev/null 2>&1 || true
        [[ $snell6_managed -eq 1 ]] && systemctl disable --now snell-v6 >/dev/null 2>&1 || true
        [[ $hy2_managed_flag -eq 1 ]] && systemctl disable --now "$HY2_SERVICE_NAME" >/dev/null 2>&1 || true
        systemctl disable --now "$XRAY_SERVICE_NAME" "$REALM_SERVICE_NAME" "${IPV6_KEEPALIVE_SYSTEMD_SERVICE_NAME}.timer" >/dev/null 2>&1 || true
        systemctl disable --now "$IP_FAMILY_SERVICE_NAME" ss2022-tg-monitor.timer >/dev/null 2>&1 || true
        systemctl stop "${IPV6_KEEPALIVE_SYSTEMD_SERVICE_NAME}.service" ss2022-tg-monitor.service >/dev/null 2>&1 || true
        cleanup_legacy_ipv6_keepalive_if_managed
    else
        [[ $singbox_managed -eq 1 ]] && service_disable_now sing-box
        service_disable_now "$XRAY_SERVICE_NAME"
        [[ $snell_managed -eq 1 ]] && service_disable_now snell-v5
        service_disable_now "$REALM_SERVICE_NAME"
        service_disable_now "$IP_FAMILY_SERVICE_NAME"
        service_disable_now ss2022-ipv6-keepalive
    fi

    command -v nft >/dev/null 2>&1 && nft delete table inet ss2022_ip_family >/dev/null 2>&1 || true

    if [[ $singbox_managed -eq 1 ]] && platform_is_alpine && [[ -f "$SINGBOX_ALPINE_PKG_MARKER" ]]; then
        apk del sing-box >/dev/null 2>&1 || true
        rm -f "$SINGBOX_ALPINE_PKG_MARKER"
    fi

    if [[ $warp_package_managed -eq 1 || $warp_repo_managed -eq 1 ]]; then
        if command -v warp-cli >/dev/null 2>&1; then
            warp-cli --accept-tos disconnect >/dev/null 2>&1 || true
            [[ $warp_package_managed -eq 1 ]] && warp-cli --accept-tos registration delete >/dev/null 2>&1 || true
        fi
        warp_remove_managed_install_assets
    fi

    if [[ $singbox_managed -eq 1 ]]; then
        rm -f "$SINGBOX_CONF" "${SINGBOX_CONF_DIR}"/.ss2022-*
        rm -f "$SINGBOX_BIN" "$SINGBOX_SERVICE" "$SINGBOX_OPENRC_SERVICE" "$SINGBOX_MANAGED_MARKER"
        if [[ -f "$SINGBOX_ORIGINAL_BACKUP" && -f "$SINGBOX_ORIGINAL_BACKUP_SHA" ]] &&
           [[ "$(sha256sum "$SINGBOX_ORIGINAL_BACKUP" | awk '{print $1}')" == "$(cat "$SINGBOX_ORIGINAL_BACKUP_SHA")" ]]; then
            if [[ ! -e "$SINGBOX_BIN" ]]; then
                if mv -- "$SINGBOX_ORIGINAL_BACKUP" "$SINGBOX_BIN"; then
                    rm -f -- "$SINGBOX_ORIGINAL_BACKUP_SHA"
                else
                    echo "[警告] 原始 sing-box 恢复失败，请保留备份"
                fi
            fi
        elif [[ -e "$SINGBOX_ORIGINAL_BACKUP" || -e "$SINGBOX_ORIGINAL_BACKUP_SHA" ]]; then
            echo "[警告] 原始 sing-box 备份缺少完整性凭据或 SHA256 不匹配，拒绝自动恢复"
        fi
        if [[ -f "$SINGBOX_DIR_MARKER" ]]; then
            rmdir "$SINGBOX_CONF_DIR" 2>/dev/null || true
            rm -f "$SINGBOX_DIR_MARKER"
        fi
    fi
    if [[ $snell_managed -eq 1 ]]; then
        rm -f "$SNELL_CONF" "${SNELL_CONF_DIR}"/.ss2022-*
        rm -f "$SNELL_BIN" "$SNELL_SERVICE" "$SNELL_OPENRC_SERVICE" "$SNELL_MANAGED_MARKER"
        if [[ -f "$SNELL_DIR_MARKER" ]]; then
            rmdir "$SNELL_CONF_DIR" 2>/dev/null || true
            rm -f "$SNELL_DIR_MARKER"
        fi
    fi
    if [[ $snell6_managed -eq 1 ]]; then
        rm -f "$SNELL6_CONF" "$SNELL6_BIN" "$SNELL6_SERVICE" "$SNELL6_MANAGED_MARKER" "$SNELL6_CANDIDATE_PREFIX".*
        [[ ! -f "$SNELL6_DIR_MARKER" ]] || { rmdir "$SNELL6_CONF_DIR" 2>/dev/null || true; rm -f "$SNELL6_DIR_MARKER"; }
    fi
    if [[ $hy2_managed_flag -eq 1 ]]; then
        rm -f "$HY2_CONF" "$HY2_BIN" "$HY2_SERVICE" "$HY2_MANAGED_MARKER" "$HY2_CONF_DIR"/.ss2022-*
        rm -rf "$HY2_CONF_DIR/acme"
        local hy2_slot
        for hy2_slot in "$HY2_CONF_DIR/pinned" "$HY2_CONF_DIR/pinned-alt"; do
            if [[ ! -L "$HY2_CONF_DIR" && ! -L "$hy2_slot" && -f "$hy2_slot/.managed" &&
                  ! -L "$hy2_slot/.managed" ]]; then
                rm -f "$hy2_slot"/{server.crt,server.key,.managed}
                rmdir "$hy2_slot" 2>/dev/null || true
            fi
        done
        if [[ -f "$HY2_DIR_MARKER" ]]; then
            rmdir "$HY2_CONF_DIR" 2>/dev/null || true
            rm -f "$HY2_DIR_MARKER"
        fi
    fi
    rm -rf /etc/ss2022-xray /etc/ss2022-realm "$STATE_DIR" /usr/local/lib/ss2022 /var/log/ss2022

    [[ $proxy_link_managed -eq 1 ]] && rm -f "$SCRIPT_PROXY_LINK"
    rm -f \
        "$SCRIPT_INSTALL_PATH" \
        "$SCRIPT_BACKUP_PATH" \
        "${SNELL_CANDIDATE_PREFIX}".* \
        "$XRAY_BIN" \
        "$XRAY_SERVICE" \
        "$REALM_SERVICE" \
        "$IP_FAMILY_SERVICE" \
        "$XRAY_OPENRC_SERVICE" \
        "$REALM_OPENRC_SERVICE" \
        "$IP_FAMILY_OPENRC_SERVICE" \
        "$IPV6_KEEPALIVE_OPENRC_SERVICE" \
        "$IPV6_KEEPALIVE_SYSTEMD_SERVICE" \
        "$IPV6_KEEPALIVE_SYSTEMD_TIMER" \
        "$TG_MONITOR_SERVICE" \
        "$TG_MONITOR_TIMER" \
        "$FORCE_IPV6_CONF"

    if [[ -f "$DNS_MARKER" || -f "$BACKUP_DNS" ]]; then
        if ! restore_ipv4_apt_and_dns_if_needed; then
            echo -e "${YELLOW}[提示] IPv6-only 临时 DNS 未能自动恢复；脚本专属备份会保留供手动恢复。${PLAIN}"
        fi
    fi
    rm -f "$DNS_MARKER"

    if [[ -f "$SINGBOX_USER_MARKER" ]]; then delete_system_user "$SINGBOX_USER"; rm -f "$SINGBOX_USER_MARKER"; fi
    if [[ -f "$SINGBOX_GROUP_MARKER" ]]; then delete_system_group "$SINGBOX_GROUP"; rm -f "$SINGBOX_GROUP_MARKER"; fi

    if [[ -f "$XRAY_USER_MARKER" ]]; then delete_system_user "$XRAY_USER"; rm -f "$XRAY_USER_MARKER"; fi
    if [[ -f "$XRAY_GROUP_MARKER" ]]; then delete_system_group "$XRAY_GROUP"; rm -f "$XRAY_GROUP_MARKER"; fi

    if [[ -f "$REALM_USER_MARKER" ]]; then delete_system_user "$REALM_USER"; rm -f "$REALM_USER_MARKER"; fi
    if [[ -f "$REALM_GROUP_MARKER" ]]; then delete_system_group "$REALM_GROUP"; rm -f "$REALM_GROUP_MARKER"; fi

    if [[ -f "$HY2_USER_MARKER" ]]; then delete_system_user "$HY2_USER"; rm -f "$HY2_USER_MARKER"; fi
    if [[ -f "$HY2_GROUP_MARKER" ]]; then delete_system_group "$HY2_GROUP"; rm -f "$HY2_GROUP_MARKER"; fi
    if [[ -f "$SNELL6_USER_MARKER" ]]; then delete_system_user "$SNELL6_USER"; rm -f "$SNELL6_USER_MARKER"; fi
    if [[ -f "$SNELL6_GROUP_MARKER" ]]; then delete_system_group "$SNELL6_GROUP"; rm -f "$SNELL6_GROUP_MARKER"; fi
    if [[ -f "$SNELL_USER_MARKER" ]]; then delete_system_user "$SNELL_USER"; rm -f "$SNELL_USER_MARKER"; fi
    if [[ -f "$SNELL_GROUP_MARKER" ]]; then delete_system_group "$SNELL_GROUP"; rm -f "$SNELL_GROUP_MARKER"; fi

    [[ -f "$TG_MONITOR_CRON_FILE" ]] && sed -i "/ss2022-tg-monitor/d" "$TG_MONITOR_CRON_FILE" 2>/dev/null || true
    rm -f "$SINGBOX_OPENRC_PID" "$XRAY_OPENRC_PID" "$SNELL_OPENRC_PID" "$REALM_OPENRC_PID"
    rm -rf /run/ss2022-tg-monitor.lockdir
    rm -rf /tmp/ss2022-* 2>/dev/null || true
    service_daemon_reload || true
    echo -e "${GREEN}✔ vps-bootstrap 协议核心、服务与运行文件已清理完成。${PLAIN}"
    echo -e "${YELLOW}[保留] BBR / DNS / SSH 端口 / IPv4-IPv6 地址优先级等用户主动系统设置保持当前状态。${PLAIN}"
    exit 0
}
get_singbox_version_raw() {
    if [[ -x "$SINGBOX_BIN" ]]; then
        "$SINGBOX_BIN" version 2>/dev/null | head -n1 | awk '{print $3}'
    fi
}

get_xray_version_raw() {
    if [[ -x "$XRAY_BIN" ]]; then
        "$XRAY_BIN" version 2>/dev/null | head -n1 | awk '{print $2}'
    fi
}

get_snell_version_raw() {
    [[ -x "$SNELL_BIN" ]] && printf '%s\n' "$SNELL_VERSION" || true
}

get_realm_version_raw() {
    if [[ -x "$REALM_BIN" ]]; then
        "$REALM_BIN" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n1
    fi
}

component_current_version() {
    case "$1" in
        singbox) get_singbox_version_raw ;;
        xray) get_xray_version_raw ;;
        snell) get_snell_version_raw ;;
        realm) get_realm_version_raw ;;
    esac
}

component_recommended_version() {
    case "$1" in
        singbox) echo "$SINGBOX_VERSION" ;;
        xray) echo "$XRAY_VERSION" ;;
        snell) echo "$SNELL_VERSION" ;;
        realm) echo "$REALM_VERSION" ;;
    esac
}

component_label() {
    case "$1" in
        singbox) echo "sing-box" ;;
        xray) echo "Xray-core" ;;
        snell) echo "Snell Server" ;;
        realm) echo "Realm" ;;
    esac
}

component_bin_path() {
    case "$1" in
        singbox) echo "$SINGBOX_BIN" ;;
        xray) echo "$XRAY_BIN" ;;
        snell) echo "$SNELL_BIN" ;;
        realm) echo "$REALM_BIN" ;;
    esac
}

component_service_name() {
    case "$1" in
        singbox) echo "sing-box" ;;
        xray) echo "$XRAY_SERVICE_NAME" ;;
        snell) echo "snell-v5" ;;
        realm) echo "$REALM_SERVICE_NAME" ;;
    esac
}

component_config_exists() {
    case "$1" in
        singbox) [[ -f "$SINGBOX_CONF" ]] ;;
        xray) [[ -f "$XRAY_CONF" ]] ;;
        snell) [[ -f "$SNELL_CONF" ]] ;;
        realm) [[ -f "$REALM_CONF" ]] ;;
    esac
}

component_validate_existing_config() {
    local c="$1"
    case "$c" in
        singbox)
            [[ -f "$SINGBOX_CONF" ]] || return 0
            "$SINGBOX_BIN" check -c "$SINGBOX_CONF"
            ;;
        xray)
            [[ -f "$XRAY_CONF" ]] || return 0
            "$XRAY_BIN" run -test -format json -config "$XRAY_CONF"
            ;;
        snell)
            [[ -f "$SNELL_CONF" ]] || return 0
            snell_binary_works "$SNELL_BIN"
            ;;
        realm)
            [[ -f "$REALM_CONF" ]] || return 0
            "$REALM_BIN" --version >/dev/null 2>&1
            ;;
    esac
}

component_install_recommended() {
    local c="$1" label bin svc tmp old_active=0 had_bin=0 ok=0
    label=$(component_label "$c")
    bin=$(component_bin_path "$c")
    svc=$(component_service_name "$c")
    tmp=$(mktemp -d /tmp/ss2022-core-upgrade.XXXXXX) || return 1

    if [[ -x "$bin" ]]; then
        cp -a "$bin" "$tmp/old.bin" || { rm -rf "$tmp"; return 1; }
        had_bin=1
    fi
    service_is_active "$svc" && old_active=1 || true

    echo -e "${YELLOW}>> ${label}: 安装/修复到脚本推荐版本 $(component_recommended_version "$c")...${PLAIN}"
    case "$c" in
        singbox) install_singbox_core && ok=1 ;;
        xray) install_xray_core && ok=1 ;;
        snell) install_snell_v5_core && write_snell_service && ok=1 ;;
        realm) install_realm_core && ok=1 ;;
    esac

    if [[ $ok -eq 1 ]] && ! component_validate_existing_config "$c"; then
        echo -e "${RED}[错误] 新 ${label} 无法兼容当前配置，开始恢复旧二进制。${PLAIN}"
        ok=0
    fi

    if [[ $ok -eq 1 ]] && component_config_exists "$c"; then
        service_daemon_reload >/dev/null 2>&1 || true
        if ! service_restart "$svc" >/dev/null 2>&1; then
            echo -e "${RED}[错误] ${label} 新版本启动失败，开始回滚。${PLAIN}"
            ok=0
        else
            sleep 1
            service_is_active "$svc" || ok=0
        fi
    fi

    if [[ $ok -ne 1 ]]; then
        if [[ $had_bin -eq 1 && -f "$tmp/old.bin" ]]; then
            install -m 755 "$tmp/old.bin" "$bin" || true
        elif [[ $had_bin -eq 0 ]]; then
            rm -f "$bin"
        fi
        service_daemon_reload >/dev/null 2>&1 || true
        [[ $old_active -eq 1 ]] && service_restart "$svc" >/dev/null 2>&1 || true
        rm -rf "$tmp"
        echo -e "${RED}[错误] ${label} 升级/修复失败，已尽力恢复原核心。${PLAIN}"
        return 1
    fi

    rm -rf "$tmp"
    echo -e "${GREEN}✔ ${label} 当前版本: $(component_current_version "$c")${PLAIN}"
    return 0
}

fetch_github_latest_tag() {
    local repo="$1"
    curl -fsSL --retry 1 --connect-timeout 5 --max-time 12 \
      -H 'Accept: application/vnd.github+json' \
      "https://api.github.com/repos/${repo}/releases/latest" 2>/dev/null \
      | jq -r '.tag_name // empty' 2>/dev/null | sed 's/^v//'
}

show_component_versions() {
    local sb xr sn re
    sb=$(get_singbox_version_raw); sb=${sb:-未安装}
    xr=$(get_xray_version_raw); xr=${xr:-未安装}
    sn=$(get_snell_version_raw); sn=${sn:-未安装}
    re=$(get_realm_version_raw); re=${re:-未安装}
    clear
    echo -e "${CYAN}════════════════════ 组件版本管理 ════════════════════${PLAIN}"
    echo "【协议核心】"
    printf '  sing-box      已安装: %-12s 推荐: %s\n' "$sb" "$SINGBOX_VERSION"
    printf '  Xray-core     已安装: %-12s 推荐: %s\n' "$xr" "$XRAY_VERSION"
    if platform_is_alpine; then
        printf '  Snell Server  已安装: %-12s 推荐: %s  [Alpine 暂不支持]\n' "$sn" "$SNELL_VERSION"
    else
        printf '  Snell Server  已安装: %-12s 推荐: %s\n' "$sn" "$SNELL_VERSION"
    fi
    echo ""
    printf '  Snell v6      已安装: %-12s 推荐: %s\n' "$([[ -x "$SNELL6_BIN" ]] && echo "$SNELL6_VERSION" || echo 未安装)" "$SNELL6_VERSION"
    echo "【网络组件】"
    printf '  Realm         已安装: %-12s 推荐: %s\n' "$re" "$REALM_VERSION"
    if command -v warp-cli >/dev/null 2>&1; then
        echo "  Cloudflare WARP: 已安装（版本由 Cloudflare 客户端自身管理）"
    else
        echo "  Cloudflare WARP: 未安装"
    fi
}

check_upstream_versions() {
    clear
    echo -e "${CYAN}════════════════════ 上游版本检查 ════════════════════${PLAIN}"
    echo "说明：仅查询并提示，不会自动安装官方 Latest。"
    echo ""
    local latest current
    current=$(get_singbox_version_raw); current=${current:-未安装}
    latest=$(fetch_github_latest_tag 'SagerNet/sing-box'); latest=${latest:-查询失败}
    printf 'sing-box      当前 %-12s 推荐 %-12s 上游 %s\n' "$current" "$SINGBOX_VERSION" "$latest"
    current=$(get_xray_version_raw); current=${current:-未安装}
    latest=$(fetch_github_latest_tag 'XTLS/Xray-core'); latest=${latest:-查询失败}
    printf 'Xray-core     当前 %-12s 推荐 %-12s 上游 %s\n' "$current" "$XRAY_VERSION" "$latest"
    current=$(get_snell_version_raw); current=${current:-未安装}
    printf 'Snell Server  当前 %-12s 推荐 %-12s 上游 %s\n' "$current" "$SNELL_VERSION" "请以 Surge 官方发布为准"
    current=$(get_realm_version_raw); current=${current:-未安装}
    latest=$(fetch_github_latest_tag 'zhboner/realm'); latest=${latest:-查询失败}
    printf 'Realm         当前 %-12s 推荐 %-12s 上游 %s\n' "$current" "$REALM_VERSION" "$latest"
    echo ""
    echo -e "${YELLOW}上游 Latest 不代表本脚本已验证。请优先使用脚本推荐版本。${PLAIN}"
    pause
}

component_single_menu() {
    local c="$1" label current recommended choice
    if platform_is_alpine && [[ "$c" == "snell" ]]; then
        platform_feature_unavailable "Snell v5（Surge 官方 snell-server）"
        pause
        return
    fi
    label=$(component_label "$c")
    while true; do
        clear
        current=$(component_current_version "$c"); current=${current:-未安装}
        recommended=$(component_recommended_version "$c")
        echo -e "${CYAN}════════════════════ ${label} ════════════════════${PLAIN}"
        echo "当前版本 : $current"
        echo "推荐版本 : $recommended"
        echo ""
        echo "  1. 升级 / 重装到推荐版本"
        echo "  2. 查看当前版本"
        echo "  0. 返回"
        read -rp "请选择 [0-2]: " choice
        case "$choice" in
            1) component_install_recommended "$c"; pause ;;
            2) current=$(component_current_version "$c"); echo "${label}: ${current:-未安装}"; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

upgrade_all_to_recommended() {
    local c current target failed=0
    for c in singbox xray snell realm; do
        if platform_is_alpine && [[ "$c" == "snell" ]]; then
            echo -e "${YELLOW}○ Snell Server：Alpine 3.21 暂不支持官方 snell-server，跳过。${PLAIN}"
            continue
        fi
        current=$(component_current_version "$c")
        target=$(component_recommended_version "$c")
        if [[ -z "$current" ]]; then
            case "$c" in
                singbox) [[ -f "$SINGBOX_CONF" ]] || continue ;;
                xray) [[ -f "$XRAY_CONF" ]] || continue ;;
                snell) [[ -f "$SNELL_CONF" ]] || continue ;;
                realm) [[ -f "$REALM_CONF" || -f "$FORWARDING_FILE" ]] || continue ;;
            esac
        fi
        if [[ "$current" == "$target" ]]; then
            echo -e "${GREEN}✔ $(component_label "$c") 已是推荐版本 $target${PLAIN}"
            continue
        fi
        component_install_recommended "$c" || failed=1
    done
    [[ $failed -eq 0 ]]
}

component_version_management() {
    while true; do
        show_component_versions
        echo ""
        echo "  1. sing-box"
        echo "  2. Xray-core"
        if platform_is_alpine; then
            echo "  3. Snell Server            [Alpine 暂不支持]"
        else
            echo "  3. Snell Server"
        fi
        echo "  4. Realm"
        echo "  5. 检查官方上游版本（仅提示）"
        echo "  6. 全部升级到脚本推荐版本"
        echo "  0. 返回"
        echo -e "${CYAN}═════════════════════════════════════════════════════════${PLAIN}"
        read -rp "请选择 [0-6]: " c
        case "$c" in
            1) component_single_menu singbox ;;
            2) component_single_menu xray ;;
            3) component_single_menu snell ;;
            4) component_single_menu realm ;;
            5) check_upstream_versions ;;
            6) upgrade_all_to_recommended; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

# ==============================================================================
# [13] 脚本自更新
# ==============================================================================

extract_script_version() {
    local file="$1"
    sed -n 's/^SCRIPT_VERSION="\([^"]*\)".*/\1/p' "$file" 2>/dev/null | head -n1
}

script_source_path() {
    local src="${BASH_SOURCE[0]}"
    readlink -f "$src" 2>/dev/null || printf '%s\n' "$src"
}

proxy_shortcut_is_project_managed() {
    local target=""
    [[ -L "$SCRIPT_PROXY_LINK" ]] || return 1
    target=$(readlink "$SCRIPT_PROXY_LINK" 2>/dev/null || true)
    [[ "$target" == "$SCRIPT_INSTALL_PATH" || "$target" == "${SCRIPT_INSTALL_PATH##*/}" ]]
}

ensure_proxy_shortcut() {
    if [[ -e "$SCRIPT_PROXY_LINK" || -L "$SCRIPT_PROXY_LINK" ]]; then
        if ! proxy_shortcut_is_project_managed; then
            echo -e "${YELLOW}[提示] ${SCRIPT_PROXY_LINK} 已被其它文件或链接占用，保留原内容；仍可使用 ${SCRIPT_INSTALL_PATH}。${PLAIN}"
            return 0
        fi
        rm -f "$SCRIPT_PROXY_LINK" || return 1
    fi
    ln -s "$SCRIPT_INSTALL_PATH" "$SCRIPT_PROXY_LINK"
}

compare_script_versions() {
    # 输出：
    #   equal         两版本相同
    #   remote_newer  第二个版本更新
    #   remote_older  第二个版本更旧
    #   unknown       无法按 vX.Y.Z[-devN] 规则比较
    local current="$1"
    local remote="$2"
    local c_major c_minor c_patch c_dev r_major r_minor r_patch r_dev
    local c_is_dev=0 r_is_dev=0

    if [[ "$current" =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+)(-dev([0-9]+))?$ ]]; then
        c_major="${BASH_REMATCH[1]}"
        c_minor="${BASH_REMATCH[2]}"
        c_patch="${BASH_REMATCH[3]}"
        if [[ -n "${BASH_REMATCH[4]:-}" ]]; then
            c_is_dev=1
            c_dev="${BASH_REMATCH[5]}"
        else
            c_dev=0
        fi
    else
        echo "unknown"
        return
    fi

    if [[ "$remote" =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+)(-dev([0-9]+))?$ ]]; then
        r_major="${BASH_REMATCH[1]}"
        r_minor="${BASH_REMATCH[2]}"
        r_patch="${BASH_REMATCH[3]}"
        if [[ -n "${BASH_REMATCH[4]:-}" ]]; then
            r_is_dev=1
            r_dev="${BASH_REMATCH[5]}"
        else
            r_dev=0
        fi
    else
        echo "unknown"
        return
    fi

    local c r
    for c_r in major minor patch; do
        case "$c_r" in
            major) c="$c_major"; r="$r_major" ;;
            minor) c="$c_minor"; r="$r_minor" ;;
            patch) c="$c_patch"; r="$r_patch" ;;
        esac
        if (( 10#$r > 10#$c )); then
            echo "remote_newer"
            return
        elif (( 10#$r < 10#$c )); then
            echo "remote_older"
            return
        fi
    done

    # 同一正式版本号下：正式版 > dev 版。
    if (( c_is_dev == 1 && r_is_dev == 0 )); then
        echo "remote_newer"
        return
    elif (( c_is_dev == 0 && r_is_dev == 1 )); then
        echo "remote_older"
        return
    elif (( c_is_dev == 0 && r_is_dev == 0 )); then
        echo "equal"
        return
    fi

    if (( 10#$r_dev > 10#$c_dev )); then
        echo "remote_newer"
    elif (( 10#$r_dev < 10#$c_dev )); then
        echo "remote_older"
    else
        echo "equal"
    fi
}

check_script_update() {
    clear
    echo -e "${CYAN}════════════════════ 检查脚本更新 ════════════════════${PLAIN}"
    echo "更新源 : ${SCRIPT_UPDATE_URL}"
    echo ""

    command -v curl >/dev/null 2>&1 || {
        echo -e "${RED}[错误] 未检测到 curl，无法检查更新。${PLAIN}"
        pause
        return
    }

    local tmp remote_version running_file running_version installed_version
    local running_hash installed_hash remote_hash cache_bust relation
    local install_reason=""
    local ans

    running_file=$(script_source_path)
    running_version=$(extract_script_version "$running_file")
    [[ -n "$running_version" ]] || running_version="$SCRIPT_VERSION"

    if [[ -f "$SCRIPT_INSTALL_PATH" ]]; then
        installed_version=$(extract_script_version "$SCRIPT_INSTALL_PATH")
        installed_hash=$(sha256sum "$SCRIPT_INSTALL_PATH" 2>/dev/null | awk '{print $1}')
    else
        installed_version="未安装"
        installed_hash=""
    fi

    running_hash=$(sha256sum "$running_file" 2>/dev/null | awk '{print $1}')

    tmp=$(mktemp /tmp/ss2022-update.sh.XXXXXX) || {
        echo -e "${RED}[错误] 无法创建临时文件。${PLAIN}"
        pause
        return
    }
    cache_bust=$(date +%s)

    echo -e "${YELLOW}>> 正在从 GitHub main 获取最新脚本...${PLAIN}"
    # GitHub Raw 与 GitHub REST Contents API 使用不同域名；只在 Raw 失败时尝试官方备用源。
    # 公有仓库可匿名访问 API，不执行第三方镜像脚本，不绕过 TLS 验证。
    local raw_rc=0 api_rc=0 api_url=""
    if curl -fsSL --retry 0 --connect-timeout 8 --max-time 60 \
        -H 'Cache-Control: no-cache' \
        "${SCRIPT_UPDATE_URL}?t=${cache_bust}" -o "$tmp"; then
        :
    else
        raw_rc=$?
        echo -e "${YELLOW}[提示] GitHub Raw 下载失败（curl $raw_rc），尝试 GitHub 官方 Contents API...${PLAIN}"
        api_url="https://api.github.com/repos/Jackyhuang83/vps-bootstrap/contents/ss2022.sh?ref=main&t=${cache_bust}"
        if curl -fsSL --retry 0 --connect-timeout 8 --max-time 60 \
            -H 'Accept: application/vnd.github.raw+json' \
            -H 'Cache-Control: no-cache' \
            -H 'User-Agent: vps-bootstrap-updater' \
            "$api_url" -o "$tmp"; then
            echo -e "${GREEN}[通过] GitHub 官方 API 备用源下载成功。${PLAIN}"
        else
            api_rc=$?
            rm -f "$tmp"
            echo -e "${RED}[错误] GitHub Raw 和官方 API 均无法下载；旧脚本未修改。${PLAIN}"
            echo "  Raw curl 退出码: $raw_rc；API curl 退出码: $api_rc"
            if [[ "$raw_rc" == 6 || "$raw_rc" == 28 || "$api_rc" == 6 || "$api_rc" == 28 ]]; then
                echo "  存在 DNS 解析/连接超时。可只读检查：getent ahosts raw.githubusercontent.com；getent ahosts api.github.com"
                echo "  不建议通过关闭证书验证或替换未经验证的脚本来解决。"
            fi
            pause
            return
        fi
    fi

    # 只接受本项目脚本，避免 URL / CDN 异常返回 HTML 或其它内容后被直接执行。
    if ! grep -q '^# 项目名称: vps-bootstrap / ss2022.sh$' "$tmp"; then
        rm -f "$tmp"
        echo -e "${RED}[错误] 下载内容不是有效的 vps-bootstrap/ss2022.sh，已拒绝更新。${PLAIN}"
        pause
        return
    fi
    if ! bash -n "$tmp"; then
        rm -f "$tmp"
        echo -e "${RED}[错误] GitHub 脚本未通过 Bash 语法检查，已拒绝更新。${PLAIN}"
        pause
        return
    fi

    remote_version=$(extract_script_version "$tmp")
    if [[ -z "$remote_version" ]]; then
        rm -f "$tmp"
        echo -e "${RED}[错误] 无法读取远程 SCRIPT_VERSION，已拒绝更新。${PLAIN}"
        pause
        return
    fi

    remote_hash=$(sha256sum "$tmp" | awk '{print $1}')
    relation=$(compare_script_versions "$running_version" "$remote_version")

    echo "当前运行 : ${running_version}"
    echo "系统安装 : ${installed_version}"
    echo "GitHub main: ${remote_version}"
    echo ""
    echo "运行 SHA : ${running_hash:-无法读取}"
    echo "安装 SHA : ${installed_hash:-未安装}"
    echo "远程 SHA : ${remote_hash}"
    echo ""

    # 情况 1：当前正在运行的文件与 GitHub main 完全一致。
    if [[ -n "$running_hash" && "$running_hash" == "$remote_hash" ]]; then
        if [[ -n "$installed_hash" && "$installed_hash" == "$remote_hash" ]]; then
            rm -f "$tmp"
            echo -e "${GREEN}✔ 当前运行脚本、系统安装脚本与 GitHub main 完全一致。${PLAIN}"
            pause
            return
        fi

        echo -e "${YELLOW}当前运行脚本已与 GitHub main 一致，但系统安装版本仍不一致。${PLAIN}"
        echo "可以把当前 GitHub main 版本同步安装到：${SCRIPT_INSTALL_PATH}"
        install_reason="sync_install"
    else
        case "$relation" in
            remote_newer)
                echo -e "${GREEN}检测到脚本更新：${running_version} → ${remote_version}${PLAIN}"
                install_reason="remote_newer"
                ;;
            remote_older)
                rm -f "$tmp"
                echo -e "${YELLOW}GitHub main 版本比当前运行版本更旧：${remote_version} < ${running_version}${PLAIN}"
                echo "为避免误降级，本工具不会自动覆盖当前版本。"
                echo ""
                echo "如果你刚从测试文件运行了新版，请先把新版 ss2022.sh 提交到 GitHub main，"
                echo "之后再使用“检查脚本更新”。"
                pause
                return
                ;;
            equal)
                echo -e "${YELLOW}检测到同版本号内容变化：${running_version}${PLAIN}"
                echo "版本号相同，但当前运行文件与 GitHub main 的 SHA256 不同。"
                install_reason="same_version_changed"
                ;;
            *)
                echo -e "${YELLOW}检测到脚本内容不同，但无法可靠判断版本新旧。${PLAIN}"
                echo "当前运行：${running_version}"
                echo "GitHub main：${remote_version}"
                echo "为避免误降级，默认不自动覆盖。"
                rm -f "$tmp"
                pause
                return
                ;;
        esac
    fi

    echo ""
    echo "更新将："
    echo "  1. 备份当前系统安装脚本到 ${SCRIPT_BACKUP_PATH}"
    echo "  2. 安装 GitHub main 脚本到 ${SCRIPT_INSTALL_PATH}"
    echo "  3. 若 ${SCRIPT_PROXY_LINK} 未被其它程序占用，则保持该快捷命令"
    echo "  4. 自动重新进入安装后的管理面板"
    echo ""

    read -rp "确认安装 / 更新？[y/N]: " ans
    if [[ ! "$ans" =~ ^[Yy]$ ]]; then
        rm -f "$tmp"
        echo "已取消更新。"
        pause
        return
    fi

    # 覆盖前保存最近一个系统安装版本。安装失败时立即恢复。
    if [[ -f "$SCRIPT_INSTALL_PATH" ]]; then
        cp -a "$SCRIPT_INSTALL_PATH" "$SCRIPT_BACKUP_PATH" || {
            rm -f "$tmp"
            echo -e "${RED}[错误] 无法备份当前脚本，已取消更新。${PLAIN}"
            pause
            return
        }
    fi

    if ! install -m 0755 "$tmp" "$SCRIPT_INSTALL_PATH"; then
        [[ -f "$SCRIPT_BACKUP_PATH" ]] && install -m 0755 "$SCRIPT_BACKUP_PATH" "$SCRIPT_INSTALL_PATH" 2>/dev/null || true
        rm -f "$tmp"
        echo -e "${RED}[错误] 新脚本安装失败，已尝试恢复旧版本。${PLAIN}"
        pause
        return
    fi
    rm -f "$tmp"

    if ! bash -n "$SCRIPT_INSTALL_PATH"; then
        echo -e "${RED}[错误] 安装后的脚本语法校验失败，正在恢复旧版本。${PLAIN}"
        [[ -f "$SCRIPT_BACKUP_PATH" ]] && install -m 0755 "$SCRIPT_BACKUP_PATH" "$SCRIPT_INSTALL_PATH" 2>/dev/null || true
        pause
        return
    fi

    ensure_proxy_shortcut || echo -e "${YELLOW}[提示] proxy 快捷命令创建失败，不影响 ss2022 主命令。${PLAIN}"
    echo -e "${GREEN}✔ 脚本安装 / 更新完成：$(extract_script_version "$SCRIPT_INSTALL_PATH")${PLAIN}"
    echo "正在重新进入安装后的管理面板..."
    sleep 1
    exec "$SCRIPT_INSTALL_PATH"
}

# ==============================================================================
# [14] 菜单与程序入口
# ==============================================================================


snell6_load() {
    [[ "${SNELL6_MODULE_LOADED:-0}" == 1 ]] && return 0
    local tmp sha
    tmp=$(mktemp /tmp/ss2022-snell6-module.XXXXXX) || return 1
    if ! curl -4 -fsSL --connect-timeout 12 --max-time 50 -o "$tmp" "$SNELL6_MODULE_URL"; then
        rm -f "$tmp"
        tmp=$(mktemp /tmp/ss2022-snell6-module.XXXXXX) || return 1
        if ! curl -6 -fsSL --connect-timeout 12 --max-time 50 -o "$tmp" "$SNELL6_MODULE_URL"; then
            rm -f "$tmp"; echo "[错误] Snell v6 模块下载失败。"; return 1
        fi
    fi
    sha=$(sha256sum "$tmp" | awk '{print $1}')
    if [[ "$sha" != "$SNELL6_MODULE_SHA256" ]] ||
       ! grep -Fqx '# MODULE: OFFICIAL_SURGE_SNELL6_V1' "$tmp" ||
       ! bash -n "$tmp"; then
        rm -f "$tmp"; echo "[错误] Snell v6 模块校验失败；拒绝执行。"; return 1
    fi
    # shellcheck disable=SC1090
    source "$tmp"
    rm -f "$tmp"
    SNELL6_MODULE_LOADED=1
}
hy2_load() {
    [[ "${HY2_MODULE_LOADED:-0}" == 1 ]] && return 0
    local tmp sha
    tmp=$(mktemp /tmp/ss2022-hy2-module.XXXXXX) || return 1
    if ! curl -4 -fsSL --connect-timeout 12 --max-time 50 -o "$tmp" "$HY2_MODULE_URL"; then
        rm -f "$tmp"
        tmp=$(mktemp /tmp/ss2022-hy2-module.XXXXXX) || return 1
        if ! curl -6 -fsSL --connect-timeout 12 --max-time 50 -o "$tmp" "$HY2_MODULE_URL"; then
            rm -f "$tmp"; echo "[错误] HY2 模块下载失败。"; return 1
        fi
    fi
    sha=$(sha256sum "$tmp" | awk '{print $1}')
    if [[ "$sha" != "$HY2_MODULE_SHA256" ]] ||
       ! grep -Fqx '# MODULE: OFFICIAL_HYSTERIA2_V1' "$tmp" ||
       ! bash -n "$tmp"; then
        rm -f "$tmp"; echo "[错误] HY2 模块校验失败，拒绝执行。"; return 1
    fi
    # shellcheck disable=SC1090
    source "$tmp"
    rm -f "$tmp"
    HY2_MODULE_LOADED=1
}
hy2_protocol_menu() {
    if platform_is_alpine || [[ "$PLATFORM_INIT" != systemd ]]; then
        echo "[提示] HY2 第一阶段仅开放 Debian/Ubuntu + systemd。"
        pause; return
    fi
    hy2_load || { pause; return; }
    protocol_action_menu "Hysteria 2（官方独立服务，UDP）" deploy_hy2 update_hy2 delete_hy2
}
snell6_protocol_menu() {
    if platform_is_alpine || [[ "$PLATFORM_INIT" != systemd ]]; then
        echo "[提示] Surge 官方 Snell v6 当前仅开放 Debian/Ubuntu + systemd。"
        pause; return
    fi
    snell6_load || { pause; return; }
    protocol_action_menu "Snell v6（Surge 官方）" deploy_snell_v6 update_snell_v6 delete_snell_v6
}

protocol_management() {
    while true; do
        clear
        echo -e "$CYAN════════════════════ 协议管理 ════════════════════$PLAIN"
        echo "  1. SS2022"
        echo "  2. SS2022 + ShadowTLS v3（增强伪装）"
        echo "  3. VLESS Reality"
        if platform_is_alpine; then
            echo "  4. Snell v5                [Alpine 暂不支持]"
        else
            echo "  4. Snell v5"
        fi
        echo "  5. Snell v6（Surge 官方）"
        echo "  6. Hysteria 2（HY2 / QUIC-UDP）"
        echo "  0. 返回"
        echo -e "$CYAN═══════════════════════════════════════════════════$PLAIN"
        read -rp "请选择 [0-6]: " c
        case "$c" in
            1) protocol_action_menu "SS2022" deploy_ss2022 update_ss2022 delete_ss2022 ;;
            2) protocol_action_menu "SS2022 + ShadowTLS v3" deploy_shadowtls update_shadowtls delete_shadowtls ;;
            3) protocol_action_menu "VLESS Reality" deploy_vless_reality update_vless_reality delete_vless_reality ;;
            4)
                if platform_is_alpine; then
                    platform_feature_unavailable "Snell v5（Surge 官方 snell-server）"
                    pause
                else
                    protocol_action_menu "Snell v5" deploy_snell_v5 update_snell_v5 delete_snell_v5
                fi
                ;;
            5) snell6_protocol_menu ;;
            6) hy2_protocol_menu ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}
follow_service_log() {
    local service="$1"
    service_log_follow "$service"
}
restart_service_safe() {
    local service="$1" label="$2"
    if service_restart "$service"; then
        echo -e "$GREEN✔ $label 已重启。$PLAIN"
    else
        service_log_tail "$service" 30 || true
        return 1
    fi
}
# Xray 的二进制安装状态不等于 VLESS 节点已经部署；单独验收其启动生命周期。
# 不操作系统可能已有的 xray.service，仅针对本项目 ss2022-xray。
xray_restart_diagnostics() {
    echo -e "${YELLOW}===== ss2022-xray 状态 =====${PLAIN}"
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        systemctl show "$XRAY_SERVICE_NAME" \
            -p LoadState -p ActiveState -p SubState -p Result --no-pager 2>/dev/null || true
    else
        service_status_output "$XRAY_SERVICE_NAME" || true
    fi
    echo -e "${YELLOW}===== 最近 20 条服务日志 =====${PLAIN}"
    service_log_tail "$XRAY_SERVICE_NAME" 20 || true
}

restart_xray_safe() {
    local confirm=""
    if [[ ! -x "$XRAY_BIN" ]]; then
        echo -e "${RED}[错误] Xray 核心不存在或不可执行：$XRAY_BIN${PLAIN}"
        echo "[提示] 请先通过 VLESS Reality 部署功能安装核心。"
        return 1
    fi
    if [[ ! -f "$XRAY_CONF" ]]; then
        echo -e "${YELLOW}[提示] Xray 26.3.27 核心已安装，但尚无本工具箱的 VLESS 配置，不能通过重启创建节点。${PLAIN}"
        if json_has_inbound_tag "$TAG_VLESS"; then
            echo "[提示] 检测到旧版 sing-box VLESS，先确认节点迁移状态；不会自动切换核心。"
        else
            echo "[提示] 请使用：协议管理 → VLESS Reality → 部署。"
        fi
        return 1
    fi
    if ! command -v jq >/dev/null 2>&1; then
        echo -e "${RED}[错误] 缺少 jq，无法验证 Xray 的 VLESS 节点配置。${PLAIN}"
        return 1
    fi
    if ! xray_vless_exists; then
        echo -e "${RED}[错误] Xray 配置缺少 vless-reality-in 入口，拒绝盲目重启。${PLAIN}"
        echo "[提示] 请检查 VLESS Reality 部署状态，不会自动改写配置。"
        return 1
    fi
    if ! "$XRAY_BIN" run -test -format json -config "$XRAY_CONF" >/dev/null 2>&1; then
        echo -e "${RED}[错误] Xray 配置预检失败，未执行重启。${PLAIN}"
        echo "[提示] 可在 SSH 中运行 Xray 的 run -test 命令查看具体配置错误；不会覆盖现有配置。"
        return 1
    fi

    if ! service_exists "$XRAY_SERVICE_NAME"; then
        echo -e "${YELLOW}[提示] Xray 节点配置存在，但本工具箱的 $XRAY_SERVICE_NAME 服务未注册。${PLAIN}"
        read -rp "是否重建本工具箱专用的 Xray 服务（不修改节点配置）？[y/N]: " confirm || return 1
        if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
            echo "[提示] 未注册服务，已取消操作。"
            return 1
        fi
        if ! write_xray_service; then
            echo -e "${RED}[错误] Xray 服务注册失败。${PLAIN}"
            xray_restart_diagnostics
            return 1
        fi
    fi

    echo -e "${YELLOW}>> 正在重启 $XRAY_SERVICE_NAME...${PLAIN}"
    if ! service_restart "$XRAY_SERVICE_NAME"; then
        echo -e "${RED}[错误] Xray 重启命令失败。${PLAIN}"
        xray_restart_diagnostics
        return 1
    fi
    sleep 2
    if ! service_is_active "$XRAY_SERVICE_NAME"; then
        echo -e "${RED}[错误] 重启命令已返回，但 Xray 未保持运行。${PLAIN}"
        xray_restart_diagnostics
        return 1
    fi
    echo -e "${GREEN}✔ ss2022-xray 已重启并确认处于运行状态。${PLAIN}"
    return 0
}
server_tool_pkg_manager() {
    if command -v apt-get >/dev/null 2>&1; then
        echo "apt"
    elif command -v dnf >/dev/null 2>&1; then
        echo "dnf"
    elif command -v yum >/dev/null 2>&1; then
        echo "yum"
    elif command -v apk >/dev/null 2>&1; then
        echo "apk"
    else
        echo "unknown"
    fi
}

server_tool_get_ip_profile() {
    local ipv4="$1" ipv6="$2" target meta hosting proxy mobile org asn isp country region city location
    local scam_html score risk_label

    SERVER_INFO_IPV4="$ipv4"
    SERVER_INFO_IPV6="$ipv6"
    SERVER_INFO_IP_TYPE="未知"
    SERVER_INFO_IP_RISK="未获取"
    SERVER_INFO_ISP="未知"
    SERVER_INFO_ASN="未知"
    SERVER_INFO_LOCATION="未知"

    target="$ipv4"
    [[ -n "$target" ]] || target="$ipv6"
    [[ -n "$target" ]] || return 0

    # ip-api 免费接口用于轻量判定 hosting / proxy / mobile；查询失败时保持“未知”。
    meta=$(curl -fsS --connect-timeout 3 --max-time 5 \
        "http://ip-api.com/json/${target}?fields=status,message,country,regionName,city,isp,org,as,hosting,proxy,mobile,query" \
        2>/dev/null || true)

    if [[ -n "$meta" ]] && jq -e '.status=="success"' >/dev/null 2>&1 <<<"$meta"; then
        hosting=$(jq -r '.hosting // false' <<<"$meta")
        proxy=$(jq -r '.proxy // false' <<<"$meta")
        mobile=$(jq -r '.mobile // false' <<<"$meta")
        org=$(jq -r '.org // empty' <<<"$meta")
        isp=$(jq -r '.isp // empty' <<<"$meta")
        asn=$(jq -r '.as // empty' <<<"$meta")
        country=$(jq -r '.country // empty' <<<"$meta")
        region=$(jq -r '.regionName // empty' <<<"$meta")
        city=$(jq -r '.city // empty' <<<"$meta")

        SERVER_INFO_ISP="${isp:-${org:-未知}}"
        SERVER_INFO_ASN="${asn:-未知}"

        location=""
        [[ -n "$country" ]] && location="$country"
        [[ -n "$region" ]] && location="${location:+${location} / }${region}"
        [[ -n "$city" ]] && location="${location:+${location} / }${city}"
        SERVER_INFO_LOCATION="${location:-未知}"

        if [[ "$hosting" == "true" ]]; then
            SERVER_INFO_IP_TYPE="数据中心"
        elif [[ "$mobile" == "true" ]]; then
            SERVER_INFO_IP_TYPE="移动网络"
        elif [[ "$proxy" == "true" ]]; then
            SERVER_INFO_IP_TYPE="代理/VPN"
        else
            SERVER_INFO_IP_TYPE="宽带/其他"
        fi
    fi

    # Scamalytics 网页公开查询结果中包含 Fraud Score；失败时不影响系统信息展示。
    scam_html=$(curl -A "Mozilla/5.0" -fsSL --connect-timeout 3 --max-time 6 \
        "https://scamalytics.com/ip/${target}" 2>/dev/null || true)

    if [[ -n "$scam_html" ]]; then
        score=$(printf '%s' "$scam_html" \
            | tr '\n' ' ' \
            | grep -oE '"score"[[:space:]]*:[[:space:]]*"?[0-9]{1,3}"?' \
            | head -n1 \
            | grep -oE '[0-9]{1,3}' || true)

        if [[ -z "$score" ]]; then
            score=$(printf '%s' "$scam_html" \
                | tr '\n' ' ' \
                | sed -nE 's/.*Fraud Score:[[:space:]]*([0-9]{1,3}).*/\1/p' \
                | head -n1 || true)
        fi

        if [[ "$score" =~ ^[0-9]+$ ]] && [[ "$score" -le 100 ]]; then
            if [[ "$score" -le 19 ]]; then
                risk_label="低风险"
            elif [[ "$score" -le 59 ]]; then
                risk_label="中等风险"
            elif [[ "$score" -le 89 ]]; then
                risk_label="高风险"
            else
                risk_label="极高风险"
            fi
            SERVER_INFO_IP_RISK="${score}/100（${risk_label}）"
        fi
    fi
}

server_tool_format_bytes() {
    local bytes="${1:-0}"
    awk -v b="$bytes" 'BEGIN {
        if (b >= 1099511627776) printf "%.2f TB", b/1099511627776;
        else if (b >= 1073741824) printf "%.2f GB", b/1073741824;
        else if (b >= 1048576) printf "%.2f MB", b/1048576;
        else if (b >= 1024) printf "%.2f KB", b/1024;
        else printf "%.0f B", b;
    }'
}

server_tool_public_traffic_bytes() {
    local iface4 iface6 iface path rx tx
    local total_rx=0 total_tx=0
    local -A seen=()

    iface4=$(ip -4 route show default 2>/dev/null | awk '
        {
            for (i=1;i<=NF;i++) if ($i=="dev" && (i+1)<=NF) {print $(i+1); exit}
        }')
    iface6=$(ip -6 route show default 2>/dev/null | awk '
        {
            for (i=1;i<=NF;i++) if ($i=="dev" && (i+1)<=NF) {print $(i+1); exit}
        }')

    for iface in "$iface4" "$iface6"; do
        [[ -n "$iface" ]] || continue
        [[ -n "${seen[$iface]:-}" ]] && continue
        seen[$iface]=1
        path="/sys/class/net/${iface}/statistics"
        [[ -r "${path}/rx_bytes" && -r "${path}/tx_bytes" ]] || continue
        rx=$(cat "${path}/rx_bytes" 2>/dev/null || echo 0)
        tx=$(cat "${path}/tx_bytes" 2>/dev/null || echo 0)
        [[ "$rx" =~ ^[0-9]+$ ]] || rx=0
        [[ "$tx" =~ ^[0-9]+$ ]] || tx=0
        total_rx=$((total_rx + rx))
        total_tx=$((total_tx + tx))
    done

    # 极少数环境没有默认路由设备时，回退到常见公网接口。
    if [[ ${#seen[@]} -eq 0 ]]; then
        for path in /sys/class/net/*; do
            [[ -d "$path/statistics" ]] || continue
            iface=${path##*/}
            case "$iface" in
                lo|docker*|br-*|veth*|tun*|tap*|wg*|warp*|tailscale*) continue ;;
            esac
            [[ "$iface" =~ ^(eth|ens|enp|eno|venet|bond) ]] || continue
            rx=$(cat "$path/statistics/rx_bytes" 2>/dev/null || echo 0)
            tx=$(cat "$path/statistics/tx_bytes" 2>/dev/null || echo 0)
            [[ "$rx" =~ ^[0-9]+$ ]] || rx=0
            [[ "$tx" =~ ^[0-9]+$ ]] || tx=0
            total_rx=$((total_rx + rx))
            total_tx=$((total_tx + tx))
        done
    fi

    printf '%s %s\n' "$total_rx" "$total_tx"
}

server_tool_monthly_traffic_bytes() {
    local raw current_rx current_tx month
    local state_month="" last_rx=0 last_tx=0 total_rx=0 total_tx=0
    local tmp

    mkdir -p "$STATE_DIR" || {
        echo "0 0"
        return
    }
    chmod 700 "$STATE_DIR"

    raw=$(server_tool_public_traffic_bytes)
    current_rx=$(awk '{print $1}' <<<"$raw")
    current_tx=$(awk '{print $2}' <<<"$raw")
    [[ "$current_rx" =~ ^[0-9]+$ ]] || current_rx=0
    [[ "$current_tx" =~ ^[0-9]+$ ]] || current_tx=0

    month=$(date +%Y-%m)

    if [[ -f "$SYSTEM_INFO_TRAFFIC_STATE" ]]; then
        state_month=$(awk -F= '$1=="MONTH" {gsub(/\047/,"",$2); print $2}' "$SYSTEM_INFO_TRAFFIC_STATE" 2>/dev/null)
        last_rx=$(awk -F= '$1=="LAST_RX" {print $2}' "$SYSTEM_INFO_TRAFFIC_STATE" 2>/dev/null)
        last_tx=$(awk -F= '$1=="LAST_TX" {print $2}' "$SYSTEM_INFO_TRAFFIC_STATE" 2>/dev/null)
        total_rx=$(awk -F= '$1=="TOTAL_RX" {print $2}' "$SYSTEM_INFO_TRAFFIC_STATE" 2>/dev/null)
        total_tx=$(awk -F= '$1=="TOTAL_TX" {print $2}' "$SYSTEM_INFO_TRAFFIC_STATE" 2>/dev/null)
    fi

    [[ "$last_rx" =~ ^[0-9]+$ ]] || last_rx=0
    [[ "$last_tx" =~ ^[0-9]+$ ]] || last_tx=0
    [[ "$total_rx" =~ ^[0-9]+$ ]] || total_rx=0
    [[ "$total_tx" =~ ^[0-9]+$ ]] || total_tx=0

    if [[ "$state_month" != "$month" ]]; then
        # 新月份从当前时刻重新开始累计。
        state_month="$month"
        last_rx="$current_rx"
        last_tx="$current_tx"
        total_rx=0
        total_tx=0
    else
        if [[ "$current_rx" -ge "$last_rx" ]]; then
            total_rx=$((total_rx + current_rx - last_rx))
        else
            # VPS 重启或网卡计数归零：保留当月累计，并把当前值作为重启后的新增量。
            total_rx=$((total_rx + current_rx))
        fi

        if [[ "$current_tx" -ge "$last_tx" ]]; then
            total_tx=$((total_tx + current_tx - last_tx))
        else
            total_tx=$((total_tx + current_tx))
        fi

        last_rx="$current_rx"
        last_tx="$current_tx"
    fi

    tmp="${SYSTEM_INFO_TRAFFIC_STATE}.tmp.$$"
    umask 077
    cat > "$tmp" <<EOF
MONTH='${state_month}'
LAST_RX=${last_rx}
LAST_TX=${last_tx}
TOTAL_RX=${total_rx}
TOTAL_TX=${total_tx}
EOF
    mv -f "$tmp" "$SYSTEM_INFO_TRAFFIC_STATE"
    chmod 600 "$SYSTEM_INFO_TRAFFIC_STATE"

    printf '%s %s\n' "$total_rx" "$total_tx"
}

server_tool_system_info() {
    local cpu cores mem_total mem_used swap_total swap_used disk_used disk_total
    local uptime_days timezone dns congestion qdisc os_info ipv4 ipv6 hostname_text
    local cpu_mhz cpu_ghz traffic_rx traffic_tx traffic_pair
    local warp_ipv6="" ipv6_display=""

    clear
    os_info=$(get_sys_info)
    cpu=$(awk -F: '/model name|Hardware|Processor/ {gsub(/^[ \t]+/,"",$2); print $2; exit}' /proc/cpuinfo 2>/dev/null)
    cpu=${cpu:-$(uname -m)}
    cores=$(nproc 2>/dev/null || echo "?")

    cpu_mhz=$(awk -F: '/cpu MHz/ {gsub(/^[ \t]+/,"",$2); sum+=$2; n++} END {if (n>0) printf "%.0f", sum/n}' /proc/cpuinfo 2>/dev/null)
    if [[ "$cpu_mhz" =~ ^[0-9]+$ ]] && [[ "$cpu_mhz" -gt 0 ]]; then
        cpu_ghz=$(awk -v mhz="$cpu_mhz" 'BEGIN {printf "%.2f", mhz/1000}')
    else
        cpu_ghz=""
    fi

    mem_total=$(free -h 2>/dev/null | awk '/^Mem:/ {print $2}')
    mem_used=$(free -h 2>/dev/null | awk '/^Mem:/ {print $3}')
    swap_total=$(free -h 2>/dev/null | awk '/^Swap:/ {print $2}')
    swap_used=$(free -h 2>/dev/null | awk '/^Swap:/ {print $3}')
    mem_total=${mem_total//Gi/G}
    mem_total=${mem_total//Mi/M}
    mem_total=${mem_total//Ki/K}
    mem_total=${mem_total//Ti/T}
    mem_used=${mem_used//Gi/G}
    mem_used=${mem_used//Mi/M}
    mem_used=${mem_used//Ki/K}
    mem_used=${mem_used//Ti/T}
    swap_total=${swap_total//Gi/G}
    swap_total=${swap_total//Mi/M}
    swap_total=${swap_total//Ki/K}
    swap_total=${swap_total//Ti/T}
    swap_used=${swap_used//Gi/G}
    swap_used=${swap_used//Mi/M}
    swap_used=${swap_used//Ki/K}
    swap_used=${swap_used//Ti/T}
    disk_used=$(df -h / 2>/dev/null | awk 'NR==2 {print $3}')
    disk_total=$(df -h / 2>/dev/null | awk 'NR==2 {print $2}')

    uptime_days=$(awk '{printf "%d", $1/86400}' /proc/uptime 2>/dev/null)
    [[ "$uptime_days" =~ ^[0-9]+$ ]] || uptime_days=0

    timezone=$(timedatectl show -p Timezone --value 2>/dev/null || date +%Z)
    dns=$(awk '/^[[:space:]]*nameserver[[:space:]]+/ {print $2}' /etc/resolv.conf 2>/dev/null | paste -sd ',' -)
    congestion=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo "未知")
    qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null || echo "未知")
    hostname_text=$(hostname 2>/dev/null || echo "未知")

    traffic_pair=$(server_tool_monthly_traffic_bytes)
    traffic_rx=$(awk '{print $1}' <<<"$traffic_pair")
    traffic_tx=$(awk '{print $2}' <<<"$traffic_pair")

    ipv4=$(curl -4fsS --connect-timeout 2 --max-time 4 https://api4.ipify.org 2>/dev/null || true)
    ipv6=$(curl -6fsS --connect-timeout 2 --max-time 4 https://api6.ipify.org 2>/dev/null || true)

    # WARP 使用 Local Proxy，不会把 Cloudflare IPv6 写入 VPS 本机网络栈。
    # 因此原生 IPv6 不存在时，需要通过 WARP SOCKS 出口单独查询。
    if [[ -n "$ipv6" ]]; then
        ipv6_display="$ipv6"
    elif warp_proxy_ready 2>/dev/null && warp_family_allowed ipv6 2>/dev/null; then
        warp_ipv6=$(warp_test_family ipv6 2>/dev/null || true)
        if [[ -n "$warp_ipv6" ]]; then
            ipv6_display="${warp_ipv6}（WARP）"
        else
            ipv6_display="无 IPv6"
        fi
    else
        ipv6_display="无 IPv6"
    fi

    # IP 属性继续以 VPS 原生公网地址为准，不使用 WARP 出口覆盖机房/IP 属性。
    server_tool_get_ip_profile "$ipv4" "$ipv6"

    echo -e "${CYAN}════════════════════ 系统信息 ════════════════════${PLAIN}"
    echo "  主机名     : ${hostname_text}"
    echo "  系统       : ${os_info}"
    echo "  CPU        : ${cpu}"
    echo "  CPU 核心   : ${cores}$([[ -n "$cpu_ghz" ]] && printf " 核 @ %s GHz" "$cpu_ghz" || printf " 核")"
    echo "  内存       : ${mem_used:-?} / ${mem_total:-?}"
    echo "  虚拟内存   : ${swap_used:-?} / ${swap_total:-?}"
    echo "  硬盘占用   : ${disk_used:-?} / ${disk_total:-?}"
    echo "  运行时间   : ${uptime_days} 天"
    echo "  入站流量   : $(server_tool_format_bytes "${traffic_rx:-0}")（本月）"
    echo "  出站流量   : $(server_tool_format_bytes "${traffic_tx:-0}")（本月）"
    echo "  时区       : ${timezone:-未知}"
    echo "  IPv4 地址  : ${ipv4:-无 IPv4}"
    echo "  IPv6 地址  : ${ipv6_display}"
    echo "  地理位置   : ${SERVER_INFO_LOCATION}"
    echo "  ISP / ASN  : ${SERVER_INFO_ISP} / ${SERVER_INFO_ASN}"
    echo "  IP 性质    : ${SERVER_INFO_IP_TYPE}"
    echo "  IP 危险性  : ${SERVER_INFO_IP_RISK}"
    echo "  DNS        : ${dns:-未检测到}"
    echo "  网络算法   : ${congestion} ${qdisc}"
    echo -e "${CYAN}═══════════════════════════════════════════════════${PLAIN}"
}

server_tool_system_update() {
    local pm action
    pm=$(server_tool_pkg_manager)

    clear
    echo -e "${CYAN}════════════════ 系统更新 / 清理 ════════════════${PLAIN}"
    echo "  1. 更新系统软件包"
    echo "  2. 清理无用软件包与缓存"
    echo "  3. 更新 + 清理"
    echo "  0. 返回"
    read -rp "请选择 [0-3]: " action

    [[ "$action" == "0" ]] && return

    if [[ "$pm" == "unknown" ]]; then
        echo -e "${RED}[错误] 未识别当前系统包管理器。${PLAIN}"
        pause
        return
    fi

    if [[ "$action" == "1" || "$action" == "3" ]]; then
        echo -e "${YELLOW}>> 正在更新系统软件包...${PLAIN}"
        case "$pm" in
            apt)
                DEBIAN_FRONTEND=noninteractive apt-get update -y &&
                DEBIAN_FRONTEND=noninteractive apt-get full-upgrade -y
                ;;
            dnf) dnf upgrade -y ;;
            yum) yum update -y ;;
            apk) apk update && apk upgrade ;;
        esac
    fi

    if [[ "$action" == "2" || "$action" == "3" ]]; then
        echo -e "${YELLOW}>> 正在清理无用软件包与包管理器缓存...${PLAIN}"
        case "$pm" in
            apt)
                DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y
                apt-get clean
                apt-get autoclean
                ;;
            dnf)
                dnf autoremove -y || true
                dnf clean all
                ;;
            yum)
                yum autoremove -y || true
                yum clean all
                ;;
            apk)
                apk cache clean
                ;;
        esac
    fi

    echo -e "${GREEN}✔ 操作完成。${PLAIN}"
    pause
}

server_tool_swap_status() {
    echo -e "${YELLOW}当前内存 / Swap:${PLAIN}"
    free -h 2>/dev/null || true
    echo ""
    swapon --show 2>/dev/null || true
}

server_tool_swap_create() {
    local size_mb="$1"

    if ! [[ "$size_mb" =~ ^[0-9]+$ ]] || [[ "$size_mb" -lt 256 ]] || [[ "$size_mb" -gt 32768 ]]; then
        echo -e "${RED}[错误] Swap 大小必须在 256-32768 MB。${PLAIN}"
        return 1
    fi

    if platform_is_alpine; then
        ensure_test_dependency mkswap util-linux-misc || {
            echo -e "${RED}[错误] Alpine 无法安装 util-linux-misc，不能安全管理 Swap。${PLAIN}"
            return 1
        }
    fi
    for cmd in mkswap swapon swapoff; do
        command -v "$cmd" >/dev/null 2>&1 || {
            echo -e "${RED}[错误] 缺少 $cmd，无法管理 Swap。${PLAIN}"
            return 1
        }
    done

    if swapon --show=NAME --noheadings 2>/dev/null | grep -qx '/swapfile'; then
        swapoff /swapfile || return 1
    fi
    rm -f /swapfile
    echo -e "${YELLOW}>> 创建 ${size_mb} MB /swapfile...${PLAIN}"
    if command -v fallocate >/dev/null 2>&1; then
        fallocate -l "${size_mb}M" /swapfile || return 1
    else
        dd if=/dev/zero of=/swapfile bs=1M count="$size_mb" status=progress || return 1
    fi
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null || { rm -f /swapfile; return 1; }
    swapon /swapfile || { rm -f /swapfile; return 1; }
    sed -i '\|^/swapfile[[:space:]]|d' /etc/fstab
    echo '/swapfile none swap sw 0 0' >> /etc/fstab
    echo -e "${GREEN}✔ /swapfile 已启用。${PLAIN}"
}
server_tool_swap_remove() {
    local ans=""
    if [[ ! -f /swapfile ]] && ! grep -qE '^/swapfile[[:space:]]' /etc/fstab 2>/dev/null; then
        echo -e "${YELLOW}未检测到由本工具管理的 /swapfile。${PLAIN}"
        return 0
    fi

    read -rp "确认删除 /swapfile？不会影响其他 Swap。[y/N]: " ans
    [[ "$ans" =~ ^[Yy]$ ]] || return 0

    swapoff /swapfile >/dev/null 2>&1 || true
    sed -i '\|^/swapfile[[:space:]]|d' /etc/fstab
    rm -f /swapfile
    echo -e "${GREEN}✔ /swapfile 已删除。${PLAIN}"
}

server_tool_swap_management() {
    local c custom
    while true; do
        clear
        echo -e "${CYAN}════════════════════ Swap 管理 ════════════════════${PLAIN}"
        server_tool_swap_status
        echo ""
        echo "  1. 设置 512 MB"
        echo "  2. 设置 1 GB"
        echo "  3. 设置 2 GB"
        echo "  4. 设置 4 GB"
        echo "  5. 自定义大小"
        echo "  6. 删除 /swapfile"
        echo "  0. 返回"
        read -rp "请选择 [0-6]: " c
        case "$c" in
            1) server_tool_swap_create 512; pause ;;
            2) server_tool_swap_create 1024; pause ;;
            3) server_tool_swap_create 2048; pause ;;
            4) server_tool_swap_create 4096; pause ;;
            5)
                read -rp "请输入 Swap 大小（MB，256-32768）: " custom
                server_tool_swap_create "$custom"
                pause
                ;;
            6) server_tool_swap_remove; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

server_tool_bbr_status() {
    local available current qdisc
    available=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)
    current=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || true)
    qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null || true)
    echo "当前算法 : ${current:-未知}"
    echo "可用算法 : ${available:-未知}"
    echo "当前 qdisc: ${qdisc:-未知}"
}

server_tool_bbr_enable() {
    local available
    modprobe tcp_bbr >/dev/null 2>&1 || true
    available=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)

    if ! grep -qw bbr <<<"$available"; then
        echo -e "${RED}[错误] 当前内核没有提供 BBR。${PLAIN}"
        echo -e "${YELLOW}本脚本不会为了 BBR 自动替换 VPS 内核。${PLAIN}"
        return 1
    fi

    mkdir -p /etc/sysctl.d
    cat > /etc/sysctl.d/99-ss2022-bbr.conf <<'EOF'
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF

    sysctl -p /etc/sysctl.d/99-ss2022-bbr.conf >/dev/null 2>&1 || sysctl --system >/dev/null 2>&1 || return 1

    if [[ "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)" == "bbr" ]]; then
        echo -e "${GREEN}✔ BBR 已启用。${PLAIN}"
        return 0
    fi

    echo -e "${RED}[错误] BBR 参数写入后未生效。${PLAIN}"
    return 1
}

server_tool_bbr_disable() {
    local available fallback="cubic"
    rm -f /etc/sysctl.d/99-ss2022-bbr.conf
    available=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)
    grep -qw cubic <<<"$available" || fallback=$(awk '{print $1}' <<<"$available")
    [[ -n "$fallback" ]] || fallback="reno"

    sysctl -w "net.ipv4.tcp_congestion_control=${fallback}" >/dev/null 2>&1 || true
    if grep -qw fq_codel <<<"$(sysctl -n net.core.default_qdisc 2>/dev/null || true)"; then
        :
    else
        sysctl -w net.core.default_qdisc=fq_codel >/dev/null 2>&1 || true
    fi
    echo -e "${GREEN}✔ 已移除本脚本 BBR 持久化配置；当前算法: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo 未知)${PLAIN}"
}

server_tool_bbr_management() {
    local c
    while true; do
        clear
        echo -e "${CYAN}════════════════════ BBR 管理 ════════════════════${PLAIN}"
        server_tool_bbr_status
        echo ""
        echo "  1. 启用当前内核原生 BBR"
        echo "  2. 移除本脚本 BBR 配置"
        echo "  0. 返回"
        read -rp "请选择 [0-2]: " c
        case "$c" in
            1) server_tool_bbr_enable; pause ;;
            2) server_tool_bbr_disable; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

server_tool_dns_show() {
    echo -e "${YELLOW}当前 /etc/resolv.conf:${PLAIN}"
    cat /etc/resolv.conf 2>/dev/null || true
}

server_tool_dns_apply() {
    local dns_list="$1"
    local resolved_dropin="/etc/systemd/resolved.conf.d/99-ss2022-dns.conf"
    local backup="${STATE_DIR}/resolv.conf.server-tools.bak"
    local dns="" valid_list=""

    for dns in $dns_list; do
        dns=${dns//,/}
        [[ -n "$dns" ]] || continue

        if [[ "$dns" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
            # 仅给 read 临时设置 IFS。local IFS=. 会影响后面的 for dns in $valid_list，
            # 导致 1.1.1.1 被按点拆成多个无效 nameserver。
            local a b c d
            IFS=. read -r a b c d <<<"$dns"
            if (( 10#$a <= 255 && 10#$b <= 255 && 10#$c <= 255 && 10#$d <= 255 )); then
                valid_list+="${dns} "
            else
                echo -e "${RED}[错误] 无效 IPv4 DNS: ${dns}${PLAIN}"
                return 1
            fi
        elif [[ "$dns" =~ ^[0-9A-Fa-f:]+$ && "$dns" == *:* ]]; then
            valid_list+="${dns} "
        else
            echo -e "${RED}[错误] 无效 DNS 地址: ${dns}${PLAIN}"
            return 1
        fi
    done

    valid_list=${valid_list% }
    [[ -n "$valid_list" ]] || {
        echo -e "${RED}[错误] 未提供有效 DNS 地址。${PLAIN}"
        return 1
    }

    mkdir -p "$STATE_DIR"
    chmod 700 "$STATE_DIR"

    if [[ -L /etc/resolv.conf ]] && systemctl is-active --quiet systemd-resolved 2>/dev/null; then
        mkdir -p /etc/systemd/resolved.conf.d
        cat > "$resolved_dropin" <<EOF
[Resolve]
DNS=${valid_list}
FallbackDNS=
EOF
        if ! systemctl restart systemd-resolved; then
            rm -f "$resolved_dropin"
            systemctl restart systemd-resolved >/dev/null 2>&1 || true
            return 1
        fi
        echo -e "${GREEN}✔ DNS 已通过 systemd-resolved 更新：${valid_list}${PLAIN}"
        return 0
    fi

    if [[ -L /etc/resolv.conf ]]; then
        echo -e "${RED}[错误] /etc/resolv.conf 是符号链接，但未检测到可管理的 systemd-resolved。${PLAIN}"
        echo -e "${YELLOW}为避免破坏 NetworkManager 或其他网络管理器，本工具不会强制覆盖。${PLAIN}"
        return 1
    fi

    if [[ ! -f "$backup" && -f /etc/resolv.conf ]]; then
        cp -a /etc/resolv.conf "$backup" || return 1
        chmod 600 "$backup"
    fi

    : > /etc/resolv.conf
    for dns in $valid_list; do
        printf 'nameserver %s\n' "$dns" >> /etc/resolv.conf
    done
    printf '%s\n' 'options timeout:2 attempts:2' >> /etc/resolv.conf

    echo -e "${GREEN}✔ DNS 已更新：${valid_list}${PLAIN}"
}

server_tool_dns_restore() {
    local resolved_dropin="/etc/systemd/resolved.conf.d/99-ss2022-dns.conf"
    local backup="${STATE_DIR}/resolv.conf.server-tools.bak"

    if [[ -f "$resolved_dropin" ]]; then
        rm -f "$resolved_dropin"
        systemctl restart systemd-resolved >/dev/null 2>&1 || true
        echo -e "${GREEN}✔ 已移除本脚本的 systemd-resolved DNS 配置。${PLAIN}"
        return 0
    fi

    if [[ -f "$backup" && ! -L /etc/resolv.conf ]]; then
        cp -af "$backup" /etc/resolv.conf
        rm -f "$backup"
        echo -e "${GREEN}✔ 已恢复修改前的 DNS 配置。${PLAIN}"
        return 0
    fi

    echo -e "${YELLOW}没有找到本工具可恢复的 DNS 备份。${PLAIN}"
}

server_tool_dns_management() {
    local c custom_dns
    while true; do
        clear
        echo -e "${CYAN}════════════════════ DNS 管理 ════════════════════${PLAIN}"
        server_tool_dns_show
        echo ""
        echo "  1. Cloudflare + Google"
        echo "     1.1.1.1 / 8.8.8.8 / 2606:4700:4700::1111 / 2001:4860:4860::8888"
        echo "  2. Quad9 + Cloudflare"
        echo "     9.9.9.9 / 1.1.1.1 / 2620:fe::fe / 2606:4700:4700::1111"
        echo "  3. 阿里 DNS + DNSPod"
        echo "     223.5.5.5 / 119.29.29.29 / 2400:3200::1 / 2402:4e00::"
        echo "  4. 自定义 DNS（支持解锁 DNS）"
        echo "  5. 恢复修改前 DNS"
        echo "  0. 返回"
        read -rp "请选择 [0-5]: " c
        case "$c" in
            1)
                server_tool_dns_apply "1.1.1.1 8.8.8.8 2606:4700:4700::1111 2001:4860:4860::8888"
                pause
                ;;
            2)
                server_tool_dns_apply "9.9.9.9 1.1.1.1 2620:fe::fe 2606:4700:4700::1111"
                pause
                ;;
            3)
                server_tool_dns_apply "223.5.5.5 119.29.29.29 2400:3200::1 2402:4e00::"
                pause
                ;;
            4)
                echo ""
                echo "请输入厂商提供的 DNS IP。"
                echo "支持 IPv4 / IPv6；多个地址使用空格分隔。"
                echo "示例: 1.2.3.4 5.6.7.8"
                read -rp "自定义 DNS: " custom_dns
                [[ -n "$custom_dns" ]] && server_tool_dns_apply "$custom_dns"
                pause
                ;;
            5)
                server_tool_dns_restore
                pause
                ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

server_tool_ip_priority_status() {
    if platform_is_alpine; then
        echo "Alpine/musl：不使用 gai.conf"
        return
    fi
    if grep -q '^precedence ::ffff:0:0/96[[:space:]]\+100[[:space:]]*# ss2022-prefer-ipv4$' /etc/gai.conf 2>/dev/null; then
        echo "IPv4 优先"
    else
        echo "系统默认（通常 IPv6 优先）"
    fi
}
server_tool_ip_priority_management() {
    local c
    if platform_is_alpine; then
        clear
        echo -e "${CYAN}════════════ IPv4 / IPv6 地址优先级 ════════════${PLAIN}"
        echo -e "${YELLOW}Alpine 使用 musl libc，/etc/gai.conf 的 glibc precedence 规则不会生效。${PLAIN}"
        echo "因此这里不写入无效配置。"
        echo "vps-bootstrap 业务流量请使用“全局业务出口地址族 / 应用地址族分流”；"
        echo "需要彻底关闭某地址族时使用下方 IPv4 / IPv6 协议族管理。"
        pause
        return
    fi
    while true; do
        clear
        echo -e "${CYAN}════════════ IPv4 / IPv6 优先级 ════════════${PLAIN}"
        echo "当前模式: $(server_tool_ip_priority_status)"
        echo ""
        echo "  1. 设置 IPv4 优先"
        echo "  2. 恢复系统默认优先级"
        echo "  0. 返回"
        read -rp "请选择 [0-2]: " c
        case "$c" in
            1)
                touch /etc/gai.conf
                sed -i '/# ss2022-prefer-ipv4$/d' /etc/gai.conf
                echo 'precedence ::ffff:0:0/96  100 # ss2022-prefer-ipv4' >> /etc/gai.conf
                echo -e "${GREEN}✔ 已设置 IPv4 优先。${PLAIN}"; pause ;;
            2)
                [[ -f /etc/gai.conf ]] && sed -i '/# ss2022-prefer-ipv4$/d' /etc/gai.conf
                echo -e "${GREEN}✔ 已恢复系统默认地址优先级。${PLAIN}"; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}
server_tool_ip_family_mode() {
    local mode="dual"
    if [[ -f "$IP_FAMILY_MODE_FILE" ]]; then
        mode=$(tr -d '[:space:]' < "$IP_FAMILY_MODE_FILE" 2>/dev/null)
    fi
    case "$mode" in
        dual|ipv4-only|ipv6-only) echo "$mode" ;;
        *) echo "dual" ;;
    esac
}

server_tool_ip_family_mode_label() {
    case "${1:-dual}" in
        ipv4-only) echo "仅 IPv4（IPv6 已关闭）" ;;
        ipv6-only) echo "仅 IPv6（IPv4 已关闭）" ;;
        *) echo "IPv4 + IPv6 双栈" ;;
    esac
}

server_tool_ip_family_mode_allows() {
    local family="${1:-default}" mode
    [[ "$family" == "default" ]] && return 0
    mode=$(server_tool_ip_family_mode)
    case "$mode:$family" in
        dual:ipv4|dual:ipv6|ipv4-only:ipv4|ipv6-only:ipv6) return 0 ;;
        *) return 1 ;;
    esac
}

server_tool_current_ssh_family() {
    local peer=""
    if [[ -n "${SSH_CONNECTION:-}" ]]; then
        peer=${SSH_CONNECTION%% *}
    elif [[ -n "${SSH_CLIENT:-}" ]]; then
        peer=${SSH_CLIENT%% *}
    fi
    [[ -n "$peer" ]] || { echo "unknown"; return; }
    if [[ "$peer" == *:* ]]; then echo "ipv6"; else echo "ipv4"; fi
}

server_tool_native_family_ready() {
    local family="$1"
    case "$family" in
        ipv4)
            ip -4 addr show scope global 2>/dev/null | grep -q 'inet ' || return 1
            ip -4 route show default 2>/dev/null | grep -q '^default ' || return 1
            curl -4fsS --connect-timeout 4 --max-time 8 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | grep -q '^ip='
            ;;
        ipv6)
            ip -6 addr show scope global 2>/dev/null | grep -q 'inet6 ' || return 1
            ip -6 route show default 2>/dev/null | grep -q '^default ' || return 1
            curl -6fsS --connect-timeout 4 --max-time 8 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | grep -q '^ip='
            ;;
        *) return 1 ;;
    esac
}

server_tool_ip_family_policy_conflict() {
    local mode="$1" blocked="" global default_ref effective count i r ref fam name found=0
    [[ "$mode" == "ipv4-only" ]] && blocked="ipv6"
    [[ "$mode" == "ipv6-only" ]] && blocked="ipv4"
    [[ -n "$blocked" ]] || return 1

    routing_init_state || return 1
    global=$(routing_global_ip_family)
    default_ref=$(jq -r '.default_outbound // "direct"' "$ROUTING_FILE")
    effective=$(routing_effective_family "$global" "$default_ref")
    if [[ "$effective" == "$blocked" ]]; then
        echo -e "${RED}[冲突] 全局默认出口当前固定为 $(routing_ip_family_label "$blocked")。${PLAIN}"
        found=1
    fi

    count=$(jq '.rules|length' "$ROUTING_FILE")
    i=0
    while [[ $i -lt $count ]]; do
        r=$(jq -c ".rules[$i]" "$ROUTING_FILE")
        ref=$(jq -r '.outbound // "default"' <<<"$r")
        fam=$(routing_effective_family "$(jq -r '.ip_family // "default"' <<<"$r")" "$ref")
        if [[ "$fam" == "$blocked" ]]; then
            name=$(jq -r '.name // "未命名规则"' <<<"$r")
            echo -e "${RED}[冲突] 规则 ${name} 当前固定为 $(routing_ip_family_label "$blocked")。${PLAIN}"
            found=1
        fi
        i=$((i+1))
    done

    [[ $found -eq 1 ]]
}

server_tool_install_ip_family_guard() {
    ensure_test_dependency nft nftables || {
        echo -e "${RED}[错误] nftables 不可用，无法安全管理 IPv4 / IPv6 关闭状态。${PLAIN}"
        return 1
    }
    mkdir -p "$STATE_DIR" /usr/local/lib/ss2022 || return 1
    chmod 700 "$STATE_DIR"
    cat > "$IP_FAMILY_APPLY_HELPER" <<'EOF'
#!/bin/bash
set -u
STATE_FILE="/etc/ss2022/ip-family-mode"
TABLE="ss2022_ip_family"
mode="dual"
[[ -f "$STATE_FILE" ]] && mode=$(tr -d '[:space:]' < "$STATE_FILE" 2>/dev/null)
command -v nft >/dev/null 2>&1 || exit 1
nft delete table inet "$TABLE" >/dev/null 2>&1 || true
case "$mode" in
  dual) exit 0 ;;
  ipv4-only|ipv6-only) ;;
  *) exit 1 ;;
esac
nft add table inet "$TABLE"
nft 'add chain inet ss2022_ip_family input { type filter hook input priority -20; policy accept; }'
nft 'add chain inet ss2022_ip_family output { type filter hook output priority -20; policy accept; }'
if [[ "$mode" == "ipv4-only" ]]; then
    nft 'add rule inet ss2022_ip_family input meta nfproto ipv6 iifname != "lo" drop'
    nft 'add rule inet ss2022_ip_family output meta nfproto ipv6 oifname != "lo" drop'
else
    nft 'add rule inet ss2022_ip_family input meta nfproto ipv4 iifname != "lo" drop'
    nft 'add rule inet ss2022_ip_family output meta nfproto ipv4 oifname != "lo" drop'
fi
EOF
    chmod 700 "$IP_FAMILY_APPLY_HELPER"

    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        cat > "$IP_FAMILY_SERVICE" <<EOF
[Unit]
Description=vps-bootstrap IPv4/IPv6 family guard
After=network-online.target
Wants=network-online.target
Before=sing-box.service ${XRAY_SERVICE_NAME}.service ${REALM_SERVICE_NAME}.service

[Service]
Type=oneshot
ExecStart=${IP_FAMILY_APPLY_HELPER}
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
        chmod 644 "$IP_FAMILY_SERVICE"
        service_daemon_reload || return 1
    else
        cat > "$IP_FAMILY_OPENRC_SERVICE" <<EOF
#!/sbin/openrc-run
description="vps-bootstrap IPv4/IPv6 family guard"
depend() {
    need net
    before sing-box ${XRAY_SERVICE_NAME} ${REALM_SERVICE_NAME}
}
start() {
    ebegin "Applying vps-bootstrap IP family guard"
    ${IP_FAMILY_APPLY_HELPER}
    eend $?
}
stop() {
    return 0
}
EOF
        chmod 755 "$IP_FAMILY_OPENRC_SERVICE"
    fi
    service_enable "$IP_FAMILY_SERVICE_NAME" || return 1
}
server_tool_set_ip_family_mode() {
    local new_mode="$1" old_mode ssh_family keep_family label
    old_mode=$(server_tool_ip_family_mode)
    [[ "$new_mode" != "$old_mode" ]] || {
        echo -e "${GREEN}当前已经是：$(server_tool_ip_family_mode_label "$new_mode")。${PLAIN}"
        return 0
    }

    if [[ "$old_mode" != "dual" && "$new_mode" != "dual" ]]; then
        echo -e "${YELLOW}[提示] 请先恢复 IPv4 + IPv6 双栈，再切换到另一单地址族模式。${PLAIN}"
        return 1
    fi

    case "$new_mode" in
        ipv4-only) keep_family="ipv4" ;;
        ipv6-only) keep_family="ipv6" ;;
        dual) keep_family="" ;;
        *) return 1 ;;
    esac

    if [[ -n "$keep_family" ]]; then
        ssh_family=$(server_tool_current_ssh_family)
        if [[ "$ssh_family" != "unknown" && "$ssh_family" != "$keep_family" ]]; then
            echo -e "${RED}[拒绝] 当前 SSH 会话正在使用 ${ssh_family^^}，不能关闭该地址族。${PLAIN}"
            echo "请先用 ${keep_family^^} 地址重新建立 SSH 会话后再操作。"
            return 1
        fi

        if ! server_tool_native_family_ready "$keep_family"; then
            echo -e "${RED}[拒绝] 未确认 ${keep_family^^} 原生公网连接可用，不能关闭另一地址族。${PLAIN}"
            return 1
        fi

        if server_tool_ip_family_policy_conflict "$new_mode"; then
            echo -e "${RED}[拒绝] 请先调整上面的全局/应用地址族规则，再关闭协议族。${PLAIN}"
            return 1
        fi
    fi

    server_tool_install_ip_family_guard || return 1
    printf '%s
' "$new_mode" > "$IP_FAMILY_MODE_FILE" || return 1
    chmod 600 "$IP_FAMILY_MODE_FILE"

    if ! service_restart "$IP_FAMILY_SERVICE_NAME"; then
        echo -e "${RED}[错误] 新协议族策略应用失败，正在恢复。${PLAIN}"
        printf '%s
' "$old_mode" > "$IP_FAMILY_MODE_FILE"
        service_restart "$IP_FAMILY_SERVICE_NAME" >/dev/null 2>&1 || true
        return 1
    fi

    label=$(server_tool_ip_family_mode_label "$new_mode")
    echo -e "${GREEN}✔ 已切换为：${label}。${PLAIN}"
    if [[ "$new_mode" != "dual" ]]; then
        echo -e "${YELLOW}说明: IP 地址本身不会被删除；本脚本通过独立 nftables 表阻断已关闭地址族的公网收发，因此可以安全恢复。${PLAIN}"
    fi
}

server_tool_ip_family_status() {
    local v4_local="" v4_inbound="" v4_egress="" v6_local="" mode global
    # Linux 'scope global' includes RFC1918 and NAT addresses; it does not mean public.
    v4_local=$(ip -4 -o addr show scope global 2>/dev/null | awk '$3=="inet" {print $4; exit}')
    v6_local=$(ip -6 -o addr show scope global 2>/dev/null | awk '$3=="inet6" {print $4; exit}')
    # A globally routed NIC address is only an inbound *candidate*: cloud NAT
    # and multiple public addresses cannot be inferred from an outbound IP echo.
    v4_inbound=$(get_inbound_ipv4 2>/dev/null || true)
    v4_egress=$(get_public_ipv4 2 4 2>/dev/null || true)
    mode=$(server_tool_ip_family_mode)
    global=$(routing_global_ip_family)
    echo "  IPv4 网卡地址   : ${v4_local:-无}（可能是私网/NAT）"
    echo "  IPv4 公网入口候选: ${v4_inbound:-无法自动确认（云 NAT 请以 VPS 控制台为准）}"
    echo "  IPv4 公网出口   : ${v4_egress:-检测失败}（可能是 WARP/NAT，不能直接作为节点入口）"
    echo "  IPv6 网卡地址   : ${v6_local:-无}"
    echo "  系统协议族状态  : $(server_tool_ip_family_mode_label "$mode")"
    echo "  业务出口地址族  : $(routing_ip_family_label "$global")"
    echo "  地址优先级      : $(server_tool_ip_priority_status)"
}


# Native upstream ddns-go: adapt installation only, never implement DNS updates.
ddns_go_platform_ok() {
    [[ "$PLATFORM_INIT" == systemd && "$PLATFORM_OS" != alpine ]]
}

ddns_go_asset_name() {
    local arch
    case "$1" in
        x86_64|amd64) arch=x86_64 ;;
        aarch64|arm64) arch=arm64 ;;
        *) echo "[错误] DDNS-go 不支持此 CPU 架构。" >&2; return 1 ;;
    esac
    printf 'ddns-go_%s_linux_%s.tar.gz\n' "$2" "$arch"
}

ddns_go_owned() {
    [[ -f "$DDNS_GO_MARKER" && -x "$DDNS_GO_BIN" ]] || return 1
    systemctl cat "$DDNS_GO_SERVICE" 2>/dev/null | grep -Fq "$DDNS_GO_BIN"
}

ddns_go_cleanup() {
    [[ -z "$DDNS_GO_WORKDIR" || ! -d "$DDNS_GO_WORKDIR" ]] || rm -rf -- "$DDNS_GO_WORKDIR"
    DDNS_GO_WORKDIR=""
    DDNS_GO_CANDIDATE=""
}

ddns_go_fetch_upstream() {
    local meta archive name url digest expected actual tag version
    for name in curl jq sha256sum tar; do
        command -v "$name" >/dev/null 2>&1 || {
            echo "[错误] 缺少 $name，请先通过系统包管理器安装。"; return 1;
        }
    done
    DDNS_GO_WORKDIR=$(mktemp -d /tmp/ss2022-ddns-go.XXXXXXXX) || return 1
    meta="$DDNS_GO_WORKDIR/release.json"
    if ! curl --noproxy '*' -fsSL --retry 2 --connect-timeout 10 --max-time 40 \
        -H 'Accept: application/vnd.github+json' \
        'https://api.github.com/repos/jeessy2/ddns-go/releases/latest' -o "$meta"; then
        echo "[错误] 官方 GitHub Release API 无法访问。"
        ddns_go_cleanup; return 1
    fi
    tag=$(jq -r '.tag_name // empty' "$meta")
    if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "[错误] 官方版本号验证失败。"
        ddns_go_cleanup; return 1
    fi
    version=$(printf '%s' "$tag" | cut -c2-)
    name=$(ddns_go_asset_name "$(uname -m)" "$version") || { ddns_go_cleanup; return 1; }
    url=$(jq -r --arg n "$name" '.assets[]? | select(.name==$n) | .browser_download_url // empty' "$meta" | head -n1)
    digest=$(jq -r --arg n "$name" '.assets[]? | select(.name==$n) | .digest // empty' "$meta" | head -n1)
    expected=$(printf '%s' "$digest" | sed 's/^sha256://')
    if [[ "$url" != "https://github.com/jeessy2/ddns-go/releases/download/$tag/$name" ||
          ! "$expected" =~ ^[0-9a-fA-F]{64}$ ]]; then
        echo "[错误] 资产来源或 SHA256 信息不足，拒绝未经验证的安装。"
        ddns_go_cleanup; return 1
    fi
    archive="$DDNS_GO_WORKDIR/$name"
    if ! curl --noproxy '*' -fL --retry 2 --connect-timeout 10 --max-time 120 "$url" -o "$archive"; then
        echo "[错误] 官方资产下载失败。"
        ddns_go_cleanup; return 1
    fi
    actual=$(sha256sum "$archive" | awk '{print $1}')
    if [[ "$actual" != "$expected" ]]; then
        echo "[错误] 安装包 SHA256 校验失败。"
        ddns_go_cleanup; return 1
    fi
    if ! tar -tzf "$archive" | grep -Fxq ddns-go; then
        echo "[错误] 安装包内缺少官方程序。"
        ddns_go_cleanup; return 1
    fi
    DDNS_GO_CANDIDATE="$DDNS_GO_WORKDIR/ddns-go"
    if ! tar -xOzf "$archive" ddns-go > "$DDNS_GO_CANDIDATE"; then
        ddns_go_cleanup; return 1
    fi
    chmod 700 "$DDNS_GO_CANDIDATE"
    if [[ "$("$DDNS_GO_CANDIDATE" -v 2>/dev/null)" != "$tag" ]]; then
        echo "[错误] 程序版本与上游 Release 不一致。"
        ddns_go_cleanup; return 1
    fi
    echo "[通过] 官方 $tag 及 SHA256 验证成功。"
}

ddns_go_status() {
    echo "══════════ DDNS-go 状态 ══════════"
    if ddns_go_owned; then
        echo "管理归属：vps-bootstrap"
        echo "程序版本：$("$DDNS_GO_BIN" -v 2>/dev/null || echo 未知)"
        echo "运行状态：$(systemctl is-active "$DDNS_GO_SERVICE" 2>/dev/null || true)"
        echo "开机自启：$(systemctl is-enabled "$DDNS_GO_SERVICE" 2>/dev/null || true)"
        echo "网页地址：http://127.0.0.1:9876（仅本机监听）"
        echo "配置路径：$DDNS_GO_CONFIG（不打印 API 凭据）"
    elif [[ -e "$DDNS_GO_BIN" || -e "$DDNS_GO_MARKER" ]] ||
         systemctl cat "$DDNS_GO_SERVICE" >/dev/null 2>&1; then
        echo "[警告] 已存在非托管或归属异常的 DDNS-go，拒绝自动接管。"
    else
        echo "状态：尚未安装"
    fi
    echo "注意：WARP/云 NAT 的出口 IPv4 可能不是 VPS 公网入口 IP。"
}

ddns_go_install() {
    local answer
    ddns_go_platform_ok || { echo "[提示] 仅支持 Debian/Ubuntu + systemd。"; return 1; }
    if ddns_go_owned; then
        echo "[提示] 已安装，请使用状态或升级菜单。"; return 0
    fi
    if [[ -e "$DDNS_GO_BIN" || -e "$DDNS_GO_MARKER" ]] ||
       systemctl cat "$DDNS_GO_SERVICE" >/dev/null 2>&1 ||
       command -v ddns-go >/dev/null 2>&1; then
        echo "[阻止] 检测到 DDNS-go 现有安装或异常残留，拒绝覆盖。"
        return 1
    fi
    if command -v docker >/dev/null 2>&1 &&
       docker container inspect ddns-go >/dev/null 2>&1; then
        echo "[阻止] 已存在 ddns-go Docker 容器，避免重复同步。"
        return 1
    fi
    echo "仅安装官方 DDNS-go 服务，Web 绑定 127.0.0.1:9876；不会改代理或防火墙。"
    read -rp "输入 INSTALL 确认安装： " answer
    [[ "$answer" == INSTALL ]] || { echo "已取消。"; return 0; }
    ddns_go_fetch_upstream || return 1
    if ! mkdir -p -m 700 /usr/local/lib/vps-bootstrap-ddns "$DDNS_GO_DIR" ||
       ! install -m 755 "$DDNS_GO_CANDIDATE" "$DDNS_GO_BIN"; then
        echo "[错误] 安装文件失败。"; ddns_go_cleanup; return 1
    fi
    chmod 700 "$DDNS_GO_DIR"
    printf 'v1\n' > "$DDNS_GO_MARKER"
    chmod 600 "$DDNS_GO_MARKER"
    "$DDNS_GO_BIN" -s install -l 127.0.0.1:9876 -c "$DDNS_GO_CONFIG"
    if ! ddns_go_owned || ! systemctl is-active --quiet "$DDNS_GO_SERVICE"; then
        echo "[错误] 官方服务启动或归属验证失败，尝试回滚。"
        if ddns_go_owned; then
            "$DDNS_GO_BIN" -s uninstall -l 127.0.0.1:9876 -c "$DDNS_GO_CONFIG" || true
        fi
        if ! systemctl cat "$DDNS_GO_SERVICE" >/dev/null 2>&1; then
            rm -f "$DDNS_GO_BIN" "$DDNS_GO_MARKER"
        fi
        ddns_go_cleanup; return 1
    fi
    ddns_go_cleanup
    echo "[成功] DDNS-go 已安装并运行；请在网页配置域名与 DNS API Token。"
}

ddns_go_upgrade() {
    local backup
    ddns_go_owned || { echo "[阻止] 仅可升级本工具箱管理的服务。"; return 1; }
    ddns_go_fetch_upstream || return 1
    if [[ "$("$DDNS_GO_BIN" -v 2>/dev/null)" == "$("$DDNS_GO_CANDIDATE" -v 2>/dev/null)" ]]; then
        echo "已是官方最新版本，无需重启。"
        ddns_go_cleanup; return 0
    fi
    backup="$DDNS_GO_WORKDIR/previous"
    if ! cp -p "$DDNS_GO_BIN" "$backup" ||
       ! install -m 755 "$DDNS_GO_CANDIDATE" "$DDNS_GO_BIN"; then
        [[ ! -f "$backup" ]] || cp -p "$backup" "$DDNS_GO_BIN"
        ddns_go_cleanup; return 1
    fi
    if ! systemctl restart "$DDNS_GO_SERVICE" ||
       ! systemctl is-active --quiet "$DDNS_GO_SERVICE"; then
        echo "[错误] 新版本启动失败，回滚原版。"
        if ! cp -p "$backup" "$DDNS_GO_BIN"; then
            echo "[严重] 原程序恢复失败，备份仍保留于：$backup"; return 1
        fi
        systemctl restart "$DDNS_GO_SERVICE" || true
        ddns_go_cleanup; return 1
    fi
    ddns_go_cleanup
    echo "[成功] 已升级 DDNS-go；配置与密钥未更改。"
}

ddns_go_remove() {
    local answer
    ddns_go_owned || { echo "[阻止] 服务不属于本工具箱。"; return 1; }
    echo "[警告] 卸载后公网 IP 变化将不再自动更新 DNS。"
    echo "[保留] 域名与 API 凭据配置将保留在 $DDNS_GO_CONFIG。"
    read -rp "输入 REMOVE-DDNS 确认： " answer
    [[ "$answer" == REMOVE-DDNS ]] || { echo "已取消。"; return 0; }
    "$DDNS_GO_BIN" -s uninstall -l 127.0.0.1:9876 -c "$DDNS_GO_CONFIG"
    if systemctl cat "$DDNS_GO_SERVICE" >/dev/null 2>&1 ||
       systemctl is-active --quiet "$DDNS_GO_SERVICE"; then
        echo "[错误] 上游服务仍存在；保留二进制和标记以便恢复。"
        return 1
    fi
    rm -f "$DDNS_GO_BIN" "$DDNS_GO_MARKER"
    echo "[成功] DDNS-go 服务已卸载；配置文件已保留。"
}

ddns_go_menu() {
    local c
    if ! ddns_go_platform_ok; then
        echo "[提示] 此功能目前仅支持 Debian/Ubuntu + systemd。"
        pause; return
    fi
    while true; do
        clear
        echo -e "$CYAN════════════ DDNS-go 动态域名管理 ════════════$PLAIN"
        echo "  1. 安装 DDNS-go（官方版）"
        echo "  2. 查看版本 / 状态 / 开机自启"
        echo "  3. 升级官方正式版（失败回滚）"
        echo "  4. 重启 DDNS-go"
        echo "  5. 查看最近 50 条日志"
        echo "  6. 网页配置入口与安全访问方法"
        echo "  7. 卸载 DDNS-go（保留配置）"
        echo "  0. 返回"
        read -rp "请选择 [0-7]: " c
        case "$c" in
            1) ddns_go_install; pause ;;
            2) ddns_go_status; pause ;;
            3) ddns_go_upgrade; pause ;;
            4) if ddns_go_owned; then systemctl restart "$DDNS_GO_SERVICE"; ddns_go_status
               else echo "[阻止] 不是托管服务。"; fi; pause ;;
            5) if ddns_go_owned; then journalctl -u "$DDNS_GO_SERVICE" -n 50 --no-pager
               else echo "[阻止] 不是托管服务。"; fi; pause ;;
            6) echo "Web: http://127.0.0.1:9876（仅 VPS 本机）"
               echo "在 Mac/PC 本机运行：ssh -L 9876:127.0.0.1:9876 root@VPS公网IP"
               echo "保持 SSH 连接，本机浏览器打开 http://127.0.0.1:9876。"
               echo "手机访问可自行接入现有 Cloudflare Tunnel + Access。不要公网开放 9876。"
               echo "网页中选择 DNS 服务商、受限 API Token、域名及 IPv4/IPv6。"
               echo "注意：WARP/NAT 出口不一定是正确的 DNS 入口 IP。"; pause ;;
            7) ddns_go_remove; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

server_tool_ip_family_management() {
    local c
    while true; do
        clear
        routing_init_state >/dev/null 2>&1 || true
        echo -e "${CYAN}════════════ IPv4 / IPv6 管理 ════════════${PLAIN}"
        server_tool_ip_family_status
        echo ""
        echo "  1. IPv4 / IPv6 地址优先级"
        echo "  2. 全局业务出口地址族（双栈 / 仅 IPv4 / 仅 IPv6）"
        echo "  3. 应用地址族分流（YouTube / ChatGPT / MyTVSuper 等）"
        echo "  ------------------------------------------"
        echo "  4. 关闭 IPv4（仅保留 IPv6 公网通信）"
        echo "  5. 关闭 IPv6（仅保留 IPv4 公网通信）"
        echo "  6. 恢复 IPv4 + IPv6 双栈公网通信"
        echo "  ------------------------------------------"
        echo "  7. DDNS-go 动态域名管理"
        echo "  0. 返回"
        read -rp "请选择 [0-7]: " c
        case "$c" in
            1) server_tool_ip_priority_management ;;
            2) routing_global_ip_family_management ;;
            3) routing_app_family_management ;;
            4) server_tool_set_ip_family_mode ipv6-only; pause ;;
            5) server_tool_set_ip_family_mode ipv4-only; pause ;;
            6) server_tool_set_ip_family_mode dual; pause ;;
            7) ddns_go_menu ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

server_tool_port_usage_show_all() {
    echo -e "${YELLOW}当前 TCP / UDP 监听端口:${PLAIN}"
    if command -v ss >/dev/null 2>&1; then
        ss -H -lntup 2>/dev/null | awk '
        {
            proto=$1
            local_addr=$5
            proc=""
            for (i=6;i<=NF;i++) proc=proc $i " "
            printf "  %-5s %-30s %s\n", proto, local_addr, proc
        }'
    else
        echo "  未找到 ss 命令。"
    fi

    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
        echo ""
        echo -e "${YELLOW}Docker 容器端口映射:${PLAIN}"
        docker ps --format '  {{.Names}}\t{{.Ports}}' 2>/dev/null || true
    fi
}

server_tool_port_usage_detail() {
    local port="$1" found=0

    echo -e "${CYAN}══════════════ 端口 ${port} 占用详情 ══════════════${PLAIN}"

    if command -v ss >/dev/null 2>&1; then
        local lines
        lines=$(ss -H -lntup 2>/dev/null | awk -v p="$port" '
        {
            addr=$5
            n=split(addr,a,":")
            if (a[n] == p) print
        }')
        if [[ -n "$lines" ]]; then
            found=1
            printf '%s\n' "$lines"
        fi
    fi

    if command -v lsof >/dev/null 2>&1; then
        local lsof_out
        lsof_out=$(lsof -nP -i ":${port}" 2>/dev/null || true)
        if [[ -n "$lsof_out" ]]; then
            found=1
            echo ""
            echo -e "${YELLOW}进程详情:${PLAIN}"
            printf '%s\n' "$lsof_out"
        fi
    fi

    if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
        local docker_out
        docker_out=$(docker ps --format '{{.Names}}\t{{.Ports}}' 2>/dev/null \
            | awk -F'\t' -v p="$port" '$2 ~ ("[:]" p "->") || $2 ~ ("0\\.0\\.0\\.0:" p "->") || $2 ~ ("\\[::\\]:" p "->") {print}')
        if [[ -n "$docker_out" ]]; then
            found=1
            echo ""
            echo -e "${YELLOW}Docker 容器:${PLAIN}"
            printf '  %s\n' "$docker_out"
        fi
    fi

    if [[ $found -eq 0 ]]; then
        echo -e "${GREEN}未发现端口 ${port} 被监听占用。${PLAIN}"
    fi
}

server_tool_port_listener_lines() {
    local port="$1"

    command -v ss >/dev/null 2>&1 || return 1
    ss -H -lntup 2>/dev/null | awk -v p="$port" '
    {
        addr=$5
        n=split(addr,a,":")
        if (a[n] == p) print
    }'
}

server_tool_port_listener_pids() {
    local port="$1"
    local lines

    lines=$(server_tool_port_listener_lines "$port" 2>/dev/null || true)
    [[ -n "$lines" ]] || return 0

    printf '%s\n' "$lines" \
        | grep -oE 'pid=[0-9]+' 2>/dev/null \
        | cut -d= -f2 \
        | sort -nu
}

server_tool_pid_systemd_unit() {
    local pid="$1" unit="" pf="" pf_pid="" svc=""
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1

    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        if [[ -r "/proc/${pid}/cgroup" ]]; then
            unit=$(sed -nE 's#.*[/]([^/]+\.service)(/.*)?$#\1#p' "/proc/${pid}/cgroup" 2>/dev/null | head -n1)
        fi
        if [[ -z "$unit" ]]; then
            unit=$(systemctl status "$pid" --no-pager 2>/dev/null | sed -nE 's/^[[:space:]]*●[[:space:]]+([^[:space:]]+\.service).*/\1/p' | head -n1)
        fi
        [[ -n "$unit" ]] && printf '%s\n' "$unit"
        return
    fi

    # OpenRC 没有 systemd cgroup unit 映射；优先从常见 pidfile 反查 init.d 服务。
    for pf in /run/*.pid /run/*/*.pid /var/run/*.pid /var/run/*/*.pid; do
        [[ -r "$pf" ]] || continue
        pf_pid=$(head -n1 "$pf" 2>/dev/null | tr -dc '0-9')
        [[ "$pf_pid" == "$pid" ]] || continue
        svc=${pf##*/}; svc=${svc%.pid}
        [[ -x "/etc/init.d/$svc" ]] || continue
        printf '%s\n' "$svc"
        return 0
    done

    for svc in sing-box "$XRAY_SERVICE_NAME" "$REALM_SERVICE_NAME" sshd chronyd ntpd crond; do
        [[ -x "/etc/init.d/$svc" ]] || continue
        [[ "$(service_main_pid "$svc" 2>/dev/null || true)" == "$pid" ]] || continue
        printf '%s\n' "$svc"
        return 0
    done
    return 1
}
server_tool_port_docker_containers() {
    local port="$1"

    command -v docker >/dev/null 2>&1 || return 0
    docker info >/dev/null 2>&1 || return 0

    docker ps --format '{{.ID}}\t{{.Names}}\t{{.Ports}}' 2>/dev/null \
        | awk -F'\t' -v p="$port" '
          $3 ~ ("0\\.0\\.0\\.0:" p "->") ||
          $3 ~ ("\\[::\\]:" p "->") ||
          $3 ~ ("127\\.0\\.0\\.1:" p "->") {
              print
          }'
}

server_tool_port_is_current_ssh() {
    local port="$1"
    local ssh_port=""

    [[ -n "${SSH_CONNECTION:-}" ]] || return 1
    ssh_port=$(awk '{print $4}' <<<"$SSH_CONNECTION")
    [[ "$ssh_port" == "$port" ]]
}

server_tool_port_release_show_targets() {
    local port="$1"
    local pids pid comm args unit docker_lines lines

    echo -e "${CYAN}══════════════ 端口 ${port} 当前占用 ══════════════${PLAIN}"

    lines=$(server_tool_port_listener_lines "$port" 2>/dev/null || true)
    if [[ -z "$lines" ]]; then
        echo -e "${GREEN}当前没有发现监听进程，端口 ${port} 已经空闲。${PLAIN}"
        return 1
    fi

    printf '%s\n' "$lines"
    echo ""

    pids=$(server_tool_port_listener_pids "$port" 2>/dev/null || true)
    if [[ -n "$pids" ]]; then
        echo -e "${YELLOW}监听进程:${PLAIN}"
        while read -r pid; do
            [[ -n "$pid" ]] || continue
            comm=$(ps -p "$pid" -o comm= 2>/dev/null | xargs || true)
            args=$(ps -p "$pid" -o args= 2>/dev/null | xargs || true)
            unit=$(server_tool_pid_systemd_unit "$pid" 2>/dev/null || true)

            echo "  PID     : ${pid}"
            echo "  进程    : ${comm:-未知}"
            [[ -n "$unit" ]] && echo "  服务    : ${unit}"
            echo "  命令    : ${args:-未知}"
            echo ""
        done <<<"$pids"
    else
        echo -e "${YELLOW}[提示] ss 没有返回可识别 PID，可能是权限、内核或容器网络限制。${PLAIN}"
        echo ""
    fi

    docker_lines=$(server_tool_port_docker_containers "$port" 2>/dev/null || true)
    if [[ -n "$docker_lines" ]]; then
        echo -e "${YELLOW}Docker 容器端口映射:${PLAIN}"
        while IFS=$'\t' read -r cid cname cports; do
            echo "  容器    : ${cname} (${cid})"
            echo "  映射    : ${cports}"
        done <<<"$docker_lines"
        echo ""
    fi

    return 0
}

server_tool_port_stop_systemd_units() {
    local port="$1" disable="${2:-no}" pids pid unit svc
    local -A seen_units=()
    local found=0 failed=0

    pids=$(server_tool_port_listener_pids "$port" 2>/dev/null || true)
    [[ -n "$pids" ]] || { echo -e "${YELLOW}没有发现可识别的监听 PID。${PLAIN}"; return 1; }

    while read -r pid; do
        [[ -n "$pid" ]] || continue
        unit=$(server_tool_pid_systemd_unit "$pid" 2>/dev/null || true)
        [[ -n "$unit" ]] || continue
        [[ -n "${seen_units[$unit]:-}" ]] && continue
        seen_units["$unit"]=1
        found=1
        svc=${unit%.service}
        case "$svc" in
            ssh|sshd)
                echo -e "${RED}[拒绝] 不允许通过端口释放工具停止 SSH 服务：${svc}${PLAIN}"
                failed=1; continue ;;
        esac
        echo -e "${YELLOW}>> 处理服务 ${svc}...${PLAIN}"
        if [[ "$disable" == "yes" ]]; then
            service_disable_now "$svc"
            if service_is_active "$svc"; then
                echo -e "${RED}[错误] ${svc} 停止/禁用失败。${PLAIN}"; failed=1
            else
                echo -e "${GREEN}✔ ${svc} 已停止并移除开机自启。${PLAIN}"
            fi
        else
            if service_stop "$svc"; then
                echo -e "${GREEN}✔ ${svc} 已停止。${PLAIN}"
            else
                echo -e "${RED}[错误] ${svc} 停止失败。${PLAIN}"; failed=1
            fi
        fi
    done <<<"$pids"

    [[ $found -eq 1 ]] || { echo -e "${YELLOW}没有检测到对应的系统服务。${PLAIN}"; return 1; }
    sleep 1
    [[ -z "$(server_tool_port_listener_lines "$port" 2>/dev/null || true)" ]] || {
        echo -e "${YELLOW}[提示] 端口 ${port} 仍有监听进程，请重新查看占用详情。${PLAIN}"
        return 1
    }
    [[ $failed -eq 0 ]]
}
server_tool_port_stop_docker() {
    local port="$1"
    local docker_lines cid cname cports
    local found=0 failed=0

    docker_lines=$(server_tool_port_docker_containers "$port" 2>/dev/null || true)
    [[ -n "$docker_lines" ]] || {
        echo -e "${YELLOW}没有发现映射端口 ${port} 的 Docker 容器。${PLAIN}"
        return 1
    }

    while IFS=$'\t' read -r cid cname cports; do
        [[ -n "$cid" ]] || continue
        found=1
        echo -e "${YELLOW}>> 停止 Docker 容器 ${cname} (${cid})...${PLAIN}"
        if docker stop "$cid"; then
            echo -e "${GREEN}✔ 容器 ${cname} 已停止。${PLAIN}"
        else
            echo -e "${RED}[错误] 容器 ${cname} 停止失败。${PLAIN}"
            failed=1
        fi
    done <<<"$docker_lines"

    sleep 1
    if [[ -n "$(server_tool_port_listener_lines "$port" 2>/dev/null || true)" ]]; then
        echo -e "${YELLOW}[提示] 端口 ${port} 仍有监听进程。${PLAIN}"
        return 1
    fi

    [[ $found -eq 1 && $failed -eq 0 ]]
}

server_tool_port_terminate_processes() {
    local port="$1"
    local pids pid comm confirm
    local -a targets=()
    local -a remaining=()

    pids=$(server_tool_port_listener_pids "$port" 2>/dev/null || true)
    [[ -n "$pids" ]] || {
        echo -e "${YELLOW}没有发现可结束的监听 PID。${PLAIN}"
        return 1
    }

    while read -r pid; do
        [[ -n "$pid" ]] || continue

        if [[ "$pid" == "1" || "$pid" == "$$" || "$pid" == "$PPID" ]]; then
            echo -e "${RED}[拒绝] PID ${pid} 属于关键/当前进程，不允许结束。${PLAIN}"
            continue
        fi

        comm=$(ps -p "$pid" -o comm= 2>/dev/null | xargs || true)
        case "$comm" in
            sshd|systemd|init)
                echo -e "${RED}[拒绝] 不允许直接结束关键进程 ${comm} (PID ${pid})。${PLAIN}"
                continue
                ;;
        esac

        targets+=("$pid")
    done <<<"$pids"

    [[ ${#targets[@]} -gt 0 ]] || {
        echo -e "${RED}[错误] 没有安全可结束的监听进程。${PLAIN}"
        return 1
    }

    echo ""
    echo -e "${YELLOW}[警告] 将直接结束以下 PID：${targets[*]}${PLAIN}"
    echo "优先发送 SIGTERM。"
    read -rp "确认直接结束进程？请输入 RELEASE: " confirm
    [[ "$confirm" == "RELEASE" ]] || {
        echo "已取消。"
        return 0
    }

    for pid in "${targets[@]}"; do
        kill "$pid" 2>/dev/null || true
    done

    sleep 2

    for pid in "${targets[@]}"; do
        kill -0 "$pid" 2>/dev/null && remaining+=("$pid")
    done

    if [[ ${#remaining[@]} -gt 0 ]]; then
        echo -e "${YELLOW}[提示] PID ${remaining[*]} 在 SIGTERM 后仍未退出。${PLAIN}"
        read -rp "如确认强制结束，请输入 KILL: " confirm
        if [[ "$confirm" == "KILL" ]]; then
            for pid in "${remaining[@]}"; do
                kill -9 "$pid" 2>/dev/null || true
            done
            sleep 1
        else
            echo "已取消强制结束。"
        fi
    fi

    if [[ -z "$(server_tool_port_listener_lines "$port" 2>/dev/null || true)" ]]; then
        echo -e "${GREEN}✔ 端口 ${port} 已释放。${PLAIN}"
        return 0
    fi

    echo -e "${YELLOW}[提示] 端口 ${port} 仍被占用。若进程自动重启，通常说明背后还有 systemd / OpenRC / Docker / Supervisor 等守护机制。${PLAIN}"
    return 1
}

server_tool_port_release() {
    local port c
    local docker_lines pids pid unit has_unit=0

    clear
    echo -e "${CYAN}════════════════ 当前全部监听端口 ════════════════${PLAIN}"
    server_tool_port_usage_show_all
    echo ""
    echo -e "${YELLOW}请输入需要释放的端口号；输入 0 返回。${PLAIN}"
    read -rp "端口号 [0=返回]: " port

    [[ "$port" == "0" ]] && return

    if ! validate_port_number "$port"; then
        echo -e "${RED}端口无效。${PLAIN}"
        pause
        return
    fi

    if server_tool_port_is_current_ssh "$port"; then
        echo -e "${RED}════════════════ 安全保护 ════════════════${PLAIN}"
        echo -e "${RED}[拒绝] 端口 ${port} 正是当前 SSH 会话使用的服务器端口。${PLAIN}"
        echo -e "${YELLOW}为了避免把当前远程连接直接断开，本工具不会释放该端口。${PLAIN}"
        pause
        return
    fi

    clear
    if ! server_tool_port_release_show_targets "$port"; then
        pause
        return
    fi

    pids=$(server_tool_port_listener_pids "$port" 2>/dev/null || true)
    while read -r pid; do
        [[ -n "$pid" ]] || continue
        unit=$(server_tool_pid_systemd_unit "$pid" 2>/dev/null || true)
        if [[ -n "$unit" && "$unit" != "ssh.service" && "$unit" != "sshd.service" ]]; then
            has_unit=1
            break
        fi
    done <<<"$pids"

    docker_lines=$(server_tool_port_docker_containers "$port" 2>/dev/null || true)

    echo "请选择释放方式："
    if [[ $has_unit -eq 1 ]]; then
        echo "  1. 停止对应系统服务"
        echo "  2. 停止并禁用对应系统服务"
    else
        echo "  1. 停止对应系统服务（未检测到）"
        echo "  2. 停止并禁用对应系统服务（未检测到）"
    fi

    if [[ -n "$docker_lines" ]]; then
        echo "  3. 停止对应 Docker 容器"
    else
        echo "  3. 停止对应 Docker 容器（未检测到）"
    fi

    echo "  4. 直接结束监听进程"
    echo "  0. 取消"
    read -rp "请选择 [0-4]: " c

    case "$c" in
        1)
            server_tool_port_stop_systemd_units "$port" "no"
            ;;
        2)
            echo -e "${YELLOW}[注意] 该操作会同时取消对应服务的开机自启。${PLAIN}"
            read -rp "确认继续？请输入 DISABLE: " c
            [[ "$c" == "DISABLE" ]] && server_tool_port_stop_systemd_units "$port" "yes"
            ;;
        3)
            server_tool_port_stop_docker "$port"
            ;;
        4)
            server_tool_port_terminate_processes "$port"
            ;;
        0)
            return
            ;;
        *)
            echo -e "${RED}输入无效。${PLAIN}"
            ;;
    esac

    echo ""
    if [[ -n "$(server_tool_port_listener_lines "$port" 2>/dev/null || true)" ]]; then
        echo -e "${YELLOW}端口 ${port} 当前仍有监听：${PLAIN}"
        server_tool_port_listener_lines "$port"
    else
        echo -e "${GREEN}✔ 端口 ${port} 当前已空闲。${PLAIN}"
    fi
    pause
}

server_tool_port_usage() {
    local c port
    while true; do
        clear
        echo -e "${CYAN}════════════════════ 端口占用 ════════════════════${PLAIN}"
        echo "  1. 查看全部监听端口"
        echo "  2. 查询指定端口"
        echo "  3. 释放指定端口"
        echo "  0. 返回"
        echo -e "${CYAN}═══════════════════════════════════════════════════${PLAIN}"
        read -rp "请选择 [0-3]: " c
        case "$c" in
            1)
                clear
                server_tool_port_usage_show_all
                pause
                ;;
            2)
                read -rp "请输入端口号: " port
                if ! validate_port_number "$port"; then
                    echo -e "${RED}端口无效。${PLAIN}"
                    pause
                    continue
                fi
                clear
                server_tool_port_usage_detail "$port"
                pause
                ;;
            3)
                server_tool_port_release
                ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

server_tool_timezone_management() {
    local c zone
    if platform_is_alpine && [[ ! -e /usr/share/zoneinfo/UTC ]]; then
        pkg_install tzdata || { echo -e "${RED}[错误] tzdata 安装失败。${PLAIN}"; pause; return; }
    fi
    while true; do
        clear
        echo -e "${CYAN}════════════════════ 时区管理 ════════════════════${PLAIN}"
        echo "当前时区: $(timedatectl show -p Timezone --value 2>/dev/null || date +%Z)"
        echo ""
        echo "  1. UTC"
        echo "  2. Asia/Shanghai"
        echo "  3. Asia/Tokyo"
        echo "  4. America/Los_Angeles"
        echo "  5. Europe/London"
        echo "  6. 自定义 IANA 时区"
        echo "  0. 返回"
        read -rp "请选择 [0-6]: " c
        case "$c" in
            1) zone="UTC" ;;
            2) zone="Asia/Shanghai" ;;
            3) zone="Asia/Tokyo" ;;
            4) zone="America/Los_Angeles" ;;
            5) zone="Europe/London" ;;
            6)
                read -rp "请输入时区，例如 Asia/Singapore: " zone
                ;;
            0) return ;;
            *) sleep 1; continue ;;
        esac

        if command -v timedatectl >/dev/null 2>&1 && timedatectl list-timezones 2>/dev/null | grep -Fxq "$zone"; then
            timedatectl set-timezone "$zone" &&
                echo -e "${GREEN}✔ 时区已设置为 ${zone}。${PLAIN}"
        elif [[ -e "/usr/share/zoneinfo/${zone}" ]]; then
            ln -sf "/usr/share/zoneinfo/${zone}" /etc/localtime
            echo "$zone" > /etc/timezone 2>/dev/null || true
            echo -e "${GREEN}✔ 时区已设置为 ${zone}。${PLAIN}"
        else
            echo -e "${RED}[错误] 无效时区: ${zone}${PLAIN}"
        fi
        pause
    done
}

server_tool_ssh_ports() {
    if command -v sshd >/dev/null 2>&1; then
        sshd -T 2>/dev/null | awk '$1=="port" {print $2}' | sort -nu
    fi
}

server_tool_ssh_add_port() {
    local new_port old_ports target_conf service_name backup ans tmp_main use_dropin="no"
    local include_dir="/etc/ssh/sshd_config.d"
    local dropin="${include_dir}/99-ss2022-port.conf"
    local main_conf="/etc/ssh/sshd_config"

    command -v sshd >/dev/null 2>&1 || { echo -e "${RED}[错误] 未找到 sshd。${PLAIN}"; return 1; }
    old_ports=$(server_tool_ssh_ports)
    echo "当前 SSH 端口: $(tr '\n' ' ' <<<"$old_ports")"
    read -rp "请输入要新增的 SSH 端口: " new_port
    validate_port_number "$new_port" || { echo -e "${RED}[错误] 端口无效。${PLAIN}"; return 1; }
    if grep -qx "$new_port" <<<"$old_ports"; then
        echo -e "${YELLOW}该端口已经是 SSH 监听端口。${PLAIN}"; return 0
    fi
    if port_in_use_by_other_process "$new_port" "" >/tmp/ss2022-ssh-port.$$ 2>/dev/null; then
        echo -e "${RED}[错误] 端口 ${new_port} 已被其他进程占用。${PLAIN}"
        cat /tmp/ss2022-ssh-port.$$ 2>/dev/null || true; rm -f /tmp/ss2022-ssh-port.$$; return 1
    fi
    rm -f /tmp/ss2022-ssh-port.$$ 2>/dev/null || true
    echo -e "${YELLOW}[安全策略] 新端口会与现有 SSH 端口同时保留，不会删除旧端口。${PLAIN}"
    echo -e "${YELLOW}还需确认云厂商安全组/防火墙已放行 ${new_port}/TCP。${PLAIN}"
    read -rp "确认新增？[y/N]: " ans
    [[ "$ans" =~ ^[Yy]$ ]] || return 0

    if grep -Eiq '^[[:space:]]*Include[[:space:]]+.*sshd_config\.d' "$main_conf" 2>/dev/null; then
        use_dropin="yes"
        mkdir -p "$include_dir"
        target_conf="$dropin"
        backup="${dropin}.bak.$(date +%Y%m%d-%H%M%S)"
        [[ -f "$dropin" ]] && cp -a "$dropin" "$backup"
        {
            echo "# Managed by ss2022.sh - preserve existing SSH ports"
            while read -r p; do [[ -n "$p" ]] && echo "Port $p"; done <<<"$old_ports"
            echo "Port $new_port"
        } > "$dropin"
    else
        target_conf="$main_conf"
        backup="${STATE_DIR}/sshd_config.bak.$(date +%Y%m%d-%H%M%S)"
        mkdir -p "$STATE_DIR"; chmod 700 "$STATE_DIR"
        cp -a "$main_conf" "$backup" || return 1
        tmp_main=$(mktemp /tmp/ss2022-sshd.XXXXXX) || return 1
        awk '
          $0=="# BEGIN ss2022 managed ports" {skip=1; next}
          $0=="# END ss2022 managed ports" {skip=0; next}
          !skip {print}
        ' "$main_conf" > "$tmp_main"
        {
            cat "$tmp_main"
            echo "# BEGIN ss2022 managed ports"
            while read -r p; do [[ -n "$p" ]] && echo "Port $p"; done <<<"$old_ports"
            echo "Port $new_port"
            echo "# END ss2022 managed ports"
        } > "$main_conf"
        rm -f "$tmp_main"
    fi

    if ! sshd -t; then
        echo -e "${RED}[错误] sshd 配置校验失败，正在回滚。${PLAIN}"
        if [[ "$use_dropin" == "yes" ]]; then
            [[ -f "$backup" ]] && mv -f "$backup" "$dropin" || rm -f "$dropin"
        else
            cp -af "$backup" "$main_conf"
        fi
        sshd -t >/dev/null 2>&1 || true
        return 1
    fi

    if service_exists ssh; then service_name="ssh"; else service_name="sshd"; fi
    if ! service_reload "$service_name" 2>/dev/null; then
        echo -e "${RED}[错误] SSH reload 失败，正在回滚。${PLAIN}"
        if [[ "$use_dropin" == "yes" ]]; then
            [[ -f "$backup" ]] && mv -f "$backup" "$dropin" || rm -f "$dropin"
        else
            cp -af "$backup" "$main_conf"
        fi
        service_reload "$service_name" >/dev/null 2>&1 || true
        return 1
    fi
    sleep 1
    if ss -H -lnt 2>/dev/null | awk -v p="$new_port" '{addr=$4; n=split(addr,a,":"); if (a[n]==p) found=1} END {exit !found}'; then
        rm -f "$backup"
        echo -e "${GREEN}✔ SSH 已新增端口 ${new_port}，旧端口继续保留。${PLAIN}"
        echo -e "${YELLOW}请先新开一个 SSH 会话验证 ${new_port} 可登录，再考虑手工移除旧端口。${PLAIN}"
        return 0
    fi
    echo -e "${YELLOW}[警告] sshd 配置已通过，但暂未检测到 ${new_port} 正在监听。请不要关闭当前 SSH 会话。${PLAIN}"
    return 1
}
server_tool_ssh_management() {
    local c
    while true; do
        clear
        echo -e "${CYAN}════════════════════ SSH 端口 ════════════════════${PLAIN}"
        echo "当前端口:"
        server_tool_ssh_ports | sed 's/^/  - /'
        echo ""
        echo "  1. 安全新增 SSH 端口（保留旧端口）"
        echo "  0. 返回"
        read -rp "请选择 [0-1]: " c
        case "$c" in
            1) server_tool_ssh_add_port; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

server_tool_tg_monitor_ensure_worker() {
    install -d -m 755 /usr/local/lib/ss2022 || return 1
    mkdir -p "$STATE_DIR" || return 1
    chmod 700 "$STATE_DIR"
    cat > "$TG_MONITOR_WORKER" <<'TGWORKER'
#!/bin/bash
set -u
CONF="/etc/ss2022/tg-monitor.conf"
STATE="/etc/ss2022/tg-monitor.state"
LOCKDIR="/run/ss2022-tg-monitor.lockdir"
[[ -f "$CONF" ]] || exit 0
# shellcheck disable=SC1090
source "$CONF"
if ! mkdir "$LOCKDIR" 2>/dev/null; then exit 0; fi
trap 'rmdir "$LOCKDIR" >/dev/null 2>&1 || true' EXIT INT TERM

send_tg() {
    local msg="$1"
    [[ -n "${TG_BOT_TOKEN:-}" && -n "${TG_CHAT_ID:-}" ]] || return 0
    curl -fsS --connect-timeout 5 --max-time 10 -X POST "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage" --data-urlencode "chat_id=${TG_CHAT_ID}" --data-urlencode "text=${msg}" >/dev/null 2>&1 || true
}
traffic_bytes() {
    awk 'BEGIN {rx=0;tx=0} {iface=$1;gsub(":","",iface); if (iface ~ /^(eth|ens|enp|eno|venet|bond)[A-Za-z0-9_.-]*$/) {rx+=$2;tx+=$10}} END {printf "%.0f %.0f\n",rx,tx}' /proc/net/dev
}
period_key() {
    local day now_day year month prev_year prev_month
    day="${RESET_DAY:-1}"; now_day=$(date +%d | sed 's/^0//'); year=$(date +%Y); month=$(date +%m | sed 's/^0//')
    if [[ "$now_day" -ge "$day" ]]; then printf "%04d-%02d" "$year" "$month"; return; fi
    if [[ "$month" -eq 1 ]]; then prev_year=$((year-1)); prev_month=12; else prev_year=$year; prev_month=$((month-1)); fi
    printf "%04d-%02d" "$prev_year" "$prev_month"
}
human_gb() { awk -v b="$1" 'BEGIN {printf "%.2f",b/1073741824}'; }
percent_of() { local bytes="$1" limit_gb="$2"; if [[ ! "$limit_gb" =~ ^[0-9]+$ || "$limit_gb" -le 0 ]]; then echo 0; else awk -v b="$bytes" -v g="$limit_gb" 'BEGIN {printf "%.0f",(b/(g*1073741824))*100}'; fi; }
CURRENT_RX=0; CURRENT_TX=0; read -r CURRENT_RX CURRENT_TX < <(traffic_bytes)
PERIOD="$(period_key)"
LAST_RX=0; LAST_TX=0; TOTAL_RX=0; TOTAL_TX=0; STATE_PERIOD=""
RX_WARN1=0; RX_WARN2=0; RX_CRITICAL=0; TX_WARN1=0; TX_WARN2=0; TX_CRITICAL=0
if [[ -f "$STATE" ]]; then
    # shellcheck disable=SC1090
    source "$STATE"
fi
if [[ "$STATE_PERIOD" != "$PERIOD" ]]; then
    STATE_PERIOD="$PERIOD"; LAST_RX="$CURRENT_RX"; LAST_TX="$CURRENT_TX"; TOTAL_RX=0; TOTAL_TX=0
    RX_WARN1=0; RX_WARN2=0; RX_CRITICAL=0; TX_WARN1=0; TX_WARN2=0; TX_CRITICAL=0
else
    if [[ "$CURRENT_RX" -ge "$LAST_RX" ]]; then TOTAL_RX=$((TOTAL_RX+CURRENT_RX-LAST_RX)); else TOTAL_RX=$((TOTAL_RX+CURRENT_RX)); fi
    if [[ "$CURRENT_TX" -ge "$LAST_TX" ]]; then TOTAL_TX=$((TOTAL_TX+CURRENT_TX-LAST_TX)); else TOTAL_TX=$((TOTAL_TX+CURRENT_TX)); fi
    LAST_RX="$CURRENT_RX"; LAST_TX="$CURRENT_TX"
fi
HOST_LABEL="${HOST_LABEL:-$(hostname)}"; WARN1_PERCENT="${WARN1_PERCENT:-80}"; WARN2_PERCENT="${WARN2_PERCENT:-90}"; AUTO_SHUTDOWN="${AUTO_SHUTDOWN:-no}"; SHUTDOWN_PERCENT="${SHUTDOWN_PERCENT:-95}"
rx_percent=$(percent_of "$TOTAL_RX" "${RX_LIMIT_GB:-0}"); tx_percent=$(percent_of "$TOTAL_TX" "${TX_LIMIT_GB:-0}")
rx_gb=$(human_gb "$TOTAL_RX"); tx_gb=$(human_gb "$TOTAL_TX")
notify_threshold() {
    local direction="$1" percent="$2" used_gb="$3" limit="$4" warn1_var warn2_var critical_var
    if [[ "$direction" == "入站" ]]; then warn1_var="RX_WARN1"; warn2_var="RX_WARN2"; critical_var="RX_CRITICAL"; else warn1_var="TX_WARN1"; warn2_var="TX_WARN2"; critical_var="TX_CRITICAL"; fi
    [[ "$limit" =~ ^[0-9]+$ && "$limit" -gt 0 ]] || return 0
    if [[ "$percent" -ge 100 && "${!critical_var}" -eq 0 ]]; then
        printf -v "$critical_var" 1
        send_tg "🚨 ${HOST_LABEL}\n${direction}流量已达到 ${used_gb} GB / ${limit} GB（${percent}%）\n已达到流量上限。"
    elif [[ "$percent" -ge "$WARN2_PERCENT" && "${!warn2_var}" -eq 0 ]]; then
        printf -v "$warn2_var" 1
        send_tg "⚠️ ${HOST_LABEL}\n${direction}流量已达到 ${used_gb} GB / ${limit} GB（${percent}%）\n已达到第二预警线 ${WARN2_PERCENT}%。"
    elif [[ "$percent" -ge "$WARN1_PERCENT" && "${!warn1_var}" -eq 0 ]]; then
        printf -v "$warn1_var" 1
        send_tg "⚠️ ${HOST_LABEL}\n${direction}流量已达到 ${used_gb} GB / ${limit} GB（${percent}%）\n已达到第一预警线 ${WARN1_PERCENT}%。"
    fi
}
notify_threshold "入站" "$rx_percent" "$rx_gb" "${RX_LIMIT_GB:-0}"
notify_threshold "出站" "$tx_percent" "$tx_gb" "${TX_LIMIT_GB:-0}"
tmp="${STATE}.tmp.$$"; umask 077
cat > "$tmp" <<EOF
STATE_PERIOD='${STATE_PERIOD}'
LAST_RX=${LAST_RX}
LAST_TX=${LAST_TX}
TOTAL_RX=${TOTAL_RX}
TOTAL_TX=${TOTAL_TX}
RX_WARN1=${RX_WARN1}
RX_WARN2=${RX_WARN2}
RX_CRITICAL=${RX_CRITICAL}
TX_WARN1=${TX_WARN1}
TX_WARN2=${TX_WARN2}
TX_CRITICAL=${TX_CRITICAL}
EOF
mv -f "$tmp" "$STATE"; chmod 600 "$STATE"
shutdown_needed=0
if [[ "${RX_LIMIT_GB:-0}" =~ ^[0-9]+$ && "${RX_LIMIT_GB:-0}" -gt 0 && "$rx_percent" -ge "$SHUTDOWN_PERCENT" ]]; then shutdown_needed=1; fi
if [[ "${TX_LIMIT_GB:-0}" =~ ^[0-9]+$ && "${TX_LIMIT_GB:-0}" -gt 0 && "$tx_percent" -ge "$SHUTDOWN_PERCENT" ]]; then shutdown_needed=1; fi
if [[ "$shutdown_needed" -eq 1 && "$AUTO_SHUTDOWN" == "yes" ]]; then
    send_tg "⛔ ${HOST_LABEL}\n流量达到自动关机阈值 ${SHUTDOWN_PERCENT}%，服务器即将自动关机。"
    sync
    shutdown -h now
fi
TGWORKER
    chmod 700 "$TG_MONITOR_WORKER"

    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        cat > "$TG_MONITOR_SERVICE" <<EOF
[Unit]
Description=ss2022 TG-BOT Traffic Monitor
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=${TG_MONITOR_WORKER}
EOF
        cat > "$TG_MONITOR_TIMER" <<'EOF'
[Unit]
Description=Run ss2022 TG-BOT Traffic Monitor Every Minute

[Timer]
OnBootSec=2min
OnUnitActiveSec=60s
AccuracySec=5s
Persistent=true
Unit=ss2022-tg-monitor.service

[Install]
WantedBy=timers.target
EOF
        service_daemon_reload || return 1
    else
        mkdir -p "$(dirname "$TG_MONITOR_CRON_FILE")"
        touch "$TG_MONITOR_CRON_FILE"
        sed -i "/ss2022-tg-monitor/d" "$TG_MONITOR_CRON_FILE"
        echo "* * * * * $TG_MONITOR_WORKER >/dev/null 2>&1 $TG_MONITOR_CRON_TAG" >> "$TG_MONITOR_CRON_FILE"
        service_enable_now crond >/dev/null 2>&1 || {
            echo -e "${RED}[错误] OpenRC crond 启动失败。${PLAIN}"
            return 1
        }
    fi
}

server_tool_tg_monitor_send_test() {
    local token chat_id host
    [[ -f "$TG_MONITOR_CONF" ]] || {
        echo -e "${YELLOW}尚未配置 TG-BOT 流量监控。${PLAIN}"
        return 1
    }

    # shellcheck disable=SC1090
    source "$TG_MONITOR_CONF"
    token="${TG_BOT_TOKEN:-}"
    chat_id="${TG_CHAT_ID:-}"
    host="${HOST_LABEL:-$(hostname)}"

    if curl -fsS --connect-timeout 5 --max-time 10 \
        -X POST "https://api.telegram.org/bot${token}/sendMessage" \
        --data-urlencode "chat_id=${chat_id}" \
        --data-urlencode "text=✅ ${host}：ss2022 TG-BOT 流量监控测试消息发送成功。" \
        >/dev/null 2>&1; then
        echo -e "${GREEN}✔ Telegram 测试消息已发送。${PLAIN}"
        return 0
    fi

    echo -e "${RED}[错误] Telegram 消息发送失败，请检查 Bot Token、Chat ID 和服务器网络。${PLAIN}"
    return 1
}

server_tool_tg_monitor_configure() {
    local token chat_id rx_limit tx_limit reset_day warn1 warn2 shutdown_percent auto_shutdown host_label
    local current_token="" current_chat="" ans

    if [[ -f "$TG_MONITOR_CONF" ]]; then
        # shellcheck disable=SC1090
        source "$TG_MONITOR_CONF"
        current_token="${TG_BOT_TOKEN:-}"
        current_chat="${TG_CHAT_ID:-}"
    fi

    clear
    echo -e "${CYAN}════════════ TG-BOT 流量监控配置 ════════════${PLAIN}"
    echo "说明："
    echo "  - 每分钟累计公网网卡收发流量；累计状态写入磁盘，重启 VPS 后不会清零。"
    echo "  - 默认在 80% / 90% / 100% 三个阶段发送 Telegram 预警。"
    echo "  - 自动关机阈值独立配置，默认 95%。"
    echo "  - 新启用时从当前流量计数作为起点，只统计启用后的流量。"
    echo ""

    if [[ -n "$current_token" ]]; then
        read -rp "Telegram Bot Token [回车保持现有 Token]: " token
        token=${token:-$current_token}
    else
        read -rp "Telegram Bot Token: " token
    fi

    if [[ ! "$token" =~ ^[0-9]+:[A-Za-z0-9_-]+$ ]]; then
        echo -e "${RED}[错误] Bot Token 格式不正确。${PLAIN}"
        pause
        return
    fi

    if [[ -n "$current_chat" ]]; then
        read -rp "Telegram Chat ID [回车保持: ${current_chat}]: " chat_id
        chat_id=${chat_id:-$current_chat}
    else
        read -rp "Telegram Chat ID: " chat_id
    fi

    if [[ ! "$chat_id" =~ ^-?[0-9]+$ ]]; then
        echo -e "${RED}[错误] Chat ID 应为数字，可为负数（群组）。${PLAIN}"
        pause
        return
    fi

    read -rp "每月入站流量上限 GB [默认 1000，0=不限制]: " rx_limit
    rx_limit=${rx_limit:-1000}
    read -rp "每月出站流量上限 GB [默认 1000，0=不限制]: " tx_limit
    tx_limit=${tx_limit:-1000}
    read -rp "每月流量重置日 [默认 1，范围 1-28]: " reset_day
    reset_day=${reset_day:-1}
    read -rp "第一预警百分比 [默认 80]: " warn1
    warn1=${warn1:-80}
    read -rp "第二预警百分比 [默认 90]: " warn2
    warn2=${warn2:-90}
    read -rp "自动关机阈值百分比 [默认 95]: " shutdown_percent
    shutdown_percent=${shutdown_percent:-95}

    for n in "$rx_limit" "$tx_limit" "$reset_day" "$warn1" "$warn2" "$shutdown_percent"; do
        [[ "$n" =~ ^[0-9]+$ ]] || {
            echo -e "${RED}[错误] 阈值必须为整数。${PLAIN}"
            pause
            return
        }
    done

    if [[ "$reset_day" -lt 1 || "$reset_day" -gt 28 ]]; then
        echo -e "${RED}[错误] 重置日必须为 1-28。${PLAIN}"
        pause
        return
    fi

    if [[ "$warn1" -lt 1 || "$warn1" -ge "$warn2" || "$warn2" -ge 100 ]]; then
        echo -e "${RED}[错误] 预警比例必须满足 1 <= 第一预警 < 第二预警 < 100。${PLAIN}"
        pause
        return
    fi

    if [[ "$shutdown_percent" -lt 1 || "$shutdown_percent" -gt 100 ]]; then
        echo -e "${RED}[错误] 自动关机阈值必须在 1-100%。${PLAIN}"
        pause
        return
    fi

    read -rp "达到 ${shutdown_percent}% 后自动关机？[y/N]: " ans
    if [[ "$ans" =~ ^[Yy]$ ]]; then
        auto_shutdown="yes"
        echo -e "${YELLOW}[警告] 自动关机启用后，任一启用方向达到 ${shutdown_percent}% 会执行 shutdown -h now。${PLAIN}"
        read -rp "再次确认启用自动关机？[y/N]: " ans
        [[ "$ans" =~ ^[Yy]$ ]] || auto_shutdown="no"
    else
        auto_shutdown="no"
    fi

    host_label=$(hostname 2>/dev/null || echo "VPS")

    mkdir -p "$STATE_DIR"
    chmod 700 "$STATE_DIR"
    umask 077
    cat > "$TG_MONITOR_CONF" <<EOF
TG_BOT_TOKEN='${token}'
TG_CHAT_ID='${chat_id}'
HOST_LABEL='${host_label}'
RX_LIMIT_GB=${rx_limit}
TX_LIMIT_GB=${tx_limit}
RESET_DAY=${reset_day}
WARN1_PERCENT=${warn1}
WARN2_PERCENT=${warn2}
SHUTDOWN_PERCENT=${shutdown_percent}
AUTO_SHUTDOWN='${auto_shutdown}'
EOF
    chmod 600 "$TG_MONITOR_CONF"

    server_tool_tg_monitor_ensure_worker || {
        echo -e "${RED}[错误] TG-BOT 监控服务生成失败。${PLAIN}"
        pause
        return
    }

    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        systemctl enable --now ss2022-tg-monitor.timer >/dev/null 2>&1 || {
            echo -e "${RED}[错误] TG-BOT 监控 timer 启动失败。${PLAIN}"; pause; return
        }
    fi
    # 立即运行一次，建立初始状态。OpenRC 后续由 crond 每分钟执行。
    "$TG_MONITOR_WORKER" >/dev/null 2>&1 || true

    echo -e "${GREEN}✔ TG-BOT 流量监控已启用。${PLAIN}"
    server_tool_tg_monitor_send_test
    pause
}

server_tool_tg_monitor_status() {
    local enabled="未启用" rx_limit="-" tx_limit="-" reset_day="-" warn1="-" warn2="-" shutdown_percent="95" auto="-"
    local total_rx=0 total_tx=0 period="-" rx_gb tx_gb token_masked="-"
    [[ -f "$TG_MONITOR_CONF" ]] && {
        # shellcheck disable=SC1090
        source "$TG_MONITOR_CONF"
        rx_limit="${RX_LIMIT_GB:-0}"; tx_limit="${TX_LIMIT_GB:-0}"; reset_day="${RESET_DAY:-1}"
        warn1="${WARN1_PERCENT:-80}"; warn2="${WARN2_PERCENT:-90}"; shutdown_percent="${SHUTDOWN_PERCENT:-95}"; auto="${AUTO_SHUTDOWN:-no}"
        [[ -n "${TG_BOT_TOKEN:-}" ]] && token_masked="${TG_BOT_TOKEN:0:6}******"
    }
    [[ -f "$TG_MONITOR_STATE" ]] && {
        # shellcheck disable=SC1090
        source "$TG_MONITOR_STATE"
        total_rx="${TOTAL_RX:-0}"; total_tx="${TOTAL_TX:-0}"; period="${STATE_PERIOD:--}"
    }
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        if systemctl is-active --quiet ss2022-tg-monitor.timer 2>/dev/null; then enabled="运行中"; elif systemctl is-enabled --quiet ss2022-tg-monitor.timer 2>/dev/null; then enabled="已启用但未运行"; fi
    else
        if grep -q "ss2022-tg-monitor" "$TG_MONITOR_CRON_FILE" 2>/dev/null && service_is_active crond; then enabled="运行中（OpenRC crond）"; elif grep -q "ss2022-tg-monitor" "$TG_MONITOR_CRON_FILE" 2>/dev/null; then enabled="已配置但 crond 未运行"; fi
    fi
    rx_gb=$(awk -v b="$total_rx" 'BEGIN {printf "%.2f",b/1073741824}'); tx_gb=$(awk -v b="$total_tx" 'BEGIN {printf "%.2f",b/1073741824}')
    clear
    echo -e "${CYAN}════════════ TG-BOT 流量监控状态 ════════════${PLAIN}"
    echo "  状态         : ${enabled}"
    echo "  统计周期     : ${period} / 每月 ${reset_day} 日重置"
    echo "  当前入站累计 : ${rx_gb} GB / ${rx_limit} GB"
    echo "  当前出站累计 : ${tx_gb} GB / ${tx_limit} GB"
    echo "  TG Token     : ${token_masked}"
    echo "  Chat ID      : ${TG_CHAT_ID:--}"
    echo "  预警线       : ${warn1}% / ${warn2}% / 100%"
    echo "  关机阈值     : ${shutdown_percent}%"
    echo "  自动关机     : $([[ "$auto" == "yes" ]] && echo "开启" || echo "关闭")"
    echo -e "${CYAN}═══════════════════════════════════════════════${PLAIN}"
}
server_tool_tg_monitor_disable() {
    local ans
    read -rp "确认停用 TG-BOT 流量监控？配置和累计数据会保留。[y/N]: " ans
    [[ "$ans" =~ ^[Yy]$ ]] || return 0
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        systemctl disable --now ss2022-tg-monitor.timer >/dev/null 2>&1 || true
    else
        [[ -f "$TG_MONITOR_CRON_FILE" ]] && sed -i "/ss2022-tg-monitor/d" "$TG_MONITOR_CRON_FILE"
    fi
    echo -e "${GREEN}✔ TG-BOT 流量监控已停用。${PLAIN}"
}
server_tool_tg_monitor_reset() {
    local ans
    read -rp "确认清零当前累计流量和预警状态？[y/N]: " ans
    [[ "$ans" =~ ^[Yy]$ ]] || return 0
    rm -f "$TG_MONITOR_STATE"
    [[ -x "$TG_MONITOR_WORKER" ]] && "$TG_MONITOR_WORKER" >/dev/null 2>&1 || true
    echo -e "${GREEN}✔ 流量累计已重新从当前时刻开始统计。${PLAIN}"
}
server_tool_tg_monitor_remove() {
    local ans
    read -rp "确认彻底删除 TG-BOT 流量监控配置、Token 和累计数据？[y/N]: " ans
    [[ "$ans" =~ ^[Yy]$ ]] || return 0
    if [[ "$PLATFORM_INIT" == "systemd" ]]; then
        systemctl disable --now ss2022-tg-monitor.timer >/dev/null 2>&1 || true
    else
        [[ -f "$TG_MONITOR_CRON_FILE" ]] && sed -i "/ss2022-tg-monitor/d" "$TG_MONITOR_CRON_FILE"
    fi
    rm -f "$TG_MONITOR_TIMER" "$TG_MONITOR_SERVICE" "$TG_MONITOR_WORKER" "$TG_MONITOR_CONF" "$TG_MONITOR_STATE"
    service_daemon_reload >/dev/null 2>&1 || true
    echo -e "${GREEN}✔ TG-BOT 流量监控已彻底删除。${PLAIN}"
}
server_tool_tg_monitor_management() {
    local c
    while true; do
        server_tool_tg_monitor_status
        echo ""
        echo "  1. 配置 / 启用监控"
        echo "  2. 发送 TG 测试消息"
        echo "  3. 清零流量累计"
        echo "  4. 停用监控（保留配置）"
        echo "  5. 删除监控配置"
        echo "  0. 返回"
        read -rp "请选择 [0-5]: " c
        case "$c" in
            1) server_tool_tg_monitor_configure ;;
            2) server_tool_tg_monitor_send_test; pause ;;
            3) server_tool_tg_monitor_reset; pause ;;
            4) server_tool_tg_monitor_disable; pause ;;
            5) server_tool_tg_monitor_remove; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

server_tool_reboot() {
    local ans
    clear
    echo -e "${RED}════════════════════ 重启服务器 ════════════════════${PLAIN}"
    echo -e "${YELLOW}[警告] 重启会立即中断当前 SSH 会话和正在运行的任务。${PLAIN}"
    echo ""
    echo "为避免误触，请完整输入：REBOOT"
    read -rp "确认字符: " ans
    [[ "$ans" == "REBOOT" ]] || {
        echo "已取消重启。"
        pause
        return
    }
    sync
    reboot
}

server_management_tools() {
    while true; do
        clear
        echo -e "${CYAN}════════════════════ 服务器管理工具 ════════════════════${PLAIN}"
        echo "  1. 系统信息"
        echo "  2. 查看端口占用"
        echo "  3. TG-BOT 流量监控 / 预警 / 自动关机"
        echo "  4. 系统更新 / 清理"
        echo "  5. Swap 虚拟内存"
        echo "  6. BBR 加速"
        echo "  7. DNS 管理"
        echo "  8. IPv4 / IPv6 管理"
        echo "  9. 系统时区"
        echo " 10. SSH 端口管理"
        echo " 11. 重启服务器"
        echo "  0. 返回"
        echo -e "${CYAN}═══════════════════════════════════════════════════════${PLAIN}"
        read -rp "请选择 [0-11]: " c
        case "$c" in
            1) server_tool_system_info; pause ;;
            2) server_tool_port_usage ;;
            3) server_tool_tg_monitor_management ;;
            4) server_tool_system_update ;;
            5) server_tool_swap_management ;;
            6) server_tool_bbr_management ;;
            7) server_tool_dns_management ;;
            8) server_tool_ip_family_management ;;
            9) server_tool_timezone_management ;;
            10) server_tool_ssh_management ;;
            11) server_tool_reboot ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

ensure_test_dependency() {
    local cmd="$1"
    local pkg="${2:-$1}"

    command -v "$cmd" >/dev/null 2>&1 && return 0

    echo -e "${YELLOW}>> 缺少 ${cmd}，正在安装 ${pkg}...${PLAIN}"

    if command -v apt-get >/dev/null 2>&1; then
        apt-get update -y >/dev/null 2>&1 || return 1
        apt-get install -y "$pkg" >/dev/null 2>&1 || return 1
    elif command -v dnf >/dev/null 2>&1; then
        dnf install -y "$pkg" >/dev/null 2>&1 || return 1
    elif command -v yum >/dev/null 2>&1; then
        yum install -y "$pkg" >/dev/null 2>&1 || return 1
    elif command -v apk >/dev/null 2>&1; then
        apk add --no-cache "$pkg" >/dev/null 2>&1 || return 1
    else
        echo -e "${RED}[错误] 未识别包管理器，请手动安装 ${pkg}。${PLAIN}"
        return 1
    fi

    command -v "$cmd" >/dev/null 2>&1
}

show_external_test_source() {
    local name="$1"
    local source="$2"
    echo ""
    echo -e "${CYAN}════════════════════ ${name} ════════════════════${PLAIN}"
    echo -e "${YELLOW}测试来源: ${source}${PLAIN}"
    echo -e "${YELLOW}说明: 测试组件仅用于检测；临时下载到 /tmp，校验来源完整性后执行，用完删除，不修改协议或分流配置。${PLAIN}"
    echo ""
}
server_test_download_release_asset() {
    local repo="$1" tag="$2" asset="$3" out="$4"
    local api meta url digest expected actual source ok=0

    ensure_test_dependency curl curl || return 1
    ensure_test_dependency jq jq || return 1
    command -v sha256sum >/dev/null 2>&1 || ensure_test_dependency sha256sum coreutils || return 1

    if [[ "$tag" == "latest" ]]; then
        api="https://api.github.com/repos/${repo}/releases/latest"
    else
        api="https://api.github.com/repos/${repo}/releases/tags/${tag}"
    fi
    meta=$(mktemp /tmp/ss2022-test-release.json.XXXXXX) || return 1
    if ! curl -fsSL --retry 2 --retry-delay 1 --connect-timeout 10 --max-time 30 -H "Accept: application/vnd.github+json" "$api" -o "$meta"; then
        rm -f "$meta"
        echo -e "${RED}[错误] 无法获取 ${repo} Release 元数据。${PLAIN}"
        return 1
    fi
    url=$(jq -r --arg a "$asset" '.assets[]? | select(.name==$a) | .browser_download_url // empty' "$meta" | head -n1)
    digest=$(jq -r --arg a "$asset" '.assets[]? | select(.name==$a) | .digest // empty' "$meta" | head -n1)
    rm -f "$meta"
    expected=${digest#sha256:}
    if [[ -z "$url" || ! "$expected" =~ ^[0-9a-fA-F]{64}$ ]]; then
        echo -e "${RED}[错误] Release 中未找到 ${asset} 或缺少官方 SHA256 digest。${PLAIN}"
        return 1
    fi

    local sources=("$url" "https://ghproxy.net/${url}" "https://gh-proxy.com/${url}")
    for source in "${sources[@]}"; do
        rm -f "$out"
        echo -e "${YELLOW}>> 下载并校验 ${asset}...${PLAIN}"
        if ! curl -fL --retry 2 --retry-delay 1 --connect-timeout 10 --max-time 120 "$source" -o "$out"; then
            continue
        fi
        actual=$(sha256sum "$out" | awk '{print $1}')
        if [[ "${actual,,}" == "${expected,,}" ]]; then
            ok=1
            break
        fi
        echo -e "${RED}[警告] SHA256 不匹配，拒绝执行当前下载结果。${PLAIN}"
    done
    [[ $ok -eq 1 ]] || { rm -f "$out"; echo -e "${RED}[错误] ${asset} 下载失败或 SHA256 校验失败。${PLAIN}"; return 1; }
    chmod 700 "$out"
    return 0
}

server_test_arch_asset() {
    local prefix="$1"
    case "$(uname -m)" in
        x86_64|amd64) printf "%s-linux-amd64" "$prefix" ;;
        aarch64|arm64) printf "%s-linux-arm64" "$prefix" ;;
        i386|i686) printf "%s-linux-386" "$prefix" ;;
        armv7l|armv7*) printf "%s-linux-arm" "$prefix" ;;
        *) return 1 ;;
    esac
}

server_test_detect_family_mode() {
    local has4=0 has6=0
    get_public_ipv4 >/dev/null 2>&1 && has4=1 || true
    get_public_ipv6 >/dev/null 2>&1 && has6=1 || true
    if [[ $has4 -eq 1 && $has6 -eq 1 ]]; then echo "both"
    elif [[ $has4 -eq 1 ]]; then echo "ipv4"
    elif [[ $has6 -eq 1 ]]; then echo "ipv6"
    else echo "none"; fi
}

run_external_curl_test() {
    local label="$1"
    local url="$2"
    shift 2

    local tmp=""
    tmp=$(mktemp /tmp/ss2022-external-test.sh.XXXXXX) || {
        echo -e "${RED}[错误] 无法创建临时测试文件。${PLAIN}"
        return 1
    }

    if ! curl -fLsS --retry 2 --retry-delay 1 \
        --connect-timeout 10 --max-time 60 \
        "$url" -o "$tmp"; then
        rm -f "$tmp"
        echo -e "${RED}[错误] ${label}脚本下载失败。${PLAIN}"
        return 1
    fi

    if [[ ! -s "$tmp" ]]; then
        rm -f "$tmp"
        echo -e "${RED}[错误] ${label}脚本下载结果为空。${PLAIN}"
        return 1
    fi

    chmod 700 "$tmp"

    # 第三方检测脚本可能用非 0 返回码表达内部检测状态。
    # 这里不把它二次解释成“脚本执行失败”；实际检测结果以第三方输出为准。
    bash "$tmp" "$@" || true

    rm -f "$tmp"
    return 0
}

test_ip_quality() {
    local asset tmp family check_mode
    clear
    show_external_test_source "IP 质量测试" "oneclickvirt/securityCheck"
    asset=$(server_test_arch_asset "securityCheck") || {
        echo -e "${RED}[错误] 当前 CPU 架构暂无 securityCheck 测试资产。${PLAIN}"; pause; return
    }
    family=$(server_test_detect_family_mode)
    case "$family" in
        both) check_mode="both" ;;
        ipv4) check_mode="ipv4" ;;
        ipv6) check_mode="ipv6" ;;
        *) echo -e "${RED}[错误] 未检测到可用公网 IPv4 / IPv6。${PLAIN}"; pause; return ;;
    esac
    tmp=$(mktemp /tmp/ss2022-securitycheck.XXXXXX) || { pause; return; }
    if server_test_download_release_asset "oneclickvirt/securityCheck" "output" "$asset" "$tmp"; then
        echo -e "${CYAN}检测地址族: ${check_mode}${PLAIN}"
        "$tmp" -l zh -c "$check_mode" -e yes || true
    fi
    rm -f "$tmp"
    echo ""
    pause
}
server_test_nexttrace_asset() {
    case "$(uname -m)" in
        x86_64|amd64) echo "nexttrace-tiny_linux_amd64" ;;
        aarch64|arm64) echo "nexttrace-tiny_linux_arm64" ;;
        i386|i686) echo "nexttrace-tiny_linux_386" ;;
        armv7l|armv7*) echo "nexttrace-tiny_linux_armv7" ;;
        *) return 1 ;;
    esac
}

server_test_write_return_targets() {
    local family="$1" out="$2"
    case "$family" in
        4)
            cat >"$out" <<'EOF'
ipv4.pek-4134.endpoint.nxtrace.org 北京电信
ipv4.pek-4837.endpoint.nxtrace.org 北京联通
ipv4.pek-9808.endpoint.nxtrace.org 北京移动
ipv4.sha-4134.endpoint.nxtrace.org 上海电信
ipv4.sha-4837.endpoint.nxtrace.org 上海联通
ipv4.sha-9808.endpoint.nxtrace.org 上海移动
ipv4.can-4134.endpoint.nxtrace.org 广州电信
ipv4.can-4837.endpoint.nxtrace.org 广州联通
ipv4.can-9808.endpoint.nxtrace.org 广州移动
EOF
            ;;
        6)
            cat >"$out" <<'EOF'
ipv6.pek-4134.endpoint.nxtrace.org 北京电信
ipv6.pek-4837.endpoint.nxtrace.org 北京联通
ipv6.pek-9808.endpoint.nxtrace.org 北京移动
ipv6.sha-4134.endpoint.nxtrace.org 上海电信
ipv6.sha-4837.endpoint.nxtrace.org 上海联通
ipv6.sha-9808.endpoint.nxtrace.org 上海移动
ipv6.can-4134.endpoint.nxtrace.org 广州电信
ipv6.can-4837.endpoint.nxtrace.org 广州联通
ipv6.can-9808.endpoint.nxtrace.org 广州移动
EOF
            ;;
        *) return 1 ;;
    esac
}

server_test_run_nexttrace_family() {
    local bin="$1" family="$2" targets title
    targets=$(mktemp /tmp/ss2022-nexttrace-targets.XXXXXX) || return 1
    server_test_write_return_targets "$family" "$targets" || {
        rm -f "$targets"
        return 1
    }

    [[ "$family" == "6" ]] && title="IPv6" || title="IPv4"
    echo ""
    echo -e "${CYAN}════════ ${title} 三网逐跳回程 ════════${PLAIN}"
    echo -e "${YELLOW}目标: 北京 / 上海 / 广州 × 电信 / 联通 / 移动；TCP 80；每一跳显示 IP / ASN / 地区 / 延迟。${PLAIN}"
    echo ""

    "$bin" --traceroute --file "$targets"         --tcp --port 80         --queries 1 --max-hops 30 --timeout 2000         --language cn --no-color -M || true

    rm -f "$targets"
}

test_return_route() {
    local asset tmp family
    clear
    show_external_test_source "IPv4 / IPv6 三网逐跳回程" "nxtrace/NTrace-core"
    echo -e "${YELLOW}本项显示完整 traceroute，每个目标会逐跳列出经过的 IP、ASN、地区与延迟。${PLAIN}"
    echo -e "${CYAN}检测目标: 北京 / 上海 / 广州 × 电信 / 联通 / 移动，共 9 条/地址族。${PLAIN}"

    server_test_select_ip_mode || return
    family=$(server_test_detect_family_mode)

    asset=$(server_test_nexttrace_asset) || {
        echo -e "${RED}[错误] 当前 CPU 架构暂无 NextTrace 测试资产。${PLAIN}"
        pause
        return
    }

    tmp=$(mktemp /tmp/ss2022-nexttrace.XXXXXX) || { pause; return; }
    if ! server_test_download_release_asset "nxtrace/NTrace-core" "latest" "$asset" "$tmp"; then
        rm -f "$tmp"
        pause
        return
    fi

    case "$SERVER_TEST_IP_MODE:$family" in
        4:both|4:ipv4)
            server_test_run_nexttrace_family "$tmp" 4
            ;;
        4:*)
            echo -e "${YELLOW}当前 VPS 未检测到可用公网 IPv4。${PLAIN}"
            ;;
        6:both|6:ipv6)
            server_test_run_nexttrace_family "$tmp" 6
            ;;
        6:*)
            echo -e "${YELLOW}当前 VPS 未检测到可用公网 IPv6。${PLAIN}"
            ;;
        0:both)
            server_test_run_nexttrace_family "$tmp" 4
            server_test_run_nexttrace_family "$tmp" 6
            ;;
        0:ipv4)
            server_test_run_nexttrace_family "$tmp" 4
            ;;
        0:ipv6)
            server_test_run_nexttrace_family "$tmp" 6
            ;;
        *)
            echo -e "${RED}[错误] 未检测到可用公网 IPv4 / IPv6。${PLAIN}"
            ;;
    esac

    rm -f "$tmp"
    echo ""
    pause
}

server_test_run_unlocktests() {
    local selection="$1" label="$2" mode="${3:-0}" selector="${4:-f}" asset tmp
    asset=$(server_test_arch_asset "ut") || {
        echo -e "${RED}[错误] 当前 CPU 架构暂无 UnlockTests 测试资产。${PLAIN}"
        return 1
    }
    tmp=$(mktemp /tmp/ss2022-unlocktests.XXXXXX) || return 1
    if ! server_test_download_release_asset "oneclickvirt/UnlockTests" "output" "$asset" "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    echo -e "${CYAN}${label}${PLAIN}"
    case "$selector" in
        region) "$tmp" -L zh -m "$mode" -region "$selection" -b=false -cache || true ;;
        test) "$tmp" -L zh -m "$mode" -test "$selection" -b=false -cache || true ;;
        *) "$tmp" -L zh -m "$mode" -f "$selection" -b=false -cache || true ;;
    esac
    rm -f "$tmp"
}
server_test_select_ip_mode() {
    local c
    SERVER_TEST_IP_MODE="0"
    while true; do
        echo ""
        echo "请选择测试地址族："
        echo "  1. IPv4 + IPv6（按 VPS 实际可用性）"
        echo "  2. 仅 IPv4"
        echo "  3. 仅 IPv6"
        echo "  0. 返回"
        read -rp "请选择 [0-3，默认 1]: " c
        c=${c:-1}
        case "$c" in
            1) SERVER_TEST_IP_MODE="0"; return 0 ;;
            2) SERVER_TEST_IP_MODE="4"; return 0 ;;
            3) SERVER_TEST_IP_MODE="6"; return 0 ;;
            0) return 1 ;;
            *) echo -e "${RED}输入无效。${PLAIN}" ;;
        esac
    done
}

server_test_region_map_local_choice() {
    case "$1" in
        2) echo "TW_UnlockTest" ;;
        3) echo "HK_UnlockTest" ;;
        4) echo "JP_UnlockTest" ;;
        5) echo "KR_UnlockTest" ;;
        6) echo "NA_UnlockTest" ;;
        7) echo "SA_UnlockTest" ;;
        8) echo "EU_UnlockTest" ;;
        9) echo "AF_UnlockTest" ;;
        10) echo "SEA_UnlockTest" ;;
        11) echo "OA_UnlockTest" ;;
        12) echo "Sport_UnlockTest" ;;
        *) return 1 ;;
    esac
}

server_test_select_streaming_region() {
    local c raw token mapped result="" label=""
    SERVER_TEST_REGION_SELECTION=""
    SERVER_TEST_REGION_LABEL="通用流媒体"
    while true; do
        echo ""
        echo "请选择流媒体 / 区域检测范围："
        echo "  1. 通用流媒体（Netflix / YouTube Premium / Disney+ / Prime Video / Google 等）"
        echo "  2. 台湾"
        echo "  3. 香港"
        echo "  4. 日本"
        echo "  5. 韩国"
        echo "  6. 北美"
        echo "  7. 南美"
        echo "  8. 欧洲"
        echo "  9. 非洲"
        echo " 10. 东南亚"
        echo " 11. 大洋洲"
        echo " 12. 体育平台"
        echo " 13. 全部流媒体平台（不含 AI）"
        echo " 14. 自定义多地区组合"
        echo "  0. 返回"
        read -rp "请选择 [0-14，默认 1]: " c
        c=${c:-1}
        case "$c" in
            1) SERVER_TEST_REGION_SELECTION=""; SERVER_TEST_REGION_LABEL="通用流媒体"; return 0 ;;
            2) SERVER_TEST_REGION_SELECTION="TW_UnlockTest"; SERVER_TEST_REGION_LABEL="台湾平台"; return 0 ;;
            3) SERVER_TEST_REGION_SELECTION="HK_UnlockTest"; SERVER_TEST_REGION_LABEL="香港平台"; return 0 ;;
            4) SERVER_TEST_REGION_SELECTION="JP_UnlockTest"; SERVER_TEST_REGION_LABEL="日本平台"; return 0 ;;
            5) SERVER_TEST_REGION_SELECTION="KR_UnlockTest"; SERVER_TEST_REGION_LABEL="韩国平台"; return 0 ;;
            6) SERVER_TEST_REGION_SELECTION="NA_UnlockTest"; SERVER_TEST_REGION_LABEL="北美平台"; return 0 ;;
            7) SERVER_TEST_REGION_SELECTION="SA_UnlockTest"; SERVER_TEST_REGION_LABEL="南美平台"; return 0 ;;
            8) SERVER_TEST_REGION_SELECTION="EU_UnlockTest"; SERVER_TEST_REGION_LABEL="欧洲平台"; return 0 ;;
            9) SERVER_TEST_REGION_SELECTION="AF_UnlockTest"; SERVER_TEST_REGION_LABEL="非洲平台"; return 0 ;;
            10) SERVER_TEST_REGION_SELECTION="SEA_UnlockTest"; SERVER_TEST_REGION_LABEL="东南亚平台"; return 0 ;;
            11) SERVER_TEST_REGION_SELECTION="OA_UnlockTest"; SERVER_TEST_REGION_LABEL="大洋洲平台"; return 0 ;;
            12) SERVER_TEST_REGION_SELECTION="Sport_UnlockTest"; SERVER_TEST_REGION_LABEL="体育平台"; return 0 ;;
            13)
                SERVER_TEST_REGION_SELECTION="TW_UnlockTest,HK_UnlockTest,JP_UnlockTest,KR_UnlockTest,NA_UnlockTest,SA_UnlockTest,EU_UnlockTest,AF_UnlockTest,SEA_UnlockTest,OA_UnlockTest,Sport_UnlockTest"
                SERVER_TEST_REGION_LABEL="全部地区平台"
                return 0
                ;;
            14)
                echo ""
                echo "输入上面地区编号，可选多个，以空格分隔。"
                echo "示例：3 4 10 = 香港 + 日本 + 东南亚"
                echo "可组合 2-12；通用流媒体固定只检测一次。"
                read -rp "地区编号: " raw
                result=""; label=""
                for token in $raw; do
                    [[ "$token" =~ ^([2-9]|1[0-2])$ ]] || {
                        echo -e "${RED}[错误] 无效地区编号: ${token}${PLAIN}"; result=""; break
                    }
                    mapped=$(server_test_region_map_local_choice "$token") || { result=""; break; }
                    if [[ ",${result}," != *",${mapped},"* ]]; then
                        result="${result:+${result},}${mapped}"
                        case "$token" in
                            2) label="${label:+${label} + }台湾" ;;
                            3) label="${label:+${label} + }香港" ;;
                            4) label="${label:+${label} + }日本" ;;
                            5) label="${label:+${label} + }韩国" ;;
                            6) label="${label:+${label} + }北美" ;;
                            7) label="${label:+${label} + }南美" ;;
                            8) label="${label:+${label} + }欧洲" ;;
                            9) label="${label:+${label} + }非洲" ;;
                            10) label="${label:+${label} + }东南亚" ;;
                            11) label="${label:+${label} + }大洋洲" ;;
                            12) label="${label:+${label} + }体育" ;;
                        esac
                    fi
                done
                [[ -n "$result" ]] || { echo -e "${RED}[错误] 未选择有效地区。${PLAIN}"; continue; }
                SERVER_TEST_REGION_SELECTION="$result"
                SERVER_TEST_REGION_LABEL="$label"
                return 0
                ;;
            0) return 1 ;;
            *) echo -e "${RED}输入无效。${PLAIN}" ;;
        esac
    done
}

server_test_show_exit_info_for_mode() {
    local mode="${1:-0}" family
    family=$(server_test_detect_family_mode)
    case "$mode" in
        4)
            case "$family" in
                both|ipv4)
                    echo "===========[ IPV4 流媒体出口 ]============"
                    server_test_exit_info "ipv4"
                    ;;
                *) echo -e "${YELLOW}当前 VPS 未检测到可用公网 IPv4。${PLAIN}" ;;
            esac
            ;;
        6)
            case "$family" in
                both|ipv6)
                    echo "===========[ IPV6 流媒体出口 ]============"
                    server_test_exit_info "ipv6"
                    ;;
                *) echo -e "${YELLOW}当前 VPS 未检测到可用公网 IPv6。${PLAIN}" ;;
            esac
            ;;
        *)
            case "$family" in
                both)
                    echo "===========[ IPV4 流媒体出口 ]============"
                    server_test_exit_info "ipv4"
                    echo ""
                    echo "===========[ IPV6 流媒体出口 ]============"
                    server_test_exit_info "ipv6"
                    ;;
                ipv4)
                    echo "===========[ IPV4 流媒体出口 ]============"
                    server_test_exit_info "ipv4"
                    ;;
                ipv6)
                    echo "===========[ IPV6 流媒体出口 ]============"
                    server_test_exit_info "ipv6"
                    ;;
                *) echo -e "${RED}[错误] 未检测到可用公网 IPv4 / IPv6。${PLAIN}" ;;
            esac
            ;;
    esac
}

server_test_download_rrc_source() {
    local out="$1"
    local commit="ab6829eb07c4c592c1f8f3dac736d675667d1a08"
    local blob="9cd4e7fd81f49acfa4336ee48322114f8d88a6ad"
    local raw="https://raw.githubusercontent.com/1-stream/RegionRestrictionCheck/${commit}/check.sh"
    local source size actual ok=0

    ensure_test_dependency curl curl || return 1
    command -v sha1sum >/dev/null 2>&1 || ensure_test_dependency sha1sum coreutils || return 1

    for source in "$raw" "https://ghproxy.net/$raw" "https://gh-proxy.com/$raw"; do
        rm -f "$out"
        echo -e "${YELLOW}>> 下载并校验 RegionRestrictionCheck...${PLAIN}"
        if ! curl -fL --retry 2 --retry-delay 1 --connect-timeout 10 --max-time 90 "$source" -o "$out"; then
            continue
        fi
        size=$(wc -c <"$out" | tr -d '[:space:]')
        actual=$(
            {
                printf 'blob %s\0' "$size"
                cat "$out"
            } | sha1sum | awk '{print $1}'
        )
        if [[ "${actual,,}" == "${blob,,}" ]]; then
            ok=1
            break
        fi
        echo -e "${RED}[警告] Git blob 校验失败，拒绝执行当前下载结果。${PLAIN}"
    done

    [[ $ok -eq 1 ]] || {
        rm -f "$out"
        echo -e "${RED}[错误] RegionRestrictionCheck 下载失败或来源完整性校验失败。${PLAIN}"
        return 1
    }
    chmod 700 "$out"
    return 0
}

server_test_run_region_restriction_check() {
    local selection="$1" mode="${2:-0}"
    local source runner family run_mode
    source=$(mktemp /tmp/ss2022-rrc-source.sh.XXXXXX) || return 1
    runner=$(mktemp /tmp/ss2022-rrc-runner.sh.XXXXXX) || { rm -f "$source"; return 1; }

    ensure_test_dependency jq jq || { rm -f "$source" "$runner"; return 1; }
    ensure_test_dependency python3 python3 || { rm -f "$source" "$runner"; return 1; }
    ensure_test_dependency grep grep || { rm -f "$source" "$runner"; return 1; }
    ensure_test_dependency openssl openssl || { rm -f "$source" "$runner"; return 1; }

    if ! server_test_download_rrc_source "$source"; then
        rm -f "$source" "$runner"
        return 1
    fi

    if ! grep -q '^function ScriptTitle()' "$source" ||
       ! grep -q '^function Global_UnlockTest()' "$source"; then
        echo -e "${RED}[错误] 上游脚本结构发生变化，已停止执行以避免误调用。${PLAIN}"
        rm -f "$source" "$runner"
        return 1
    fi

    sed '/^function ScriptTitle()/,$d' "$source" >"$runner"
    cat >>"$runner" <<'RRC_RUNNER'

ss2022_rrc_run_family() {
    local fam="$1" fn
    echo ""
    echo "===========[ IPV$fam 通用流媒体 ]============"
    Global_UnlockTest "$fam"

    if [[ -n "$SS2022_RRC_REGIONS" ]]; then
        IFS=',' read -r -a ss2022_rrc_funcs <<<"$SS2022_RRC_REGIONS"
        for fn in "${ss2022_rrc_funcs[@]}"; do
            case "$fn" in
                TW_UnlockTest|HK_UnlockTest|JP_UnlockTest|KR_UnlockTest|NA_UnlockTest|SA_UnlockTest|EU_UnlockTest|AF_UnlockTest|SEA_UnlockTest|OA_UnlockTest|Sport_UnlockTest)
                    "$fn" "$fam"
                    ;;
            esac
        done
    fi
}

case "$SS2022_RRC_MODE" in
    4) ss2022_rrc_run_family 4 ;;
    6) ss2022_rrc_run_family 6 ;;
    *)
        ss2022_rrc_run_family 4
        ss2022_rrc_run_family 6
        ;;
esac
RRC_RUNNER
    chmod 700 "$runner"

    family=$(server_test_detect_family_mode)
    run_mode="$mode"
    case "$mode:$family" in
        4:both|4:ipv4) run_mode=4 ;;
        4:*) echo -e "${YELLOW}当前 VPS 未检测到可用公网 IPv4，跳过流媒体 IPv4 检测。${PLAIN}"; rm -f "$source" "$runner"; return 0 ;;
        6:both|6:ipv6) run_mode=6 ;;
        6:*) echo -e "${YELLOW}当前 VPS 未检测到可用公网 IPv6，跳过流媒体 IPv6 检测。${PLAIN}"; rm -f "$source" "$runner"; return 0 ;;
        0:both) run_mode=0 ;;
        0:ipv4) run_mode=4 ;;
        0:ipv6) run_mode=6 ;;
        0:*) echo -e "${RED}[错误] 未检测到可用公网 IPv4 / IPv6。${PLAIN}"; rm -f "$source" "$runner"; return 1 ;;
    esac

    SS2022_RRC_REGIONS="$selection" SS2022_RRC_MODE="$run_mode" bash "$runner" || true
    rm -f "$source" "$runner"
    return 0
}

test_streaming_unlock() {
    clear
    show_external_test_source "流媒体 / 区域解锁测试" "1-stream/RegionRestrictionCheck"
    echo -e "${YELLOW}通用流媒体固定检测；地区平台按选择追加。AI 平台不会在本项执行。${PLAIN}"
    echo -e "${CYAN}通用项目包含 Netflix / YouTube Premium / Disney+ / Prime Video / Spotify / Google 等。${PLAIN}"
    server_test_select_streaming_region || return
    server_test_select_ip_mode || return
    echo ""
    echo -e "${CYAN}检测范围: 通用流媒体${SERVER_TEST_REGION_SELECTION:+ + ${SERVER_TEST_REGION_LABEL}}${PLAIN}"
    case "$SERVER_TEST_IP_MODE" in
        4) echo -e "${CYAN}地址族: 仅 IPv4${PLAIN}" ;;
        6) echo -e "${CYAN}地址族: 仅 IPv6${PLAIN}" ;;
        *) echo -e "${CYAN}地址族: IPv4 + IPv6${PLAIN}" ;;
    esac
    echo ""
    server_test_show_exit_info_for_mode "$SERVER_TEST_IP_MODE"
    echo ""
    server_test_run_region_restriction_check "$SERVER_TEST_REGION_SELECTION" "$SERVER_TEST_IP_MODE" || true
    echo ""
    pause
}

test_ai_unlock() {
    clear
    show_external_test_source "AI 工具测试" "oneclickvirt/UnlockTests"
    echo -e "${CYAN}检测模式: AI-only（ChatGPT / Gemini / Claude / Copilot / Grok / Perplexity / Poe 等）${PLAIN}"
    echo -e "${YELLOW}结果区分 YES / NO / Restricted / Banned / TIMEOUT / DNS失败等状态。${PLAIN}"
    server_test_select_ip_mode || return
    echo ""
    case "$SERVER_TEST_IP_MODE" in
        4) echo -e "${CYAN}地址族: 仅 IPv4${PLAIN}" ;;
        6) echo -e "${CYAN}地址族: 仅 IPv6${PLAIN}" ;;
        *) echo -e "${CYAN}地址族: IPv4 + IPv6${PLAIN}" ;;
    esac
    echo ""
    server_test_run_unlocktests "21" "AI 平台检测" "$SERVER_TEST_IP_MODE" "region" || true
    echo ""
    pause
}

server_test_communication_probe() {
    local family="$1" name="$2" url="$3" family_flag errfile http_code rc status
    [[ "$family" == "ipv6" ]] && family_flag="-6" || family_flag="-4"
    errfile=$(mktemp /tmp/ss2022-comm.XXXXXX) || return 1
    http_code=$(curl "$family_flag" -sS -o /dev/null -w '%{http_code}' \
        --connect-timeout 6 --max-time 12 "$url" 2>"$errfile")
    rc=$?
    rm -f "$errfile"
    case "$rc" in
        0) status="YES${http_code:+ (HTTP ${http_code})}" ;;
        6) status="N/A (DNS Resolve Failed)" ;;
        7) status="NO (Connect Failed)" ;;
        28) status="TIMEOUT" ;;
        35|60) status="NO (TLS Failed)" ;;
        *) status="NO (curl ${rc})" ;;
    esac
    printf " %-25s %s\n" "$name" "$status"
}

server_test_exit_info() {
    local family="$1" family_flag ip trace country
    [[ "$family" == "ipv6" ]] && family_flag="-6" || family_flag="-4"

    if [[ "$family" == "ipv6" ]]; then
        ip=$(get_public_ipv6 2>/dev/null || true)
    else
        ip=$(get_public_ipv4 2>/dev/null || true)
    fi

    trace=$(curl "$family_flag" -fsS --connect-timeout 5 --max-time 8 \
        "https://www.cloudflare.com/cdn-cgi/trace" 2>/dev/null || true)
    country=$(awk -F= '$1=="loc" {print $2; exit}' <<<"$trace")
    [[ "$country" =~ ^[A-Z]{2}$ ]] || country="未知"

    printf " %-25s %s\n" "出口 IP" "${ip:-未知}"
    printf " %-25s %s\n" "出口地区" "$country"
}

server_test_run_communication_family() {
    local family="$1" title
    [[ "$family" == "ipv6" ]] && title="IPV6" || title="IPV4"
    echo "===========[ ${title} 通信软件 ]============"
    server_test_exit_info "$family"
    server_test_communication_probe "$family" "Telegram" "https://web.telegram.org/"
    server_test_communication_probe "$family" "WhatsApp" "https://web.whatsapp.com/"
    server_test_communication_probe "$family" "Signal" "https://signal.org/"
    server_test_communication_probe "$family" "Discord" "https://discord.com/api/v10/gateway"
}

test_communication_access() {
    local family
    clear
    echo -e "${CYAN}════════════════════ 通信软件网络可达性测试 ════════════════════${PLAIN}"
    echo -e "${YELLOW}检测 DNS / TCP / TLS / HTTPS 可达性，不登录账号，也不代表消息发送功能。${PLAIN}"
    server_test_select_ip_mode || return
    family=$(server_test_detect_family_mode)
    echo ""
    case "$SERVER_TEST_IP_MODE" in
        4)
            case "$family" in
                both|ipv4) server_test_run_communication_family "ipv4" ;;
                *) echo -e "${YELLOW}当前 VPS 未检测到可用公网 IPv4。${PLAIN}" ;;
            esac
            ;;
        6)
            case "$family" in
                both|ipv6) server_test_run_communication_family "ipv6" ;;
                *) echo -e "${YELLOW}当前 VPS 未检测到可用公网 IPv6。${PLAIN}" ;;
            esac
            ;;
        *)
            case "$family" in
                both)
                    server_test_run_communication_family "ipv4"
                    echo ""
                    server_test_run_communication_family "ipv6"
                    ;;
                ipv4) server_test_run_communication_family "ipv4" ;;
                ipv6) server_test_run_communication_family "ipv6" ;;
                *) echo -e "${RED}[错误] 未检测到可用公网 IPv4 / IPv6。${PLAIN}" ;;
            esac
            ;;
    esac
    echo ""
    pause
}

test_platform_media_ai_communication_unlock() {
    local family
    clear
    echo -e "${CYAN}════════════ 平台流媒体AI通信软件解锁测试 ════════════${PLAIN}"
    echo -e "${YELLOW}一次选择地址族后，依次执行流媒体、AI、通信软件检测。${PLAIN}"
    echo -e "${YELLOW}通信软件部分检测网络可达性，不登录账号，也不代表消息发送功能。${PLAIN}"

    server_test_select_streaming_region || return
    server_test_select_ip_mode || return
    family=$(server_test_detect_family_mode)

    echo ""
    echo -e "${CYAN}════════════ 1/3 流媒体解锁 ════════════${PLAIN}"
    show_external_test_source "流媒体 / 区域解锁测试" "1-stream/RegionRestrictionCheck"
    echo -e "${CYAN}检测范围: 通用流媒体${SERVER_TEST_REGION_SELECTION:+ + ${SERVER_TEST_REGION_LABEL}}${PLAIN}"
    case "$SERVER_TEST_IP_MODE" in
        4) echo -e "${CYAN}地址族: 仅 IPv4${PLAIN}" ;;
        6) echo -e "${CYAN}地址族: 仅 IPv6${PLAIN}" ;;
        *) echo -e "${CYAN}地址族: IPv4 + IPv6${PLAIN}" ;;
    esac
    echo ""
    server_test_show_exit_info_for_mode "$SERVER_TEST_IP_MODE"
    echo ""
    server_test_run_region_restriction_check "$SERVER_TEST_REGION_SELECTION" "$SERVER_TEST_IP_MODE" || true

    echo ""
    echo -e "${CYAN}════════════ 2/3 AI 工具解锁 ════════════${PLAIN}"
    show_external_test_source "AI 工具测试" "oneclickvirt/UnlockTests"
    server_test_run_unlocktests "21" "AI 平台检测" "$SERVER_TEST_IP_MODE" "region" || true

    echo ""
    echo -e "${CYAN}════════════ 3/3 通信软件解锁 ════════════${PLAIN}"
    echo -e "${YELLOW}此处“解锁”表示网络可达性检测，不代表账号区服或消息发送能力。${PLAIN}"
    case "$SERVER_TEST_IP_MODE" in
        4)
            case "$family" in
                both|ipv4) server_test_run_communication_family "ipv4" ;;
                *) echo -e "${YELLOW}当前 VPS 未检测到可用公网 IPv4。${PLAIN}" ;;
            esac
            ;;
        6)
            case "$family" in
                both|ipv6) server_test_run_communication_family "ipv6" ;;
                *) echo -e "${YELLOW}当前 VPS 未检测到可用公网 IPv6。${PLAIN}" ;;
            esac
            ;;
        *)
            case "$family" in
                both)
                    server_test_run_communication_family "ipv4"
                    echo ""
                    server_test_run_communication_family "ipv6"
                    ;;
                ipv4) server_test_run_communication_family "ipv4" ;;
                ipv6) server_test_run_communication_family "ipv6" ;;
                *) echo -e "${RED}[错误] 未检测到可用公网 IPv4 / IPv6。${PLAIN}" ;;
            esac
            ;;
    esac

    echo ""
    pause
}

# Google probes deliberately use fresh, unforced requests. A locale request is
# never reused as evidence that Google's IP geolocation database has changed.
google_test_dependencies() {
    ensure_test_dependency curl curl && ensure_test_dependency python3 python3
}

google_fetch() {
    local family="$1" url="$2" body="$3" meta
    shift 3
    GOOGLE_CURL_RC=0
    meta=$(curl -q "-$family" --noproxy '*' --proto '=https' --proto-redir '=https' \
        -sS -L --max-redirs 3 --connect-timeout 5 --max-time 15 \
        --max-filesize 2097152 --compressed \
        -A 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131.0.0.0 Safari/537.36' \
        -H 'Accept-Language: en-US,en;q=0.9' -o "$body" \
        -w $'%{http_code}\t%{url_effective}' "$@" "$url" 2>/dev/null) || GOOGLE_CURL_RC=$?
    GOOGLE_HTTP_CODE=${meta%%$'\t'*}
    GOOGLE_HTTP_URL=${meta#*$'\t'}
}

google_parse_response() {
    python3 - "$@" <<'PY_GOOGLE'
import html, json, re, sys
from html.parser import HTMLParser
from urllib.parse import urlparse

kind, path, code, url, rc = sys.argv[1:]
if rc != '0':
    print('UNKNOWN\tcurl ' + rc + '（DNS/连接/TLS/超时或响应过大）')
    sys.exit()
if code != '200':
    print('UNKNOWN\tHTTP ' + code + '（未取得有效页面）')
    sys.exit()
body = open(path, encoding='utf-8', errors='replace').read()
host, route = urlparse(url).hostname or '', urlparse(url).path
expected = {'search': ('www.google.com', 'google.com'),
            'youtube': ('www.youtube.com', 'youtube.com'),
            'location': ('gemini.google.com',)}.get(kind, ())
if host.startswith('consent.') or '/sorry' in route or re.search(
        r'unusual traffic|g-recaptcha|id=["\x27]captcha|before you continue to (?:google|youtube)', body, re.I):
    print('UNKNOWN\t验证码/同意页面，无法判断地区')
    sys.exit()
if host not in expected:
    print('UNKNOWN\t跳转到其他站点，不能据此判定送中')
    sys.exit()
names = {
    'Hong Kong': 'HK', 'Macao': 'MO', 'Macau': 'MO', 'Taiwan': 'TW',
    'United States': 'US', 'United Kingdom': 'GB', 'South Korea': 'KR',
    'New Zealand': 'NZ', 'South Africa': 'ZA', 'United Arab Emirates': 'AE',
    'China': 'CN', 'Japan': 'JP', 'Singapore': 'SG', 'Germany': 'DE',
    'France': 'FR', 'Canada': 'CA', 'Australia': 'AU', 'Netherlands': 'NL',
    'Sweden': 'SE', 'Switzerland': 'CH', 'Finland': 'FI', 'Norway': 'NO',
    'Denmark': 'DK', 'Ireland': 'IE', 'Italy': 'IT', 'Spain': 'ES',
    'Poland': 'PL', 'Austria': 'AT', 'Belgium': 'BE', 'Portugal': 'PT',
    'India': 'IN', 'Indonesia': 'ID', 'Malaysia': 'MY', 'Thailand': 'TH',
    'Vietnam': 'VN', 'Philippines': 'PH', 'Brazil': 'BR', 'Mexico': 'MX',
    'Argentina': 'AR', 'Chile': 'CL', 'Turkey': 'TR', 'Türkiye': 'TR',
    'Israel': 'IL', 'Russia': 'RU', 'Ukraine': 'UA', 'Romania': 'RO',
    'Czechia': 'CZ', 'Iceland': 'IS', 'Luxembourg': 'LU', 'Saudi Arabia': 'SA',
}

def country_code(location):
    # A bare ISO code is unambiguous; a city suffix such as CA may be a
    # subdivision and is not assumed to mean Canada.
    if location.strip().upper() in set(names.values()):
        return location.strip().upper()
    found = {cc for name, cc in names.items()
             if re.search(r'\b' + re.escape(name) + r'\b', location, re.I)}
    if found.intersection(('HK', 'MO', 'TW')):
        found.discard('CN')
    return next(iter(found)) if len(found) == 1 else 'UNKNOWN'

if kind == 'youtube':
    countries = set()
    for match in re.finditer(r'"INNERTUBE_CONTEXT"\s*:\s*', body):
        try:
            obj, _ = json.JSONDecoder().raw_decode(body[match.end():])
            value = obj.get('client', {}).get('gl', '')
            if re.fullmatch('[A-Z]{2}', value):
                countries.add(value)
        except (ValueError, AttributeError, TypeError):
            pass
    countries.update(re.findall(r'"INNERTUBE_CONTEXT_GL"\s*:\s*"([A-Z]{2})"', body))
    if len(countries) == 1:
        print(next(iter(countries)) + '\tYouTube 客户端地区（辅助信号）')
    else:
        print('UNKNOWN\tYouTube 地区字段缺失或冲突')
    sys.exit()

if kind == 'location':
    # Public batchexecute framing: anti-XSSI prefix, byte counts, JSON batches.
    # Inspect only the named RPC frame, never arbitrary text or other RPC data.
    frames = []
    def collect(value):
        if not isinstance(value, list):
            return
        if len(value) >= 3 and value[0] == 'wrb.fr':
            if value[1] == 'K4WWud':
                frames.append(value)
            return
        for item in value:
            collect(item)
    consumed = 0
    for match in re.finditer(r'(?m)^\s*(?=\[)', body):
        if match.start() < consumed:
            continue
        try:
            value, end = json.JSONDecoder().raw_decode(body[match.end():])
            consumed = match.end() + end
            collect(value)
        except (ValueError, RecursionError):
            pass
    try:
        if len(frames) != 1 or not isinstance(frames[0][2], str):
            raise ValueError()
        frame = frames[0]
        if len(frame) > 5 and frame[5] is not None:
            if not isinstance(frame[5], list) or any(type(v) is not int or v != 0 for v in frame[5]):
                raise ValueError()
        payload = json.loads(frame[2])
        row = payload[0]
        if not isinstance(row, list) or len(row) < 2 or row[1] != 'SWML_DESCRIPTION_FROM_YOUR_INTERNET_ADDRESS':
            raise ValueError()
        region = row[0]
        if not isinstance(region, str) or not 0 < len(region) <= 160 or not all(c.isprintable() for c in region):
            raise ValueError()
        cc = country_code(region)
        if cc == 'UNKNOWN':
            raise ValueError()
        print(cc + '\tGoogle 服务 IP 定位（Gemini）：' + region)
    except (ValueError, TypeError, IndexError, KeyError, RecursionError):
        print('UNKNOWN\t服务接口未提供唯一、可确认的互联网地址定位')
    sys.exit()

class Footer(HTMLParser):
    def __init__(self):
        super().__init__()
        self.stack, self.chunks, self.hidden = [], [], 0
    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        active = any(self.stack) or attrs.get('id', '') in ('fbar', 'footer', 'footcnt', 'fsl', 'swml', 'Wprf1b') or attrs.get('role') == 'contentinfo' or tag == 'footer'
        if tag not in ('br', 'hr', 'img', 'input', 'meta', 'link', 'source', 'wbr', 'area', 'base', 'embed', 'param', 'track', 'col'):
            self.stack.append(active)
        if tag in ('script', 'style'):
            self.hidden += 1
    def handle_endtag(self, tag):
        if tag in ('script', 'style'):
            self.hidden = max(0, self.hidden - 1)
        if self.stack:
            self.stack.pop()
    def handle_data(self, data):
        if any(self.stack) and not self.hidden:
            self.chunks.append(data)

parser = Footer()
parser.feed(body)
text = re.sub(r'\s+', ' ', html.unescape(' '.join(parser.chunks))).strip()
text = ''.join(c for c in text if c.isprintable())
# Only the Search footer, explicitly attributed to the IP, is primary evidence.
ip_basis = re.search(r'(?:from your (?:internet|IP) address|based on your IP address)', text, re.I)
if not ip_basis:
    if re.search(r'enablejs|please enable javascript|javascript (?:is )?disabled', body, re.I):
        print('UNKNOWN\t搜索页依赖 JavaScript，未取得 IP 定位底栏')
    else:
        print('UNKNOWN\t搜索页未提供可确认的 IP 定位底栏')
    sys.exit()
# Limit to the location part, excluding footer links and result snippets.
location = text[:ip_basis.start()].strip().rstrip(' -·—')

cc = country_code(location)
if cc != 'UNKNOWN':
    print(cc + '\tGoogle 搜索 IP 定位：' + location[:180])
else:
    print('UNKNOWN\tIP 定位底栏无法映射国家/地区：' + location[:180])
PY_GOOGLE
}

google_probe_family() (
    local family="$1" tmp search_result yt_result geo_result search_cc yt_cc geo_cc
    tmp=$(mktemp -d /tmp/ss2022-google.XXXXXX) || return 1
    trap 'rm -rf "$tmp"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    echo "========== Google / IPv${family} =========="
    google_fetch "$family" 'https://www.cloudflare.com/cdn-cgi/trace' "$tmp/trace"
    if [[ "$GOOGLE_CURL_RC" == 0 && "$GOOGLE_HTTP_CODE" == 200 ]]; then
        awk -F= '$1=="ip" && $2 ~ /^[0-9a-fA-F:.]+$/ {print "当前出口 IP: " $2} $1=="loc" && $2 ~ /^[A-Z][A-Z]$/ {print "出口地理库地区: " $2 "（非 Google）"}' "$tmp/trace"
    else
        echo "当前出口信息未取得，继续独立检测 Google。"
    fi
    google_fetch "$family" 'https://www.google.com/search?q=weather&hl=en&pws=0' "$tmp/search"
    search_result=$(google_parse_response search "$tmp/search" "$GOOGLE_HTTP_CODE" "$GOOGLE_HTTP_URL" "$GOOGLE_CURL_RC") || return 1
    search_cc=${search_result%%$'\t'*}
    geo_cc=UNKNOWN
    geo_result=$'UNKNOWN\t搜索底栏已有结果，未追加请求'
    if [[ "$search_cc" == UNKNOWN ]]; then
        echo "搜索底栏未确认，正在补测 Google 服务 IP 定位..."
        # Read-only, anonymous location RPC. No target country, coordinates,
        # account cookie, or location-update request is supplied.
        google_fetch "$family" 'https://gemini.google.com/_/BardChatUi/data/batchexecute?rpcids=K4WWud&hl=en&rt=c&source-path=%2Fapp' "$tmp/location" \
            --data-urlencode 'f.req=[[["K4WWud","[[0],[\"en-US\"]]",null,"generic"]]]'
        geo_result=$(google_parse_response location "$tmp/location" "$GOOGLE_HTTP_CODE" "$GOOGLE_HTTP_URL" "$GOOGLE_CURL_RC") || return 1
        geo_cc=${geo_result%%$'\t'*}
    fi
    google_fetch "$family" 'https://www.youtube.com/premium?hl=en' "$tmp/youtube"
    yt_result=$(google_parse_response youtube "$tmp/youtube" "$GOOGLE_HTTP_CODE" "$GOOGLE_HTTP_URL" "$GOOGLE_CURL_RC") || return 1
    yt_cc=${yt_result%%$'\t'*}
    printf 'Google 搜索: %s\n' "$search_result"
    [[ "$search_cc" != UNKNOWN ]] || printf 'Google 服务: %s\n' "$geo_result"
    printf 'YouTube 辅助: %s\n' "$yt_result"
    if [[ "$search_cc" == CN ]]; then
        echo "结论：Google 搜索 IP 定位为中国大陆（送中）。"
    elif [[ "$search_cc" != UNKNOWN && "$yt_cc" != UNKNOWN && "$search_cc" != "$yt_cc" ]]; then
        echo "结论：Google 搜索与 YouTube 地区不一致，不能给出统一定位。"
    elif [[ "$search_cc" != UNKNOWN ]]; then
        echo "结论：本次 Google 搜索未发现送中（${search_cc}）；不代表 Gemini 或其他产品可用。"
    elif [[ "$geo_cc" != UNKNOWN && "$yt_cc" != UNKNOWN && "$geo_cc" != "$yt_cc" ]]; then
        echo "结论：服务地区不一致（Google 服务 ${geo_cc} / YouTube ${yt_cc}），搜索定位未确认。"
        [[ "$geo_cc" != CN && "$yt_cc" != CN ]] || echo "提示：存在中国大陆 CN 信号，疑似部分服务送中。"
    elif [[ "$geo_cc" == CN ]]; then
        echo "结论：发现送中信号——Google 服务将 IP 定位为中国大陆（搜索底栏未确认）。"
    elif [[ "$yt_cc" == CN ]]; then
        echo "结论：YouTube 出现 CN 信号；Google 搜索证据不足，疑似送中。"
    elif [[ "$geo_cc" != UNKNOWN ]]; then
        echo "结论：本次未发现送中信号；Google 服务 IP 地区为 ${geo_cc}（搜索定位未确认）。"
    elif [[ "$yt_cc" != UNKNOWN ]]; then
        echo "结论：部分结果——YouTube 地区为 ${yt_cc}，未见大陆信号；Google 搜索定位尚未确认。"
    else
        echo "结论：Google 搜索证据不足，无法判定是否送中。"
    fi
)

google_test_run() {
    google_test_dependencies || return 1
    server_test_select_ip_mode || return
    echo "检测系统当前出口；已绕过 curl 环境代理。全局 WARP/透明路由仍会影响出口。"
    [[ "$SERVER_TEST_IP_MODE" == 6 ]] || google_probe_family 4
    [[ "$SERVER_TEST_IP_MODE" == 4 ]] || google_probe_family 6
    pause
}

google_location_validate() {
    python3 - "$@" <<'PY_TARGET'
import math, re, sys
cc, lat, lon = sys.argv[1:]
codes = 'AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ CA CC CD CF CG CH CI CK CL CM CN CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ TC TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG UM US UY UZ VA VC VE VG VI VN VU WF WS YE YT ZA ZM ZW'.split()
try:
    valid = cc in codes and all(re.fullmatch(r'-?\d{1,3}(?:\.\d{1,8})?', v) for v in (lat, lon))
    valid = valid and math.isfinite(float(lat)) and math.isfinite(float(lon)) and -90 <= float(lat) <= 90 and -180 <= float(lon) <= 180
except ValueError:
    valid = False
sys.exit(0 if valid else 1)
PY_TARGET
}

google_location_round() (
    local family="$1" cc="$2" lat="$3" lon="$4" tmp url ok=0 failed=0
    google_location_validate "$cc" "$lat" "$lon" || return 1
    [[ "$family" == 4 || "$family" == 6 ]] || return 1
    tmp=$(mktemp -d /tmp/ss2022-google-location.XXXXXX) || return 1
    trap 'rm -rf "$tmp"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    echo "IPv${family} 目标地区 ${cc}，参考坐标 ${lat},${lon}"
    for url in \
        "https://www.google.com/search?q=local+weather&hl=en&gl=${cc,,}&pws=0" \
        "https://www.google.com/maps/search/?api=1&query=${lat}%2C${lon}&hl=en"; do
        google_fetch "$family" "$url" "$tmp/body"
        if [[ "$GOOGLE_CURL_RC" == 0 && "$GOOGLE_HTTP_CODE" == 200 && "$GOOGLE_HTTP_URL" == https://www.google.com/* ]] \
            && ! grep -Eiq 'unusual traffic|g-recaptcha|before you continue|/sorry/' "$tmp/body" \
            && [[ "$GOOGLE_HTTP_URL" != *'/sorry/'* ]]; then
            ok=$((ok + 1))
        else
            failed=$((failed + 1))
            printf '请求未完成：curl=%s HTTP=%s；停止本轮，避免重复触发风控。\n' "$GOOGLE_CURL_RC" "$GOOGLE_HTTP_CODE"
            break
        fi
    done
    echo "地区请求：完成 ${ok}/2，异常 ${failed}。HTTP 成功不代表 IP 定位已改变。"
    [[ $failed -eq 0 ]]
)

google_location_worker() (
    local cfg="${STATE_DIR}/google-location.json" tmp mode family cc lat lon result=0
    [[ -f "$cfg" ]] || return 1
    # Read structured data; never source a mutable configuration as shell code.
    tmp=$(python3 - "$cfg" <<'PY_CONFIG'
import json, sys
try:
    obj = json.load(open(sys.argv[1]))
    fields = [obj[k] for k in ('mode', 'family', 'cc', 'lat', 'lon')]
    if obj.get('owner') != 'vps-bootstrap-google-v1' or fields[0] not in ('macau', 'restore') or fields[1] not in ('4', '6', '0'):
        raise ValueError()
    if not all(isinstance(v, str) and not any(c.isspace() for c in v) for v in fields):
        raise ValueError()
    print('\t'.join(fields))
except (ValueError, KeyError, TypeError):
    sys.exit(1)
PY_CONFIG
    ) || return 1
    IFS=$'\t' read -r mode family cc lat lon <<<"$tmp"
    google_location_validate "$cc" "$lat" "$lon" || return 1
    tmp=$(mktemp "${STATE_DIR}/.google-location-last.XXXXXX") || return 1
    trap 'rm -f "$tmp"' EXIT
    {
        date -u '+执行时间：%Y-%m-%d %H:%M:%S UTC'
        echo "任务：${mode}，目标 ${cc}；本记录仅表示请求结果。"
        if [[ "$family" != 6 ]]; then
            google_location_round 4 "$cc" "$lat" "$lon" || result=1
        fi
        if [[ "$family" != 4 ]]; then
            google_location_round 6 "$cc" "$lat" "$lon" || result=1
        fi
    } >"$tmp" 2>&1
    chmod 600 "$tmp" && mv -f "$tmp" "${STATE_DIR}/google-location-last.txt" || return 1
    return "$result"
)

google_location_stop() {
    if [[ "${PLATFORM_INIT:-}" == systemd ]]; then
        if [[ -f "${GOOGLE_LOCATION_UNIT_DIR}/ss2022-google-location.timer" ]]; then
            systemctl disable --now ss2022-google-location.timer >/dev/null 2>&1 || return 1
            systemctl stop ss2022-google-location.service >/dev/null 2>&1 || return 1
        fi
    elif command -v crontab >/dev/null 2>&1; then
        local tmp
        tmp=$(mktemp /tmp/ss2022-google-cron.XXXXXX) || return 1
        crontab -l 2>/dev/null | sed '/# ss2022-google-location$/d' >"$tmp"
        crontab "$tmp"; local rc=$?
        rm -f "$tmp"
        [[ $rc -eq 0 ]] || return 1
    fi
    # Stop future schedules; a cron round already in progress finishes within 60s.
    rm -f "${STATE_DIR}/google-location.json"
}

google_location_remove() {
    # No task installed: do not touch cron or other service state on uninstall.
    [[ -f "${STATE_DIR}/google-location.json" || -f "${GOOGLE_LOCATION_WORKER}" ]] || return 0
    google_location_stop || { echo "[错误] Google 定时任务停止失败，保留文件以便重试。"; return 1; }
    rm -f "${GOOGLE_LOCATION_UNIT_DIR}/ss2022-google-location.service" "${GOOGLE_LOCATION_UNIT_DIR}/ss2022-google-location.timer"
    [[ "${PLATFORM_INIT:-}" != systemd ]] || systemctl daemon-reload
    rm -f "${GOOGLE_LOCATION_WORKER}" "${STATE_DIR}/google-location-last.txt"
}

google_location_enable() {
    local mode="$1" family="$2" cc="$3" lat="$4" lon="$5" tmp name
    google_location_validate "$cc" "$lat" "$lon" || return 1
    [[ "$mode" == macau || "$mode" == restore ]] || return 1
    [[ "$family" == 0 || "$family" == 4 || "$family" == 6 ]] || return 1
    if [[ "${PLATFORM_INIT:-}" != systemd ]]; then
        command -v crontab >/dev/null 2>&1 && rc-service crond status >/dev/null 2>&1 || {
            echo "[错误] 需要正在运行的 crond；未启用定时任务。"; return 1;
        }
    fi
    google_location_stop || return 1
    install -d -m 755 "$STATE_DIR" "$(dirname "$GOOGLE_LOCATION_WORKER")" "$GOOGLE_LOCATION_UNIT_DIR" || return 1
    tmp=$(mktemp /tmp/ss2022-google-worker.XXXXXX) || return 1
    {
        echo '#!/bin/bash'
        echo '# Managed by vps-bootstrap: Google location attempts only.'
        printf 'STATE_DIR=%q\n' "$STATE_DIR"
        for name in google_fetch google_location_validate google_location_round google_location_worker; do
            declare -f "$name"
        done
        echo 'google_location_worker'
    } >"$tmp"
    bash -n "$tmp" && install -m 700 "$tmp" "$GOOGLE_LOCATION_WORKER" || { rm -f "$tmp"; return 1; }
    rm -f "$tmp"
    tmp=$(mktemp "${STATE_DIR}/.google-location-config.XXXXXX") || return 1
    python3 - "$mode" "$family" "$cc" "$lat" "$lon" >"$tmp" <<'PY_SAVE'
import json, sys
print(json.dumps(dict(zip(('owner', 'mode', 'family', 'cc', 'lat', 'lon'),
                         ['vps-bootstrap-google-v1'] + sys.argv[1:]))))
PY_SAVE
    chmod 600 "$tmp" && mv -f "$tmp" "${STATE_DIR}/google-location.json" || return 1
    if [[ "${PLATFORM_INIT:-}" == systemd ]]; then
        cat >"${GOOGLE_LOCATION_UNIT_DIR}/ss2022-google-location.service" <<GOOGLE_SERVICE
[Unit]
Description=vps-bootstrap Google location attempt (experimental)
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/bin/bash ${GOOGLE_LOCATION_WORKER}
TimeoutStartSec=90
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ReadWritePaths=${STATE_DIR}
GOOGLE_SERVICE
        cat >"${GOOGLE_LOCATION_UNIT_DIR}/ss2022-google-location.timer" <<'GOOGLE_TIMER'
[Unit]
Description=vps-bootstrap Google location attempt every six hours
[Timer]
OnBootSec=10min
OnUnitActiveSec=6h
RandomizedDelaySec=15min
[Install]
WantedBy=timers.target
GOOGLE_TIMER
        if ! systemctl daemon-reload || ! systemctl enable --now ss2022-google-location.timer; then
            google_location_stop
            echo "[错误] 定时器启用失败。"; return 1
        fi
    else
        tmp=$(mktemp /tmp/ss2022-google-cron.XXXXXX) || return 1
        crontab -l 2>/dev/null >"$tmp" || true
        echo "17 */6 * * * /bin/bash ${GOOGLE_LOCATION_WORKER} >/dev/null 2>&1 # ss2022-google-location" >>"$tmp"
        crontab "$tmp"; local rc=$?
        rm -f "$tmp"
        [[ $rc -eq 0 ]] || { google_location_stop; return 1; }
    fi
    echo "已启用：每 6 小时尝试一次；澳门与拉回任务互相替换。"
}

google_location_suggest() (
    local family="$1" tmp
    tmp=$(mktemp -d /tmp/ss2022-google-geo.XXXXXX) || return 1
    trap 'rm -rf "$tmp"' EXIT
    google_fetch "$family" 'https://ipwho.is/' "$tmp/geo"
    [[ "$GOOGLE_CURL_RC" == 0 && "$GOOGLE_HTTP_CODE" == 200 ]] || return 1
    python3 - "$tmp/geo" <<'PY_GEO'
import json, sys
try:
    obj = json.load(open(sys.argv[1]))
    if obj.get('success') is not True:
        raise ValueError()
    print('\t'.join(str(obj[k]) for k in ('country_code', 'latitude', 'longitude')))
except (ValueError, KeyError, TypeError):
    sys.exit(1)
PY_GEO
)

google_location_menu() {
    local mode="$1" c cc lat lon suggestion family
    while true; do
        echo ""
        [[ "$mode" == macau ]] && echo "尝试主动定位澳门（实验性）" || echo "尝试拉回 VPS 所在地（实验性）"
        echo "  1. 手动执行一轮"
        echo "  2. 启用每 6 小时定时尝试"
        echo "  3. 查看当前任务与最近执行结果"
        echo "  4. 停止定位任务（澳门 / 拉回共用）"
        echo "  0. 返回"
        read -rp "请选择 [0-4]: " c || return
        case "$c" in
            0) return ;;
            3)
                if [[ -f "${STATE_DIR}/google-location.json" ]]; then
                    python3 - "${STATE_DIR}/google-location.json" <<'PY_STATUS'
import json, sys
obj = json.load(open(sys.argv[1]))
print('已配置任务：{}，目标 {}，地址族 {}（0=双栈）'.format(obj.get('mode'), obj.get('cc'), obj.get('family')))
PY_STATUS
                    if [[ "${PLATFORM_INIT:-}" == systemd ]]; then
                        systemctl is-active ss2022-google-location.timer || true
                    else
                        crontab -l 2>/dev/null | grep -q '# ss2022-google-location$' && echo 'cron 条目存在' || echo 'cron 条目缺失'
                    fi
                else
                    echo "当前未配置定时任务。"
                fi
                [[ ! -f "${STATE_DIR}/google-location-last.txt" ]] || cat "${STATE_DIR}/google-location-last.txt"
                continue ;;
            4) google_location_stop && echo "定位定时调度已停止；已开始的 cron 请求最多 60 秒内结束。"; continue ;;
            1|2) ;;
            *) continue ;;
        esac
        server_test_select_ip_mode || continue
        family="$SERVER_TEST_IP_MODE"
        cc=MO; lat=22.1987; lon=113.5439
        if [[ "$mode" == restore ]]; then
            suggestion=""
            [[ "$family" == 6 ]] || suggestion=$(google_location_suggest 4)
            [[ -n "$suggestion" || "$family" == 4 ]] || suggestion=$(google_location_suggest 6)
            if [[ -n "$suggestion" ]]; then
                IFS=$'\t' read -r cc lat lon <<<"$suggestion"
                google_location_validate "$cc" "$lat" "$lon" || { cc=""; lat=""; lon=""; }
            else
                cc=""; lat=""; lon=""
            fi
            echo "地理库建议：${cc:-未知} ${lat},${lon}；请按 VPS 实际机房位置核对，广播 IP/WARP 可能不准确。"
            local value
            read -rp "目标国家/地区代码 [${cc:-例如 US/JP/HK}]: " value || return
            cc="${value:-$cc}"; cc="${cc^^}"
            read -rp "目标纬度 [${lat:-例如 35.6762}]: " value || return
            lat="${value:-$lat}"
            read -rp "目标经度 [${lon:-例如 139.6503}]: " value || return
            lon="${value:-$lon}"
        fi
        google_location_validate "$cc" "$lat" "$lon" || { echo "[错误] 国家代码或坐标无效，未执行。"; continue; }
        echo "目标 ${cc}（${lat},${lon}）。地区请求无法保证 Google 更改 IP 定位。"
        if [[ "$c" == 2 ]]; then
            google_location_enable "$mode" "$family" "$cc" "$lat" "$lon"
        else
            [[ "$family" == 6 ]] || google_location_round 4 "$cc" "$lat" "$lon"
            [[ "$family" == 4 ]] || google_location_round 6 "$cc" "$lat" "$lon"
            echo "请返回 Google 送中检测，使用不带地区参数的新请求复测。"
        fi
        if [[ "$mode" == restore ]]; then
            echo "Google 官方 IP 定位纠错（需在浏览器登录后提交）："
            echo "https://support.google.com/websearch/workflow/9308722?hl=zh-Hans"
        fi
    done
}

google_test_management() {
    local c
    google_test_dependencies || return 1
    while true; do
        clear
        echo "════════════════════ Google 测试 ════════════════════"
        echo "  1. Google 送中检测（IPv4 / IPv6）"
        echo "  2. 尝试主动定位澳门"
        echo "  3. 尝试拉回 VPS 所在地"
        echo "  0. 返回"
        read -rp "请选择 [0-3]: " c || return
        case "$c" in
            1) google_test_run ;;
            2) google_location_menu macau ;;
            3) google_location_menu restore ;;
            0) return ;;
        esac
    done
}

# Read-only IPv6 egress audit for every managed proxy. An IPv4 listener is
# not evidence of IPv4-only egress. Never rewrite existing routing preferences.
test_proxy_ipv6_egress() {
    local route_ready="false" cfg flag outbound family final mode target port answer
    echo "===== 代理协议 IPv6 出站 / Surge 链式兼容性检查（只读） ====="
    route_ready=$(snell_ipv6_egress_flag ipv4 false)
    echo "宿主 IPv6 路由: $([[ "$route_ready" == true ]] && echo '检测到公网 IPv6 源地址（非远端连接证明）' || echo '未检测到可用公网 IPv6 源路由')"
    echo "说明：入站 IPv4 / IPv6 与代理服务端实际出口是独立设置。"

    for cfg in "$SNELL_CONF" "$SNELL6_CONF"; do
        [[ -f "$cfg" ]] || continue
        flag=$(sed -nE 's/^[[:space:]]*ipv6[[:space:]]*=[[:space:]]*(true|false)[[:space:]]*$/\1/p' "$cfg" | head -n1)
        if [[ "$cfg" == "$SNELL_CONF" ]]; then
            mode="Snell v5"
        else
            mode="Snell v6"
        fi
        if [[ "$flag" == true ]]; then
            echo "PASS: $mode IPv6 出站已启用"
        elif [[ "$route_ready" == true ]]; then
            echo "WARN: $mode ipv6=${flag:-missing}；双栈 VPS 可能无法转发 IPv6 落地"
            echo "      提示：在工具箱的该协议更新菜单重新应用配置（先备份原配置）。"
        else
            echo "INFO: $mode ipv6=${flag:-missing}；当前宿主无公网 IPv6 源路由"
        fi
    done

    if [[ -f "$SINGBOX_CONF" ]] && command -v jq >/dev/null 2>&1; then
        if jq -e 'any(.inbounds[]?; .type=="shadowsocks")' "$SINGBOX_CONF" >/dev/null 2>&1; then
            echo "INFO: SS2022 / ShadowTLS 使用 sing-box；入站 listen 不限制 direct 的 IPv6 出站"
        fi
        outbound=$(jq -r '(.outbounds // []) | map(select(.tag=="direct")) | first | .type // "missing"' "$SINGBOX_CONF" 2>/dev/null || echo "invalid")
        if [[ "$outbound" == direct ]]; then
            echo "PASS: sing-box direct 出站存在，默认允许按目标地址族连接"
        else
            echo "WARN: sing-box tag=direct 类型异常：$outbound；检查自定义路由"
        fi
        final=$(jq -r '.route.final // "direct"' "$SINGBOX_CONF" 2>/dev/null || echo invalid)
        if [[ "$final" != direct ]]; then
            echo "INFO: sing-box 当前最终出口为 $final（链式第二跳可能经其他上游）"
        fi
        if jq -e 'any(.outbounds[]?; .type=="direct" and ((.inet4_bind_address // "") != ""))' "$SINGBOX_CONF" >/dev/null 2>&1; then
            echo "INFO: sing-box 发现 direct 的 IPv4 本地绑定；需核实对应路由/接口配置"
        fi
    fi

    if [[ -f "$ROUTING_FILE" ]] && command -v jq >/dev/null 2>&1; then
        family=$(jq -r '.global_ip_family // "default"' "$ROUTING_FILE" 2>/dev/null || echo invalid)
        echo "INFO: 自定义分流全局目标地址族：$family"
        if [[ "$family" == ipv4 ]]; then
            echo "WARN: 全局分流偏向 IPv4 解析；IPv6-only 落地域名需单独验证"
        fi
    fi

    if [[ -f "$XRAY_CONF" ]] && command -v jq >/dev/null 2>&1; then
        if jq -e 'any(.outbounds[]?; .protocol=="freedom" and ((.sendThrough // "") == "" or .sendThrough=="0.0.0.0"))' "$XRAY_CONF" >/dev/null 2>&1; then
            echo "PASS: VLESS Reality / Xray 存在不限定 IPv4 的 freedom 出站"
        else
            echo "WARN: Xray freedom 出站不存在或绑定了指定地址，请检查出站"
        fi
    fi

    if [[ -f "$HY2_CONF" ]] && command -v jq >/dev/null 2>&1; then
        if jq -e 'any(.outbounds[]?; .type=="direct" and (.direct.mode // "auto") == "4")' "$HY2_CONF" >/dev/null 2>&1; then
            echo "WARN: HY2 direct 强制 IPv4 模式，不能连接 IPv6-only 落地"
        else
            echo "PASS: HY2 未发现强制 IPv4 的 direct 出站（默认 auto）"
        fi
    fi

    echo ""
    if snell_warp_uid_owned; then
        snell_warp_uid_show
    else
        echo "INFO: IPv4-only VPS + WARP Local Proxy 不能让 Snell 自动使用 IPv6。"
        echo "      可在协议运维管理 → 16 部署按 Snell UID 限定的 IPv6 TCP 出站。"
    fi
    echo ""
    echo "===== 可选：目标 SS2022 落地 IPv6 TCP 连通性 ====="
    read -rp "落地 IPv6 地址（回车跳过）: " target || return 0
    [[ -n "$target" ]] || return 0
    read -rp "落地 TCP 端口: " port || return 0
    if [[ ! "$target" =~ ^[0-9a-fA-F:]+$ || ! "$port" =~ ^[0-9]+$ ]] ||
       (( port < 1 || port > 65535 )); then
        echo "STOP: IPv6 地址或端口格式不正确"
        return 0
    fi
    if command -v curl >/dev/null 2>&1; then
        answer=$(curl -6 --noproxy '*' -g -v -sS --connect-timeout 5 --max-time 7 \
            -o /dev/null "telnet://[$target]:$port" </dev/null 2>&1 || true)
        if [[ "$answer" == *"Connected to "* ]]; then
            echo "TCP_CONNECT=PASS（仅宿主路径，不代表代理转发已成功）"
        elif [[ "$answer" == *"Protocol"*not*supported* || "$answer" == *"Unsupported protocol"* ]]; then
            echo "TCP_CONNECT=UNTESTED（curl 无 telnet 支持）"
        else
            echo "TCP_CONNECT=FAIL（检查 VPS 路由、云防火墙、落地监听）"
            printf '%s\n' "$answer" | grep -Ei 'failed|timed out|refused|unreachable' | tail -3 || true
        fi
    else
        echo "TCP_CONNECT=UNTESTED（未安装 curl）"
    fi
    echo "===== 完成：未修改服务、路由、防火墙 ====="
}

# Read-only HTTPS egress check. A CNAME-only NOERROR DNS reply must not be
# reported as an IPv6 DNS/server failure when no AAAA record exists.
https_direct_dns_result() {
    local domain="$1" qtype="$2" response="" status=""
    if ! command -v dig >/dev/null 2>&1; then
        echo "UNKNOWN|DIG_NOT_INSTALLED"
        return 0
    fi
    response=$(dig +time=2 +tries=1 +noall +comments +answer "$domain" "$qtype" 2>/dev/null) || {
        echo "FAIL|DNS_QUERY_FAILED"
        return 0
    }
    status=$(sed -nE 's/^;; ->>HEADER<<- .*status: ([A-Za-z]+),.*/\1/p' <<<"$response" | head -n1)
    case "$status" in
        NOERROR)
            if awk -v qtype="$qtype" '$1 !~ /^;/ && $4 == qtype && NF >= 5 {found=1}
                END {exit !found}' <<<"$response"; then
                echo "PASS|RECORD_PRESENT"
            elif [[ "$qtype" == AAAA ]]; then
                echo "SKIP|NO_AAAA_RECORD"
            else
                echo "SKIP|NO_A_RECORD"
            fi
            ;;
        NXDOMAIN) echo "FAIL|DNS_NXDOMAIN" ;;
        SERVFAIL|REFUSED|FORMERR|NOTIMP) echo "FAIL|DNS_${status}" ;;
        "") echo "UNKNOWN|DNS_STATUS_UNAVAILABLE" ;;
        *) echo "FAIL|DNS_${status}" ;;
    esac
}

https_direct_one() {
    local label="$1" domain="$2" family="$3" flag="-4" qtype="A" dns_info dns_status dns_reason
    local metrics="" curl_rc=0 http="000"
    if [[ "$family" == 6 ]]; then flag="-6"; qtype="AAAA"; fi
    echo "[$label / IPv$family]"
    dns_info=$(https_direct_dns_result "$domain" "$qtype")
    dns_status="${dns_info%%|*}"; dns_reason="${dns_info#*|}"
    case "$dns_status" in
        SKIP)
            echo "  DNS=NOERROR $qtype=NONE"
            echo "  RESULT=SKIP ($dns_reason)"
            echo
            return 0 ;;
        FAIL)
            echo "  DNS=$dns_reason"
            echo "  RESULT=FAIL (DNS_FAILURE)"
            echo
            return 0 ;;
        UNKNOWN)
            echo "  DNS=$dns_reason"
            echo "  RESULT=UNKNOWN (DNS_NOT_VERIFIED)"
            echo
            return 0 ;;
    esac
    echo "  DNS=NOERROR $qtype=PRESENT"
    if ! command -v curl >/dev/null 2>&1; then
        echo "  RESULT=UNKNOWN (CURL_NOT_INSTALLED)"
        echo
        return 0
    fi
    if metrics=$(curl "$flag" --noproxy '*' --silent --show-error --output /dev/null \
        --connect-timeout 5 --max-time 12 \
        --write-out 'HTTP=%{http_code} TCP=%{time_connect}s TLS=%{time_appconnect}s TOTAL=%{time_total}s REMOTE=%{remote_ip}' \
        "https://$domain/" 2>/dev/null); then
        curl_rc=0
    else
        curl_rc=$?
    fi
    echo "  ${metrics:-HTTP=000}"
    http="${metrics#HTTP=}"
    http="${http%% *}"
    if (( curl_rc != 0 )); then
        case "$curl_rc" in
            6) echo "  RESULT=FAIL (DNS_FAILURE)" ;;
            7) echo "  RESULT=FAIL (TCP_CONNECT_FAILED)" ;;
            28) echo "  RESULT=FAIL (TIMEOUT)" ;;
            35|51|60) echo "  RESULT=FAIL (TLS_FAILURE)" ;;
            *) echo "  RESULT=FAIL (CURL_EXIT_$curl_rc)" ;;
        esac
    elif [[ "$http" =~ ^[23][0-9][0-9]$ ]]; then
        echo "  RESULT=PASS"
    elif [[ "$http" =~ ^[45][0-9][0-9]$ ]]; then
        echo "  RESULT=WARN (HTTP_$http; TCP/TLS 可能已成功)"
    else
        echo "  RESULT=UNKNOWN (HTTP_$http)"
    fi
    echo
}

https_direct_run() {
    echo "===== HTTPS 直连检测（IPv4 / IPv6，只读）====="
    echo "不使用显式 HTTP 代理；系统级 WARP / TUN / 默认路由仍可能影响出口。"
    echo "NOERROR 且无 AAAA 时报告 SKIP，不视为 VPS IPv6 故障。"
    echo
    https_direct_one Baidu www.baidu.com 4
    https_direct_one Google www.google.com 4
    https_direct_one Baidu www.baidu.com 6
    https_direct_one Google www.google.com 6
    echo "===== 检测完成：未修改 DNS、代理、路由或防火墙 ====="
}

server_test_management() {
    while true; do
        clear
        echo -e "${CYAN}════════════════════ 服务器测试管理 ════════════════════${PLAIN}"
        echo "  1. IP 质量 / 风险测试"
        echo "  2. IPv4 / IPv6 三网逐跳回程"
        echo "  3. 平台流媒体AI通信软件解锁测试"
        echo "  4. Google 测试（送中 / 澳门 / 拉回所在地）"
        echo "  5. 代理协议 IPv6 出站 / 链式兼容性检查"
        echo "  6. GFW / TCP / UDP 连通性诊断"
        echo "  7. HTTPS 直连检测（百度 / Google，IPv4 / IPv6）"
        echo "  0. 返回"
        echo -e "${CYAN}═══════════════════════════════════════════════════════${PLAIN}"
        read -rp "请选择 [0-7]: " c
        case "$c" in
            1) test_ip_quality ;;
            2) test_return_route ;;
            3) test_platform_media_ai_communication_unlock ;;
            4) google_test_management ;;
            5) test_proxy_ipv6_egress; pause ;;
            6) gfw_diag_menu ;;
            7) https_direct_run; pause ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}


# ==============================================================================
# GFW / TCP / UDP diagnostics (read-only, source-backed)
# Local listening is not evidence of reachability from mainland China.
# ==============================================================================
gfw_diag_ports() {
    local tag port network
    if [[ -f "$SINGBOX_CONF" ]] && command -v jq >/dev/null 2>&1; then
        port=$(get_inbound_port "$TAG_SS" 2>/dev/null || true)
        if validate_port_number "$port" 2>/dev/null; then
            network=$(jq -r --arg t "$TAG_SS" '.inbounds[]? | select(.tag==$t) | .network // "tcp,udp"' "$SINGBOX_CONF" 2>/dev/null | head -n1)
            [[ "$network" == *tcp* || "$network" == "" ]] && printf 'SS2022|TCP|%s|sing-box\n' "$port"
            [[ "$network" == *udp* || "$network" == "" ]] && printf 'SS2022|UDP|%s|sing-box\n' "$port"
        fi
        port=$(get_inbound_port "$TAG_STLS" 2>/dev/null || true)
        validate_port_number "$port" 2>/dev/null && printf 'ShadowTLS v3|TCP|%s|sing-box\n' "$port"
        port=$(get_inbound_port "$TAG_STLS_UDP" 2>/dev/null || true)
        validate_port_number "$port" 2>/dev/null && printf 'ShadowTLS UDP|UDP|%s|sing-box\n' "$port"
    fi
    if xray_vless_exists; then
        port=$(get_xray_vless_port 2>/dev/null || true)
        validate_port_number "$port" 2>/dev/null && printf 'VLESS Reality|TCP|%s|%s\n' "$port" "$XRAY_SERVICE_NAME"
    fi
    if [[ -f "$SNELL_CONF" ]]; then
        port=$(snell_port_from_config 2>/dev/null || true)
        validate_port_number "$port" 2>/dev/null && printf 'Snell v5|TCP|%s|snell-v5\n' "$port"
    fi
    if [[ -f "$SNELL6_CONF" ]]; then
        port=$(sed -nE 's/^[[:space:]]*listen[[:space:]]*=[[:space:]]*([^,]*).*/\1/p' "$SNELL6_CONF" | head -n1 | grep -oE '[0-9]+$' || true)
        validate_port_number "$port" 2>/dev/null && printf 'Snell v6|TCP|%s|%s\n' "$port" "$SNELL6_SERVICE_NAME"
    fi
    if [[ -f "$HY2_CONF" && -f "$HY2_MANAGED_MARKER" ]] && command -v jq >/dev/null 2>&1; then
        port=$(jq -r '.listen | capture(":(?<port>[0-9]+)$").port' "$HY2_CONF" 2>/dev/null || true)
        validate_port_number "$port" 2>/dev/null && printf 'Hysteria 2|UDP|%s|%s\n' "$port" "$HY2_SERVICE_NAME"
    fi
    return 0
}

# Print BOUND (non-loopback), LOOPBACK, NOT_LISTENING or UNKNOWN. Never send data.
gfw_diag_listener_status() {
    local transport="$1" port="$2" sockets="" flag=""
    case "$transport" in TCP) flag="-ltn" ;; UDP) flag="-lun" ;; *) return 1 ;; esac
    command -v ss >/dev/null 2>&1 || { echo UNKNOWN; return 0; }
    sockets=$(ss -H "$flag" 2>/dev/null) || { echo UNKNOWN; return 0; }
    awk -v p="$port" '
      $4 ~ (":" p "$") {
        addr=$4; sub(":" p "$","",addr);
        if (addr=="127.0.0.1" || addr=="[::1]" || addr=="::1") localonly=1;
        else external=1
      }
      END {if(external) print "BOUND"; else if(localonly) print "LOOPBACK"; else print "NOT_LISTENING"}' <<<"$sockets"
}

gfw_diag_local() {
    local name proto port service state listen any=0 inbound=""
    echo "════════════ 全协议本机诊断（只读）════════════"
    echo "时间: $(date -u '+%Y-%m-%d %H:%M UTC')"
    inbound=$(get_inbound_ipv4 2>/dev/null || true)
    echo "公网入口 IPv4 候选: ${inbound:-无法自动确认（云 NAT 请以 VPS 控制台为准）}"
    echo "注意：不能用 WARP/SNAT 出口 IPv4 代替节点入口。"
    while IFS='|' read -r name proto port service; do
        [[ -n "$name" ]] || continue
        any=1
        state="STOPPED"
        service_is_active "$service" && state="RUNNING"
        listen=$(gfw_diag_listener_status "$proto" "$port")
        printf ' %-15s %-3s %-5s 服务=%-7s 监听=%s\n' "$name" "$proto" "$port" "$state" "$listen"
        if [[ "$listen" == LOOPBACK ]]; then
            echo "   提示：仅回环监听，公网客户端无法直连。"
        elif [[ "$listen" == NOT_LISTENING || "$state" == STOPPED ]]; then
            echo "   提示：优先排查服务/监听，不应直接判为 GFW 阻断。"
        fi
    done < <(gfw_diag_ports)
    [[ "$any" == 1 ]] || echo "未找到本工具箱管理的已部署协议；不尝试扫描未授权端口。"
    echo "结论：本机监听仅确认服务状态，不能证明大陆 TCP/UDP 连通。"
    echo "UDP 端口有监听 ≠ UDP 双向可达；必须结合远端真实协议请求验证。"
    echo "不会更改防火墙、路由、WARP、SNI、代理配置或重启服务。"
}

# Optional public Globalping measurements. No client credentials or private data sent.
gfw_diag_payload() {
    local target="$1" port="$2" country="$3" family="$4" transport="$5" asn="${6:-0}"
    # Globalping OpenAPI ipVersion: allowed only for hostname targets.
    # Literal IP targets already determine their address family.
    local family_options='{}'
    if [[ "$target" != *:* && "$target" =~ [[:alpha:]] ]]; then
        family_options=$(jq -n --argjson fam "$family" '{ipVersion:$fam}') || return 1
    fi
    if [[ "$transport" == TCP ]]; then
        jq -n --arg target "$target" --arg country "$country" --argjson port "$port" --argjson asn "$asn" --argjson family_options "$family_options" \
            '{type:"ping",target:$target,locations:[({country:$country,limit:1} + (if $asn>0 then {asn:$asn} else {} end))],
              timeout:10,
              measurementOptions:({protocol:"TCP",port:$port,packets:2} + $family_options)}'
    else
        jq -n --arg target "$target" --arg country "$country" --argjson port "$port" --argjson asn "$asn" --argjson family_options "$family_options" \
            '{type:"mtr",target:$target,locations:[({country:$country,limit:1} + (if $asn>0 then {asn:$asn} else {} end))],
              timeout:30,
              measurementOptions:({protocol:"UDP",port:$port,packets:2} + $family_options)}'
    fi
}
# Output never claims UDP reachability: traceroute is PATH_ONLY at best.
gfw_diag_parse_measurement() {
    local result="$1" country="$2" transport="$3" asn="${4:-0}"
    jq -r --arg country "$country" --arg transport "$transport" --argjson asn "$asn" '
       [.results[]? | select(.probe.country==$country and ($asn==0 or ((.probe.asn | tonumber? // 0)==$asn)))] as $p |
       if ($p|length)==0 then "UNKNOWN"
       elif $transport=="UDP" then
         if any($p[]; .result.status=="finished") then "PATH_ONLY" else "UNKNOWN" end
       elif any($p[]; .result.status=="finished" and
         ((.result.stats.rcv // 0)>0)) then "PASS"
       elif any($p[]; .result.status=="finished" and
         ((.result.stats.total // 0)>0 and (.result.stats.rcv // -1)==0)) then "FAIL"
       else "UNKNOWN" end' <<<"$result" 2>/dev/null || echo UNKNOWN
}

# Node Socket TCP ping reports all socket errors and timeouts as "no reply".
# Do not print rawOutput or infer a specific network/firewall cause.
gfw_diag_tcp_probe_evidence() {
    local response="$1" country="$2" asn="${3:-0}"
    jq -r --arg c "$country" --argjson a "$asn" '
        [.results[]? | select(.probe.country==$c and
          ($a==0 or ((.probe.asn | tonumber? // 0)==$a)))] | first as $p |
        if $p == null then "PROBE_RESULT_MISSING"
        elif $p.result.status=="offline" then "PROBE_OFFLINE"
        elif $p.result.status=="failed" then
          if $p.result.failureSource=="target" then "PROBE_TARGET_FAILURE"
          elif $p.result.failureSource=="resolver" then "PROBE_RESOLVER_FAILURE"
          elif $p.result.failureSource=="internal" then "PROBE_INTERNAL_FAILURE"
          else "PROBE_FAILURE_UNSPECIFIED" end
        elif $p.result.status=="finished" and
          ($p.result.stats.total // 0)>0 and ($p.result.stats.rcv // -1)==0 then
          "TCP_NO_REPLY_0_OF_\( $p.result.stats.total | floor )"
        else "PROBE_STATS_INCOMPLETE" end
    ' <<<"$response" 2>/dev/null || echo PROBE_RESULT_MALFORMED
}

# Expose bounded HTTP code and validated API error.type without response-body leaks.
gfw_diag_http_failure_reason() {
    local status_line="$1" body="$2" status="" kind=""
    if [[ "$status_line" =~ ^HTTP_STATUS:([0-9]{3})$ ]]; then
        status="${BASH_REMATCH[1]}"
    else
        echo 'API_HTTP_STATUS_INVALID'
        return 0
    fi
    kind=$(jq -r '.error.type // empty | select(type == "string")' <<<"$body" 2>/dev/null || true)
    [[ "$kind" =~ ^[A-Za-z0-9_-]{1,48}$ ]] || kind=""
    case "$status" in
        422) [[ "$kind" == no_probes_found ]] && { echo NO_ONLINE_PROBE; return 0; } ;;
        429) echo API_RATE_LIMIT_429; return 0 ;;
        403) echo API_REJECTED_403; return 0 ;;
        500|502|503|504) echo API_SERVER_ERROR; return 0 ;;
    esac
    if [[ -n "$kind" ]]; then
        printf 'API_HTTP_%s_%s\n' "$status" "$kind"
    else
        printf 'API_HTTP_%s\n' "$status"
    fi
}

# Return STATUS|EVIDENCE. STATUS remains PASS / FAIL / UNKNOWN / PATH_ONLY.
# Never turn API errors, probe absence or measurement timeouts into TCP FAIL.
gfw_diag_globalping_detailed() {
    local target="$1" port="$2" country="$3" family="$4" transport="$5" asn="${6:-0}"
    local payload raw response code id status="" result="" reason="" rtt="" rc=0 i
    local max_polls=12  # TCP: 10s probe timeout + at least 10s API finalization + margin
    payload=$(gfw_diag_payload "$target" "$port" "$country" "$family" "$transport" "$asn") ||
        { echo 'UNKNOWN|PAYLOAD_INVALID'; return 0; }
    if raw=$(curl -sS --compressed --connect-timeout 5 --max-time 12 \
        --write-out '\nHTTP_STATUS:%{http_code}' \
        -H 'User-Agent: vps-bootstrap-gfw-diagnostics/1.1' \
        -H 'Accept: application/json' -H 'Content-Type: application/json' \
        -X POST --data "$payload" https://api.globalping.io/v1/measurements 2>/dev/null); then
        :
    else
        rc=$?
        case "$rc" in
            6) reason=API_DNS_FAILURE ;; 7) reason=API_CONNECT_FAILURE ;;
            28) reason=API_TIMEOUT ;; 35|60) reason=API_TLS_FAILURE ;;
            *) reason="API_CURL_ERROR_$rc" ;;
        esac
        echo "UNKNOWN|$reason"; return 0
    fi
    code=$(tail -n 1 <<<"$raw")
    response=$(sed '$d' <<<"$raw")
    case "$code" in
        HTTP_STATUS:202) ;;
        *)
            reason=$(gfw_diag_http_failure_reason "$code" "$response")
            echo "UNKNOWN|$reason"; return 0 ;;
    esac
    id=$(jq -r '.id // empty' <<<"$response" 2>/dev/null || true)
    [[ "$id" =~ ^[A-Za-z0-9_-]{6,80}$ ]] ||
        { echo 'UNKNOWN|API_RESULT_MALFORMED'; return 0; }
    # Official Globalping API: allow 10 extra seconds for finalization after probe timeout.
    # TCP 10s + 12*2s polling; UDP 30s + 22*2s polling.
    [[ "$transport" == UDP ]] && max_polls=22
    for (( i=1; i<=max_polls; i++ )); do
        sleep 2
        if raw=$(curl -sS --compressed --connect-timeout 5 --max-time 12 \
            --write-out '\nHTTP_STATUS:%{http_code}' \
            -H 'User-Agent: vps-bootstrap-gfw-diagnostics/1.1' \
            -H 'Accept: application/json' \
            "https://api.globalping.io/v1/measurements/$id" 2>/dev/null); then
            :
        else
            rc=$?
            case "$rc" in
                6) reason=API_DNS_FAILURE ;; 7) reason=API_CONNECT_FAILURE ;;
                28) reason=API_TIMEOUT ;; 35|60) reason=API_TLS_FAILURE ;;
                *) reason="API_CURL_ERROR_$rc" ;;
            esac
            echo "UNKNOWN|$reason"; return 0
        fi
        code=$(tail -n 1 <<<"$raw")
        response=$(sed '$d' <<<"$raw")
        case "$code" in
            HTTP_STATUS:200) ;;
            *)
                reason=$(gfw_diag_http_failure_reason "$code" "$response")
                echo "UNKNOWN|$reason"; return 0 ;;
        esac
        status=$(jq -r '.status // empty' <<<"$response" 2>/dev/null || true)
        case "$status" in
            finished) break ;;
            failed) echo 'UNKNOWN|MEASUREMENT_FAILED'; return 0 ;;
            in-progress|in_progress) ;;
            *) echo 'UNKNOWN|API_RESULT_MALFORMED'; return 0 ;;
        esac
    done
    [[ "$status" == finished ]] || { echo 'UNKNOWN|MEASUREMENT_TIMEOUT'; return 0; }
    result=$(gfw_diag_parse_measurement "$response" "$country" "$transport" "$asn")
    if [[ "$result" == PASS ]]; then
        rtt=$(jq -r --arg c "$country" --argjson a "$asn" \
          '[.results[]? | select(.probe.country==$c and ($a==0 or ((.probe.asn | tonumber? // 0)==$a))) | .result.stats.avg // empty] | first // empty' \
          <<<"$response" 2>/dev/null || true)
        if [[ "$rtt" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
            echo "PASS|TCP_CONNECTED_RTT_${rtt}ms"
        else
            echo 'PASS|TCP_CONNECTED'
        fi
    elif [[ "$result" == FAIL ]]; then
        reason=$(gfw_diag_tcp_probe_evidence "$response" "$country" "$asn")
        echo "FAIL|$reason"
    elif [[ "$result" == PATH_ONLY ]]; then
        echo 'PATH_ONLY|UDP_MTR_ONLY_NO_HANDSHAKE'
    else
        if [[ "$transport" == TCP ]]; then
            reason=$(gfw_diag_tcp_probe_evidence "$response" "$country" "$asn")
            echo "UNKNOWN|$reason"
        else
            echo 'UNKNOWN|PROBE_RESULT_INCOMPLETE_OR_MISMATCH'
        fi
    fi
}

# Backward-compatible helper used by the historic CN/US verdict and fixtures.
gfw_diag_globalping() {
    local detail
    detail=$(gfw_diag_globalping_detailed "$@")
    printf '%s\n' "${detail%%|*}"
}

gfw_diag_tcp_verdict() {
    local local_state="$1" cn="$2" us="$3"
    if [[ "$local_state" != BOUND ]]; then echo "LOCAL_ISSUE"
    elif [[ "$cn" == PASS ]]; then echo "TCP_REACHABLE_FROM_CN"
    elif [[ "$cn" == FAIL && "$us" == PASS ]]; then echo "CN_PATH_SUSPECT_NOT_PROVEN_GFW"
    elif [[ "$cn" == FAIL && "$us" == FAIL ]]; then echo "BOTH_FAIL_CHECK_FIREWALL_NAT"
    else echo "INSUFFICIENT_EVIDENCE"
    fi
}

gfw_diag_remote_target() {
    local family="$1" suggestion="" input=""
    if [[ "$family" == 4 ]]; then
        suggestion=$(get_inbound_ipv4 2>/dev/null || true)
        read -rp "VPS 公网入口 IPv4 [${suggestion:-请填写云平台地址，不能用 WARP 出口}]: " input || return 1
        input=${input:-$suggestion}
        ipv4_is_public_unicast "$input" ||
            { echo "[错误] 非合法公网 IPv4，拒绝检测。" >&2; return 1; }
    else
        suggestion=$(get_global_ipv6 2>/dev/null || true)
        read -rp "VPS 公网入口 IPv6 [${suggestion:-请填写}]: " input || return 1
        input=${input:-$suggestion}
        [[ "$input" == *:* && ${#input} -le 45 && "$input" =~ ^[0-9a-fA-F:.]+$ ]] ||
            { echo "[错误] IPv6 格式无效。" >&2; return 1; }
        case "${input,,}" in ::1|fe80:*|fc*|fd*|ff*) echo "[错误] 非公网 IPv6。" >&2; return 1 ;; esac
    fi
    printf '%s' "$input"
}

# Only records explicitly authorized measurements. No UUIDs, keys or proxy credentials.
gfw_diag_history_append() {
    local target="$1" family="$2" proto="$3" port="$4" local_state="$5"
    local cn="$6" us="$7" verdict="$8" file="$STATE_DIR/gfw-diagnostics-history.jsonl"
    local carrier="${9:-}" asn="${10:-}" evidence="${11:-}"
    local tmp="" entry=""
    [[ -L "$file" ]] && { echo "[历史记录] 拒绝写入符号链接" >&2; return 1; }
    [[ ! -e "$file" || -f "$file" ]] || return 1
    mkdir -p "$STATE_DIR" || return 1
    tmp=$(mktemp "$STATE_DIR/.gfw-history.XXXXXX") || return 1
    entry=$(jq -cn --arg time "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
      --arg target "$target" --arg family "$family" --arg transport "$proto" \
      --arg port "$port" --arg local "$local_state" --arg cn "$cn" \
      --arg us "$us" --arg verdict "$verdict" --arg carrier "$carrier" \
      --arg asn "$asn" --arg evidence "$evidence" \
      '({time:$time,source:"globalping",target:$target,family:$family,
        transport:$transport,port:$port,local:$local,cn:$cn,us:$us,verdict:$verdict}
        + (if $carrier != "" then {carrier:$carrier,asn:$asn,evidence:$evidence} else {} end))') ||
        { rm -f "$tmp"; return 1; }
    if ! (umask 077; { [[ ! -f "$file" ]] || tail -n 49 "$file"; printf '%s\n' "$entry"; } > "$tmp"); then
        rm -f "$tmp"; return 1
    fi
    chmod 600 "$tmp"
    mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
}

gfw_diag_history_clear() {
    local file="$STATE_DIR/gfw-diagnostics-history.jsonl" confirm=""
    [[ -L "$file" ]] && { echo "[拒绝] 历史路径是符号链接。"; return 1; }
    [[ -f "$file" ]] || { echo "尚无检测历史。"; return 0; }
    read -rp "仅删除本工具箱的 GFW 诊断历史，输入 DELETE 确认: " confirm || return 1
    if [[ "$confirm" != DELETE ]]; then echo "取消删除。"; return 0; fi
    rm -f -- "$file" && echo "✔ 已删除本地 GFW 诊断历史；代理服务及网络配置未改变。"
}

gfw_diag_history_show() {
    local file="$STATE_DIR/gfw-diagnostics-history.jsonl"
    if [[ ! -f "$file" || -L "$file" ]]; then
        echo "暂无本工具箱保存的检测记录。"; return 0
    fi
    echo "════ 最近 20 条外部探测记录（本地存储，非 GFW 封锁证明）════"
    tail -n 20 "$file" | jq -r '
      if type=="object" then
        "\(.time // "未知") | IPv\(.family // "?") \(.target // "?"):\(.port // "?")/\(.transport // "?")"
        + (if (.carrier // "") != "" then " | \(.carrier) AS\(.asn) \(.evidence)" else "" end)
        + " | CN=\(.cn // "UNKNOWN") US=\(.us // "UNKNOWN") | \(.verdict // "INSUFFICIENT_EVIDENCE")"
      else "记录格式异常" end' 2>/dev/null || echo "[提示] 历史文件部分记录无效。"
    echo "路径：$file（仅记录目标 IP、端口与检测结论，无节点密钥）"
}

# The official Globalping /v1/probes endpoint reports live probe country and ASN.
# Only measured, country-confirmed ASNs can count as mainland carrier coverage.
gfw_diag_probe_inventory() {
    local probes="" rc=0
    if probes=$(curl -fsS --compressed --connect-timeout 5 --max-time 12 \
        -H 'User-Agent: vps-bootstrap-gfw-diagnostics/1.0' \
        -H 'Accept: application/json' https://api.globalping.io/v1/probes 2>/dev/null); then
        printf '%s' "$probes"; return 0
    else
        rc=$?
        case "$rc" in
            6) echo "PROBE_API_DNS_FAILURE：VPS 无法解析 api.globalping.io" >&2 ;;
            7) echo "PROBE_API_CONNECT_FAILURE：VPS 无法连接 Globalping" >&2 ;;
            28) echo "PROBE_API_TIMEOUT：连接 Globalping 超时" >&2 ;;
            22) echo "PROBE_API_HTTP_ERROR：获取清单被 API 拒绝" >&2 ;;
            *) echo "PROBE_API_ERROR：curl 退出码 $rc" >&2 ;;
        esac
        return 1
    fi
}

gfw_diag_carrier_asn() {
    local inventory="$1" carrier="$2" asn
    local candidates
    case "$carrier" in
        TELECOM) candidates="4134 4809 4812" ;;
        UNICOM) candidates="4837 9929" ;;
        MOBILE) candidates="9808 56040 56046" ;;
        *) return 1 ;;
    esac
    for asn in $candidates; do
        if jq -e --argjson a "$asn" 'any(.[]; .location.country=="CN" and .location.asn==$a)' <<<"$inventory" >/dev/null 2>&1; then
            printf '%s' "$asn"
            return 0
        fi
    done
    return 1
}

# One-shot automated tri-carrier TCP test; never opens a public port or changes
# the local network. All measurement requests require explicit YES consent.
gfw_diag_trinet_auto() {
    local target confirmation inventory carrier label asn port name proto service state
    local cn us seen="|" carriers=(TELECOM UNICOM MOBILE) found=0
    local carrier_records=() record hist_label hist_asn hist_status hist_evidence verdict
    local cn_fail_count=0 cn_tested_count=0
    command -v jq >/dev/null 2>&1 && command -v curl >/dev/null 2>&1 || {
        echo "[错误] 缺少 curl/jq；不自动安装。"; return 1;
    }
    target=$(gfw_diag_remote_target 4) || return 1
    echo "检测目标：$target（只使用现有已部署 TCP 端口）"
    echo "探针提供商：Globalping 官方 API；只发送公网入口 IP 和端口，不发送节点密钥。"
    read -rp "确认执行大陆三网与美国 TCP 建连测试？输入 YES: " confirmation || return 1
    [[ "$confirmation" == YES ]] || { echo "取消；未发送任何目标信息。"; return 0; }
    inventory=$(gfw_diag_probe_inventory) || {
        echo "PROBE_API_UNREACHABLE: 无法获取在线探针清单；这是检测服务问题，不是 IP 被封。"; return 0;
    }
    jq -e 'type=="array"' <<<"$inventory" >/dev/null 2>&1 || {
        echo "PROBE_RESPONSE_INVALID: 探针清单格式异常，未发起目标测量。"; return 0;
    }
    echo "══════════ 中国电信 / 联通 / 移动 TCP 自动核验 ══════════"
    echo "探针须实际位于 CN 且匹配 ASN；未找到探针即显示 NO_ONLINE_PROBE。"
    while IFS='|' read -r name proto port service; do
        [[ "$proto" == TCP ]] || continue
        [[ "$seen" == *"|$port|"* ]] && continue
        seen="${seen}$port|"; found=1
        carrier_records=()
        cn_fail_count=0; cn_tested_count=0
        state=$(gfw_diag_listener_status "$proto" "$port")
        printf '\n[%s] %s:%s TCP 本机=%s\n' "$name" "$target" "$port" "$state"
        if [[ "$state" != BOUND ]]; then
            echo "  LOCAL_ISSUE: 服务未对公网监听，不执行远端判断。"
            continue
        fi
        for carrier in "${carriers[@]}"; do
            case "$carrier" in TELECOM) label="中国电信" ;; UNICOM) label="中国联通" ;; MOBILE) label="中国移动" ;; esac
            if ! asn=$(gfw_diag_carrier_asn "$inventory" "$carrier"); then
                printf '  %-10s NO_ONLINE_PROBE（官方没有该运营商的在线合格探针）\n' "$label"
                continue
            fi
            cn=$(gfw_diag_globalping_detailed "$target" "$port" CN 4 TCP "$asn")
            printf '  %-10s %-8s CN / AS%s | %s\n' "$label" "${cn%%|*}" "$asn" "${cn#*|}"
            cn_tested_count=$((cn_tested_count + 1))
            if [[ "${cn%%|*}" == FAIL ]]; then cn_fail_count=$((cn_fail_count + 1)); fi
            carrier_records+=("$label|$asn|${cn%%|*}|${cn#*|}")
        done
        us=$(gfw_diag_globalping_detailed "$target" "$port" US 4 TCP)
        printf '  %-10s %-8s US | %s\n' "美国对照" "${us%%|*}" "${us#*|}"
        if [[ "${us%%|*}" == FAIL && "$cn_tested_count" -eq 3 && "$cn_fail_count" -eq 3 ]]; then
            echo '  ALL_REGIONS_NO_REPLY: 三网与美国对照均未连通；优先核对公网入口 IP、云安全组、NAT 映射及端口访问控制，不是 GFW 封锁证明。'
        elif [[ "${us%%|*}" == FAIL ]]; then
            echo '  US_REFERENCE_FAILED: 美国对照也未成功；优先排查公网入口与网络 ACL，暂无法判断大陆特有阻断。'
        fi
        for record in "${carrier_records[@]}"; do
            IFS='|' read -r hist_label hist_asn hist_status hist_evidence <<<"$record"
            verdict=$(gfw_diag_tcp_verdict "$state" "$hist_status" "${us%%|*}")
            gfw_diag_history_append "$target" 4 TCP "$port" "$state" "$hist_status" "${us%%|*}" "$verdict" \
                "$hist_label" "$hist_asn" "$hist_evidence" || \
                echo "  [提示] 三网历史写入失败；本次探测结果不受影响。"
        done
        echo "  说明：只有 PASS 证明该探针 TCP 可建连；FAIL 可能是路由、防火墙或阻断，不可单凭本次认定 GFW。"
    done < <(gfw_diag_ports)
    [[ "$found" == 1 ]] || echo "没有已部署 TCP 协议端口。"
    echo "三网检测不等于协议认证；UDP/HY2 另用真实客户端验证。"
}

gfw_diag_trinet_links() {
    local target="" name proto port service seen="|" any=0
    target=$(gfw_diag_remote_target 4) || return 1
    echo "════ 中国电信 / 联通 / 移动 TCP 复核入口 ════"
    echo "ITDOG: https://www.itdog.cn/tcping/"
    while IFS='|' read -r name proto port service; do
        [[ "$proto" == TCP ]] || continue
        [[ "$seen" == *"|$port|"* ]] && continue
        seen="$seen$port|"; any=1
        printf ' %-17s https://www.itdog.cn/tcping/%s:%s\n' "$name" "$target" "$port"
    done < <(gfw_diag_ports)
    [[ "$any" == 1 ]] || echo "没有本工具箱管理的 TCP 监听端口。"
    echo "请分别查看电信、联通、移动测点和海外对照；第三方网页可能需要手动输入端口。"
    echo "此功能只生成链接，不伪造三网测量结果，也不会上传或保存节点凭据。"
}

gfw_diag_remote_scan() {
    local family="$1" wanted="$2" target confirmation name proto port service local_state cn us
    local seen="|" found=0 verdict cn_detail="" us_detail=""
    command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 ||
        { echo "[错误] 缺少 curl/jq；不会自动安装。"; return 1; }
    target=$(gfw_diag_remote_target "$family") || return 1
    echo "检测目标：$target（仅本机授权的 VPS 公网入口）"
    echo "Globalping 将接收目标公网 IP 和端口，测试结果可能公开/可分享。"
    echo "CN 公开探针不保证在线，也不等于电信/联通/移动三网覆盖。"
    read -rp "确认授权第三方测量？请输入 YES: " confirmation || return 1
    [[ "$confirmation" == YES ]] || { echo "取消；未发送任何目标信息。"; return 0; }
    echo "══════ 中国大陆 CN / 美国 US 对照（IP 家族 IPv$family）══════"
    while IFS='|' read -r name proto port service; do
        [[ -n "$name" ]] || continue
        [[ "$wanted" == "$proto" ]] || continue
        [[ "$seen" == *"|${proto}:${port}|"* ]] && continue
        seen="${seen}${proto}:${port}|"
        found=1
        local_state=$(gfw_diag_listener_status "$proto" "$port")
        echo "[$name] $proto/$port 本机=$local_state"
        if [[ "$local_state" != BOUND ]]; then
            echo "  LOCAL_ISSUE: 本机未对公网监听；优先排查服务，跳过外部阻断判定。"
            continue
        fi
        cn_detail=$(gfw_diag_globalping_detailed "$target" "$port" CN "$family" "$proto")
        us_detail=$(gfw_diag_globalping_detailed "$target" "$port" US "$family" "$proto")
        cn="${cn_detail%%|*}"; us="${us_detail%%|*}"
        echo "  CN 单探针=$cn（${cn_detail#*|}）| US 单探针=$us（${us_detail#*|}）"
        if [[ "$proto" == TCP ]]; then
            verdict=$(gfw_diag_tcp_verdict "$local_state" "$cn" "$us")
            echo "  $verdict"
        else
            if [[ "$cn" == PATH_ONLY || "$us" == PATH_ONLY ]]; then
                verdict=UDP_PATH_ONLY
            else
                verdict=INSUFFICIENT_EVIDENCE
            fi
            echo "  $verdict: UDP MTR 路径不代表 HY2/SS2022 UDP 双向握手通过。"
            echo "  需要真实客户端的双向协议认证证据，单纯无响应无法判定 GFW。"
        fi
        gfw_diag_history_append "$target" "$family" "$proto" "$port" "$local_state" "$cn" "$us" "$verdict" ||
            echo "  [提示] 本地历史记录写入失败，探测结论不受影响。"
    done < <(gfw_diag_ports)
    [[ "$found" == 1 ]] || echo "没有已部署的 $wanted 协议端口。"
    echo "注意：TCP 建连成功不等于 VLESS/Reality/ShadowTLS/Snell 等协议握手成功。"
    echo "CN/US 单次不一致只表示疑似路径问题；要结合多 ASN/多时段复测。"
}

gfw_diag_menu() {
    local choice
    while true; do
        clear
        echo -e "${CYAN}════════════ GFW / TCP / UDP 连通性诊断 ════════════${PLAIN}"
        echo "  1. 本机全部已部署协议 TCP/UDP 检查（只读）"
        echo "  2. 从 CN / US 远程测试全部 TCP 端口（IPv4）"
        echo "  3. 从 CN / US 远程测试 UDP 路径（IPv4，不能证明 UDP 放通）"
        echo "  4. 从 CN / US 远程测试全部 TCP 端口（IPv6）"
        echo "  5. 从 CN / US 远程测试 UDP 路径（IPv6，不能证明 UDP 放通）"
        echo "  6. 检测依据与判定边界"
        echo "  7. 查看最近 20 次检测历史"
        echo "  8. 中国电信/联通/移动 TCP 一键自动检测"
        echo "  9. 清除本地检测历史（需确认）"
        echo "  0. 返回"
        read -rp "请选择 [0-9]: " choice || return 0
        case "$choice" in
            1) gfw_diag_local; pause ;;
            2) gfw_diag_remote_scan 4 TCP; pause ;;
            3) gfw_diag_remote_scan 4 UDP; pause ;;
            4) gfw_diag_remote_scan 6 TCP; pause ;;
            5) gfw_diag_remote_scan 6 UDP; pause ;;
            6)
                echo "本机服务正常不等于大陆可达，UDP MTR 路径测试无法证明 HY2 UDP 双向可达。"
                echo "Globalping CN/US 单探针不能替代电信/联通/移动各 ASN 实测。"
                echo "CN 失败、US 成功只能说大陆方向疑似干扰，不等于 GFW 封锁证明。"
                echo "所有外部检测都需要用户明确同意，且只发送公网目标地址和端口。"
                pause ;;
            7) gfw_diag_history_show; pause ;;
            8) gfw_diag_trinet_auto; pause ;;
            9) gfw_diag_history_clear; pause ;;
            0) return ;;
            *) echo "无效选择"; sleep 1 ;;
        esac
    done
}

# Experimental isolated Snell -> WARP IPv6 TCP bridge.
# This is not transparent routing. Surge must point its chained SS2022
# server to 127.0.0.1:<bridge-port> via underlying-proxy=<Snell>.
snell_warp_bridge_config_json() {
    local local_port="$1" remote_ip="$2" remote_port="$3" warp_port="$4"
    jq -n --argjson local_port "$local_port" --arg ip "$remote_ip" --argjson remote_port "$remote_port" --argjson warp_port "$warp_port" '
      {log:{level:"warn"},
       inbounds:[{type:"direct",tag:"bridge-in",listen:"127.0.0.1",
         listen_port:$local_port,network:"tcp",override_address:$ip,override_port:$remote_port}],
       outbounds:[{type:"socks",tag:"warp-out",server:"127.0.0.1",
         server_port:$warp_port,version:"5",network:"tcp"}],
       route:{final:"warp-out"}}'
}

snell_warp_bridge_owned() {
    [[ -f "$SNELL_WARP_BRIDGE_MARKER" && -f "$SNELL_WARP_BRIDGE_SERVICE" ]] &&
      grep -Fq "ExecStart=${SINGBOX_BIN} run -c ${SNELL_WARP_BRIDGE_CONF}" "$SNELL_WARP_BRIDGE_SERVICE"
}

snell_warp_bridge_show() {
    if ! snell_warp_bridge_owned || [[ ! -f "$SNELL_WARP_BRIDGE_CONF" ]]; then
        echo "尚未部署本工具箱管理的独立桥接。"
        return 0
    fi
    local local_port remote_ip remote_port
    local_port=$(jq -r '.inbounds[0].listen_port' "$SNELL_WARP_BRIDGE_CONF")
    remote_ip=$(jq -r '.inbounds[0].override_address' "$SNELL_WARP_BRIDGE_CONF")
    remote_port=$(jq -r '.inbounds[0].override_port' "$SNELL_WARP_BRIDGE_CONF")
    if service_is_active "$SNELL_WARP_BRIDGE_SERVICE_NAME"; then
        echo "桥接服务: 运行中"
    else
        echo "桥接服务: 未运行"
    fi
    echo "本机 TCP: 127.0.0.1:${local_port} → WARP SOCKS5 → [${remote_ip}]:${remote_port}"
    echo "Surge: 保留原有 Snell，新增一条 SS2022 策略（沿用原加密算法/密钥）："
    echo "SS2022-WARP = ss, 127.0.0.1, ${local_port}, encrypt-method=<原方法>, password=<原密钥>, underlying-proxy=<Snell策略名>, udp-relay=false"
    echo "[警告] 只有使用 underlying-proxy=Snell 的 SS2022-WARP 策略才可连接此 VPS 本地端口。"
    echo "[范围] 仅 TCP；原 Snell 和原 SS2022 配置均不修改。"
}

snell_warp_bridge_remove() {
    if ! snell_warp_bridge_owned; then
        echo "STOP: 不属于本工具箱的服务，拒绝删除。"
        return 1
    fi
    service_disable_now "$SNELL_WARP_BRIDGE_SERVICE_NAME"
    rm -f -- "$SNELL_WARP_BRIDGE_CONF" "$SNELL_WARP_BRIDGE_SERVICE" "$SNELL_WARP_BRIDGE_MARKER"
    rmdir "$SNELL_WARP_BRIDGE_CONF_DIR" 2>/dev/null || true
    service_daemon_reload || true
    echo "✔ 独立 TCP 桥接已删除；没有修改 Snell/WARP/SS2022。"
}

snell_warp_bridge_deploy() {
    local remote_ip remote_port local_port warp_port candidate
    [[ "$PLATFORM_INIT" == "systemd" ]] || {
        echo "STOP: 当前只支持 Debian/Ubuntu + systemd。"; return 1;
    }
    [[ -f "$SNELL_CONF" ]] && service_is_active snell-v5 || {
        echo "STOP: Snell v5 前置尚未运行。"; return 1;
    }
    [[ -x "$SINGBOX_BIN" ]] || {
        echo "STOP: 缺少 sing-box 核心。不会安装或覆盖已有代理核心。"; return 1;
    }
    if [[ -e "$SNELL_WARP_BRIDGE_CONF" || -e "$SNELL_WARP_BRIDGE_SERVICE" ||
          -e "$SNELL_WARP_BRIDGE_MARKER" || -e "$SNELL_WARP_BRIDGE_CONF_DIR" ]]; then
        echo "STOP: 桥接文件或同名服务已存在，为保护现有资源拒绝覆盖。"
        snell_warp_bridge_show
        return 1
    fi
    warp_proxy_ready && warp_family_allowed ipv6 && warp_test_family ipv6 >/dev/null 2>&1 || {
        echo "STOP: WARP IPv6 Local Proxy 未就绪。"; return 1;
    }
    warp_port=$(warp_proxy_port)
    read -rp "SS2022 落地 IPv6（不含方括号）: " remote_ip || return 1
    [[ "$remote_ip" =~ ^[0-9a-fA-F:]+$ && "$remote_ip" == *:* ]] || {
        echo "STOP: 不是 IPv6 地址。"; return 1;
    }
    read -rp "SS2022 落地 TCP 端口 [10000]: " remote_port || return 1
    remote_port=${remote_port:-10000}
    validate_port_number "$remote_port" || { echo "STOP: 端口不合法。"; return 1; }
    read -rp "本地仅回环监听 TCP 端口 [16001]: " local_port || return 1
    local_port=${local_port:-16001}
    validate_port_number "$local_port" || { echo "STOP: 端口不合法。"; return 1; }
    if ss -H -ltn 2>/dev/null | awk -v p=":$local_port" '$4 ~ p"$" {found=1} END{exit !found}'; then
        echo "STOP: 本地端口被占用，未修改任何服务。"; return 1
    fi
    ensure_singbox_user || return 1
    install -d -o root -g "$SINGBOX_GROUP" -m 750 "$SNELL_WARP_BRIDGE_CONF_DIR" || return 1
    candidate=$(mktemp "$SNELL_WARP_BRIDGE_CONF_DIR/.candidate.XXXXXX") || return 1
    if ! snell_warp_bridge_config_json "$local_port" "$remote_ip" "$remote_port" "$warp_port" > "$candidate" ||
       ! "$SINGBOX_BIN" check -c "$candidate"; then
        rm -f -- "$candidate"
        rmdir "$SNELL_WARP_BRIDGE_CONF_DIR" 2>/dev/null || true
        echo "STOP: 新桥接 sing-box 配置校验失败，没有修改旧服务。"
        return 1
    fi
    if ! chown root:"$SINGBOX_GROUP" "$candidate" || ! chmod 640 "$candidate" ||
       ! mv -- "$candidate" "$SNELL_WARP_BRIDGE_CONF"; then
        rm -f -- "$candidate" "$SNELL_WARP_BRIDGE_CONF"
        rmdir "$SNELL_WARP_BRIDGE_CONF_DIR" 2>/dev/null || true
        echo "STOP: 候选配置写入失败。"; return 1
    fi
    cat > "$SNELL_WARP_BRIDGE_SERVICE" <<SERVICE
[Unit]
Description=vps-bootstrap Snell-WARP IPv6 loopback TCP bridge
After=network-online.target warp-svc.service
Wants=network-online.target
[Service]
Type=simple
User=sing-box
Group=sing-box
ExecStart=${SINGBOX_BIN} run -c ${SNELL_WARP_BRIDGE_CONF}
Restart=on-failure
RestartSec=5s
NoNewPrivileges=true
PrivateTmp=true
ProtectHome=true
ProtectSystem=strict
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK
[Install]
WantedBy=multi-user.target
SERVICE
    chmod 644 "$SNELL_WARP_BRIDGE_SERVICE" || return 1
    printf 'v1\n' > "$SNELL_WARP_BRIDGE_MARKER"
    chmod 600 "$SNELL_WARP_BRIDGE_MARKER"
    if ! service_daemon_reload || ! service_enable_now "$SNELL_WARP_BRIDGE_SERVICE_NAME"; then
        echo "STOP: 新桥接服务启动失败，回滚独立资源。"
        snell_warp_bridge_remove || true
        return 1
    fi
    sleep 1
    if ! service_is_active "$SNELL_WARP_BRIDGE_SERVICE_NAME" ||
       ! ss -H -ltn 2>/dev/null | awk -v p=":$local_port" '$4 ~ p"$" {found=1} END{exit !found}'; then
        echo "STOP: 桥接未保持监听，回滚独立资源。"
        snell_warp_bridge_remove || true
        return 1
    fi
    snell_warp_bridge_show
    echo "[验收] 请在 Surge 对新增 TCP 链式 SS2022 节点进行实测。"
}

snell_warp_bridge_menu() {
    local choice
    while true; do
        echo "══════ Snell v5 → WARP IPv6 TCP 桥接 ══════"
        echo "旧版按落地 IP/端口绑定，已由菜单 16 的 Snell 通用 IPv6 出站取代。"
        echo "1. 查看旧版桥接及 Surge 配置"
        echo "2. 卸载旧版桥接"
        echo "0. 返回"
        read -rp "请选择 [0-2]: " choice || return
        case "$choice" in
            1) snell_warp_bridge_show; pause ;;
            2) read -rp "确认仅删除旧版桥接？[y/N]: " choice
               [[ "$choice" =~ ^[Yy]$ ]] && snell_warp_bridge_remove
               pause ;;
            0) return ;;
            *) echo "输入无效" ;;
        esac
    done
}


# Snell-specific IPv6 TCP path via WARP Local SOCKS5. No global auto_route.
snell_warp_uid_config_json() {
    local warp_port="$1"
    jq -n --argjson port "$warp_port" '{
      log:{level:"warn"},
      inbounds:[{type:"tun",tag:"snell-warp-in",interface_name:"swipv6tun",
        address:["fd7e:5e11:2022::1/64"],mtu:1400,
        auto_route:false,auto_redirect:false,stack:"system"}],
      outbounds:[{type:"socks",tag:"warp-v6",server:"127.0.0.1",
        server_port:$port,version:"5",network:"tcp"}],
      route:{final:"warp-v6"}}'
}

snell_warp_uid_owned() {
    [[ -f "$SNELL_WARP_UID_MARKER" && -f "$SNELL_WARP_UID_SERVICE" ]] &&
        grep -Fq "ExecStart=$SINGBOX_BIN run -c $SNELL_WARP_UID_CONF" "$SNELL_WARP_UID_SERVICE"
}

snell_warp_uid_show() {
    echo "===== Snell v5 → WARP 专用 IPv6 TCP 出站 ====="
    if ! snell_warp_uid_owned; then
        echo "状态: 未部署"; return 0
    fi
    if service_is_active "$SNELL_WARP_UID_SERVICE_NAME"; then
        echo "独立 TUN: RUNNING"
    else
        echo "独立 TUN: NOT_RUNNING"
    fi
    echo "仅匹配 Snell UID 的公网 IPv6 TCP，其他流量保持原状。"
    echo "WARP: 127.0.0.1:$(warp_proxy_port)"
    ip -6 rule show 2>/dev/null | grep '^16381:' || true
    ip -6 route show table 16381 2>/dev/null || true
    sed -nE '/^[[:space:]]*ipv6[[:space:]]*=/p' "$SNELL_CONF" 2>/dev/null | head -1
    echo "Surge 不需要配置专属桥接端口；IPv6 UDP/QUIC 不支持。"
}

snell_warp_uid_restore() {
    local expected actual
    [[ -f "$SNELL_WARP_UID_BACKUP" ]] || return 0
    if [[ ! -f "$SNELL_WARP_UID_ACTIVE_SHA" ]]; then
        # Interrupted during install: never discard a valid original backup.
        # If Snell is still byte-identical, no restart or restore is needed.
        if cmp -s "$SNELL_WARP_UID_BACKUP" "$SNELL_CONF"; then
            rm -f "$SNELL_WARP_UID_BACKUP"
            return 0
        fi
        # Otherwise accept ONLY the deterministic ipv6=false -> true candidate.
        # Reject later user edits even when the active checksum was never written.
        expected=$(sed -E 's/^([[:space:]]*ipv6[[:space:]]*=[[:space:]]*)false([[:space:]]*)$/\1true\2/' "$SNELL_WARP_UID_BACKUP" | sha256sum | awk '{print $1}')
        actual=$(sha256sum "$SNELL_CONF" | awk '{print $1}')
        [[ "$expected" == "$actual" ]] || {
            echo "STOP: Snell 当前配置与原始备份和安装候选均不同，拒绝覆盖。"
            return 1
        }
        printf '%s\n' "$expected" > "$SNELL_WARP_UID_ACTIVE_SHA"
        chmod 600 "$SNELL_WARP_UID_ACTIVE_SHA"
    fi
    expected=$(cat "$SNELL_WARP_UID_ACTIVE_SHA")
    actual=$(sha256sum "$SNELL_CONF" | awk '{print $1}')
    [[ "$actual" == "$expected" ]] || {
        echo "STOP: Snell 已被后续修改，拒绝覆盖；备份保留在 $SNELL_WARP_UID_BACKUP。"
        return 1
    }
    cp -a "$SNELL_WARP_UID_BACKUP" "$SNELL_CONF" || return 1
    if ! service_restart snell-v5 || ! service_is_active snell-v5; then
        echo "STOP: Snell 原配置已写回，但服务未恢复；独立出站保持运行供人工检查。"
        return 1
    fi
    rm -f "$SNELL_WARP_UID_BACKUP" "$SNELL_WARP_UID_ACTIVE_SHA"
}

snell_warp_uid_remove() {
    snell_warp_uid_owned || { echo "STOP: 未托管的服务不允许删除。"; return 1; }
    snell_warp_uid_restore || return 1
    service_disable_now "$SNELL_WARP_UID_SERVICE_NAME"
    service_is_active "$SNELL_WARP_UID_SERVICE_NAME" && {
        echo "STOP: 独立服务未成功停止。"; return 1;
    }
    # Preserve ownership evidence if systemd's scoped ExecStopPost cleanup failed.
    # Never remove a rule or route belonging to another owner.
    local uid current_rule
    uid=$(id -u snell 2>/dev/null) || uid=""
    current_rule=$(ip -6 rule show 2>/dev/null | grep '^16381:' || true)
    if [[ -n "$current_rule" && -n "$uid" &&
          "$current_rule" == *"uidrange $uid-$uid"* &&
          "$current_rule" == *"ipproto tcp"* ]]; then
        ip -6 rule del pref 16381 uidrange "$uid-$uid" ipproto tcp             to 2000::/3 lookup 16381 >/dev/null 2>&1 || true
    fi
    if ip -6 route show table 16381 2>/dev/null | grep -Eq '^2000::/3 dev swipv6tun([[:space:]]|$)'; then
        ip -6 route del 2000::/3 dev swipv6tun table 16381 >/dev/null 2>&1 || true
    fi
    if ip -6 rule show 2>/dev/null | grep -q '^16381:' ||
       [[ -n "$(ip -6 route show table 16381 2>/dev/null)" ]]; then
        echo "STOP: 专用策略路由仍有残留；保留 ownership 和服务文件供排查。"
        return 1
    fi
    rm -f "$SNELL_WARP_UID_CONF" "$SNELL_WARP_UID_SERVICE" "$SNELL_WARP_UID_MARKER"
    rmdir "$SNELL_WARP_UID_DIR" 2>/dev/null || true
    service_daemon_reload || true
    echo "PASS: Snell 专用 IPv6 出站及策略路由已卸载。"
}

snell_warp_uid_deploy() {
    local uid warp_port flag confirm="" candidate="" ipbin="" snell_temp="" sha=""
    [[ "$PLATFORM_INIT" == "systemd" ]] || {
        echo "STOP: 仅支持 Debian/Ubuntu systemd。"; return 1;
    }
    snell_is_project_managed && service_is_active snell-v5 &&
        [[ -f "$SNELL_CONF" && -x "$SINGBOX_BIN" ]] || {
        echo "STOP: 需要本工具箱管理的运行中 Snell v5 与现有 sing-box 核心。"; return 1;
    }
    command -v ip >/dev/null && command -v jq >/dev/null &&
        [[ -c /dev/net/tun ]] || {
        echo "STOP: 缺少 ip、jq 或 /dev/net/tun。"; return 1;
    }
    uid=$(id -u snell 2>/dev/null) || return 1
    [[ "$uid" =~ ^[0-9]+$ && "$uid" -gt 0 ]] || return 1
    [[ "$(systemctl show snell-v5 -p User --value 2>/dev/null)" == snell ]] || {
        echo "STOP: Snell 服务 User 不是 snell，不能安全隔离路由。"; return 1;
    }
    [[ "$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6 2>/dev/null)" == 0 ]] || {
        echo "STOP: 系统禁用了 IPv6，不修改 sysctl。"; return 1;
    }
    if [[ -e "$SNELL_WARP_UID_DIR" || -e "$SNELL_WARP_UID_SERVICE" ||
          -e "$SNELL_WARP_UID_MARKER" ]] ||
       ip link show dev swipv6tun >/dev/null 2>&1 ||
       ip -6 rule show | grep -q '^16381:' ||
       [[ -n "$(ip -6 route show table 16381)" ]]; then
        echo "STOP: 服务/TUN/策略路由表已存在，不覆盖。"; return 1;
    fi
    warp_proxy_ready && warp_family_allowed ipv6 &&
        warp_test_family ipv6 >/dev/null 2>&1 || {
        echo "STOP: WARP IPv6 SOCKS5 不可用。"; return 1;
    }
    flag=$(sed -nE 's/^[[:space:]]*ipv6[[:space:]]*=[[:space:]]*(true|false)[[:space:]]*$/\1/p' "$SNELL_CONF" | head -1)
    [[ "$flag" == true || "$flag" == false ]] || {
        echo "STOP: Snell ipv6 配置不可识别。"; return 1;
    }
    echo "范围: Snell UID $uid 的公网 IPv6 TCP → WARP，IPv4/SSH/其他服务不变。"
    [[ "$flag" == false ]] && echo "Snell ipv6=false：会备份原配置并重启 Snell 一次，现有连接可能短暂中断。"
    read -rp "确认部署并接受可能的短暂断连？输入 YES: " confirm || return 1
    [[ "$confirm" == YES ]] || { echo "已取消。"; return 0; }

    warp_port=$(warp_proxy_port)
    ipbin=$(command -v ip)
    install -d -m 700 "$SNELL_WARP_UID_DIR" || return 1
    candidate=$(mktemp "$SNELL_WARP_UID_DIR/.new.XXXXXX") || return 1
    if ! snell_warp_uid_config_json "$warp_port" > "$candidate" ||
       ! "$SINGBOX_BIN" check -c "$candidate"; then
        rm -f "$candidate"; rmdir "$SNELL_WARP_UID_DIR" 2>/dev/null || true
        echo "STOP: sing-box 配置校验失败，未改现有服务。"; return 1;
    fi
    mv "$candidate" "$SNELL_WARP_UID_CONF" || return 1
    chmod 600 "$SNELL_WARP_UID_CONF"
    cat > "$SNELL_WARP_UID_SERVICE" <<SERVICE
[Unit]
Description=vps-bootstrap Snell UID-scoped WARP IPv6 TCP egress
After=network-online.target warp-svc.service snell-v5.service
Wants=network-online.target
[Service]
Type=exec
ExecStart=$SINGBOX_BIN run -c $SNELL_WARP_UID_CONF
ExecStartPost=/usr/bin/timeout 10 /bin/sh -c 'until $ipbin link show dev swipv6tun >/dev/null 2>&1; do sleep 0.2; done'
ExecStartPost=$ipbin -6 route add 2000::/3 dev swipv6tun table 16381
ExecStartPost=$ipbin -6 rule add pref 16381 uidrange $uid-$uid ipproto tcp to 2000::/3 lookup 16381
ExecStopPost=-$ipbin -6 rule del pref 16381 uidrange $uid-$uid ipproto tcp to 2000::/3 lookup 16381
ExecStopPost=-$ipbin -6 route del 2000::/3 dev swipv6tun table 16381
Restart=on-failure
RestartSec=5s
NoNewPrivileges=true
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_RAW
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_RAW
[Install]
WantedBy=multi-user.target
SERVICE
    chmod 644 "$SNELL_WARP_UID_SERVICE"
    printf 'v1\n' > "$SNELL_WARP_UID_MARKER"
    chmod 600 "$SNELL_WARP_UID_MARKER"
    if ! service_daemon_reload ||
       ! service_enable_now "$SNELL_WARP_UID_SERVICE_NAME" ||
       ! service_is_active "$SNELL_WARP_UID_SERVICE_NAME" ||
       ! ip -6 rule show | grep -q '^16381:' ||
       ! ip -6 route show table 16381 | grep -Fq 'dev swipv6tun'; then
        echo "STOP: 独立 TUN 未启动，自动回滚。"
        snell_warp_uid_remove || true
        return 1
    fi
    # Verify kernel policy routing really resolves Snell's IPv6 TCP via this TUN.
    # A failed lookup is not success even if the rule/table merely exist.
    local snell_route other_route
    snell_route=$(ip -6 route get 2606:4700:4700::1111 uid "$uid" ipproto tcp 2>&1) || snell_route=""
    other_route=$(ip -6 route get 2606:4700:4700::1111 uid 0 ipproto tcp 2>&1) || other_route=""
    if [[ "$snell_route" != *"dev swipv6tun"* ||
          "$other_route" == *"dev swipv6tun"* ]]; then
        echo "STOP: 内核 UID 路由隔离验收失败，清理独立 TUN；Snell 原配置未动。"
        snell_warp_uid_remove || true
        return 1
    fi
    if [[ "$flag" == false ]]; then
        if ! cp -a "$SNELL_CONF" "$SNELL_WARP_UID_BACKUP"; then
            snell_warp_uid_remove || true; return 1
        fi
        snell_temp=$(mktemp "$SNELL_CONF.swipv6.XXXXXX") || {
            snell_warp_uid_remove || true; return 1;
        }
        sed -E 's/^([[:space:]]*ipv6[[:space:]]*=[[:space:]]*)false([[:space:]]*)$/\1true\2/'             "$SNELL_CONF" > "$snell_temp"
        chown --reference="$SNELL_CONF" "$snell_temp"
        chmod --reference="$SNELL_CONF" "$snell_temp"
        mv "$snell_temp" "$SNELL_CONF"
        sha=$(sha256sum "$SNELL_CONF" | awk '{print $1}')
        printf '%s\n' "$sha" > "$SNELL_WARP_UID_ACTIVE_SHA"
        chmod 600 "$SNELL_WARP_UID_ACTIVE_SHA"
        if ! service_restart snell-v5 || ! service_is_active snell-v5; then
            echo "STOP: Snell 重启失败，自动恢复原配置与路由。"
            snell_warp_uid_remove || true
            return 1
        fi
    fi
    snell_warp_uid_show
    echo "PASS: 出站策略已生效。请在 Surge 用原 Snell 链式测试多个 IPv6 TCP 落地。"
    echo "注意：这是配置与路由验收，不代表 Surge 实际链式已验证。"
}

snell_warp_uid_menu() {
    local choice=""
    while true; do
        echo "════ Snell 专用 WARP IPv6 TCP 自动出站（所有落地）════"
        echo "1. 部署（必要时重启 Snell 一次）"
        echo "2. 查看状态与路由"
        echo "3. 卸载并恢复原 Snell 配置"
        echo "0. 返回"
        read -rp "请选择 [0-3]: " choice || return 0
        case "$choice" in
            1) snell_warp_uid_deploy; pause ;;
            2) snell_warp_uid_show; pause ;;
            3) read -rp "确定卸载？输入 YES: " choice
               [[ "$choice" == YES ]] && snell_warp_uid_remove
               pause ;;
            0) return ;;
            *) echo "无效输入" ;;
        esac
    done
}

protocol_operations_management() {
    while true; do
        clear
        echo -e "${CYAN}════════════════════ 协议运维管理 ════════════════════${PLAIN}"
        echo "  1. 查看全部服务状态与监听端口"
        echo "  2. 查看 sing-box 实时日志"
        echo "  3. 查看 ss2022-xray 实时日志"
        echo "  4. 查看 Snell v5 实时日志"
        echo "  5. 查看 Realm 转发实时日志"
        echo "  6. 重启 sing-box"
        echo "  7. 重启 ss2022-xray"
        echo "  8. 重启 Snell v5"
        echo "  9. 重启 Realm 转发"
        echo " 10. 查看 IPv6 Keepalive 状态"
        echo " 11. 查看 Snell v6 日志"
        echo " 12. 重启 Snell v6"
        echo " 13. 查看 HY2 日志"
        echo " 14. 重启 HY2"
        echo " 15. 旧版 Snell 固定落地桥接（仅维护/卸载）"
        echo " 16. Snell 专用 WARP IPv6 TCP 自动出站（推荐）"
        echo "  0. 返回"
        echo -e "${CYAN}═══════════════════════════════════════════════════════${PLAIN}"
        read -rp "请选择 [0-16]: " c
        case "$c" in
            1) show_service_status; pause ;;
            2) follow_service_log sing-box ;;
            3) follow_service_log "$XRAY_SERVICE_NAME" ;;
            4) follow_service_log snell-v5 ;;
            5) follow_service_log "$REALM_SERVICE_NAME" ;;
            6) restart_service_safe sing-box "sing-box"; pause ;;
            7) restart_xray_safe; pause ;;
            8) restart_service_safe snell-v5 "Snell v5"; pause ;;
            9) restart_service_safe "$REALM_SERVICE_NAME" "Realm 转发"; pause ;;
            11) follow_service_log "$SNELL6_SERVICE_NAME" ;;
            12) restart_service_safe "$SNELL6_SERVICE_NAME" "Snell v6"; pause ;;
            13) follow_service_log "$HY2_SERVICE_NAME" ;;
            15) snell_warp_bridge_menu ;;
            16) snell_warp_uid_menu ;;
            14) if [[ -f "$HY2_CONF" && -f "$HY2_MANAGED_MARKER" ]]; then
                    restart_service_safe "$HY2_SERVICE_NAME" "HY2"
                else
                    echo "[提示] HY2 尚未部署，不能通过重启创建节点。"
                fi
                pause ;;
            10)
                if service_is_active "$(keepalive_service_name)"; then
                    echo "IPv6 Keepalive: Running"
                    service_status_output "$(keepalive_service_name)" 2>/dev/null || true
                else
                    echo "IPv6 Keepalive: 未运行"
                fi
                pause
                ;;
            0) return ;;
            *) sleep 1 ;;
        esac
    done
}

main() {
    check_root
    detect_platform || exit 1
    if platform_is_alpine; then
        echo "[v1.9.0] 已检测到 Alpine / OpenRC；核心协议、服务管理、服务器工具与测试已接入稳定支持范围。"
        echo "[提示] Snell v5 官方二进制与 Cloudflare WARP 官方客户端暂不在 Alpine 开放。"
    fi

    # 兼容旧安装：已有 local-dns 缺少 prefer_go:true 时执行一次安全迁移。
    # 失败不会覆盖旧配置，也不会阻断管理面板。
    migrate_singbox_local_dns_prefer_go || true

    while true; do
        show_dashboard
        echo "  1. 协议管理"
        echo "  2. 分流管理"
        echo "  3. 端口转发（Realm）"
        echo "  4. 查看当前节点参数与客户端配置"
        echo "  5. 协议运维管理"
        echo "  6. 组件版本管理"
        echo "  - - - - - - - - - - - - - - - -"
        echo "  7. 服务器管理工具"
        echo "  8. 服务器测试管理"
        echo "  - - - - - - - - - - - - - - - -"
        echo "  9. 检查脚本更新"
        echo -e "${RED} 10. 完全卸载脚本${PLAIN}"
        echo "  0. 退出管理面板"
        echo -e "${CYAN}═════════════════════════════════════════════════════════════════${PLAIN}"
        read -rp "请输入选项编号 [0-10]: " choice

        case "$choice" in
            1) protocol_management ;;
            2) routing_management ;;
            3) forwarding_management ;;
            4) view_config_menu ;;
            5) protocol_operations_management ;;
            6) component_version_management ;;
            7) server_management_tools ;;
            8) server_test_management ;;
            9) check_script_update ;;
            10) full_uninstall ;;
            0)
                echo "已安全退出。随时输入 ss2022 唤出！"
                exit 0
                ;;
            *)
                echo -e "${RED}请输入有效编号！${PLAIN}"
                sleep 1
                ;;
        esac
    done
} 

# CI / smoke test can load the function library without entering the interactive UI.
# Normal users never need to set this variable.
if [[ "${SS2022_LIB_ONLY:-0}" != "1" ]]; then
    case "${1:-}" in
        --reality-check|--reality-verify)
            check_root
            detect_platform || exit 1
            if [[ "$1" == --reality-check ]]; then
                reality_fallback_menu
            else
                reality_fallback_verify
            fi
            ;;
        *) main ;;
    esac
fi

