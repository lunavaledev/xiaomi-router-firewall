# 小米封禁管理

面向小米路由器（OpenWrt）的桌面端防火墙管理工具。通过 SSH / Telnet 连接路由器，可视化管理 IP / 域名封禁、现网 iptables 规则、ARP / 接口、实时连接与公网健康状态。

![封禁列表界面](docs/screenshots/block_list.png)

## 功能概览

| 模块 | 说明 |
| --- | --- |
| **封禁列表** | 管理 IP / 域名目标；生效状态、命中计数、导入导出；同步写入 `/etc/firewall.user` 实现开机持久化 |
| **现网规则** | 查看并编辑路由器当前 iptables 规则（含链名与空链） |
| **ARP / 接口** | 查看 ARP 表与网络接口信息 |
| **实时连接** | 读取 `/proc/net/nf_conntrack`，只读查看活动连接 |
| **运行日志** | 查看应用与远程操作日志 |
| **公网健康** | WAN 口上下行速率与在线时长趋势（ECharts） |
| **基本信息** | 主机、内核、型号、序列号、WAN IP 等快照 |
| **密码推算** | 由设备 SN 推算 SSH / Telnet 初始 root 密码（社区公开算法） |

## 封禁语义

- **FORWARD 双向 DROP**：对目标 IP 在 `FORWARD` 链首插入 `-s` / `-d` DROP，优先于 fw3 自动规则
- **可选 INPUT DROP**：阻断目标主动访问路由器本机服务
- **域名拦截**：按域名字符串匹配 DNS / HTTP / HTTPS 相关流量
- **持久化**：规则写入 `/etc/firewall.user`，随 OpenWrt firewall 启动 / reload 生效

> **说明**：本机 OpenWrt 上实时连接仅支持只读查看；不提供可靠删除单条 `nf_conntrack` 连接的能力。

## 环境要求

- macOS / Windows / Linux（当前以 macOS 桌面端为主）
- [Flutter](https://flutter.dev) 3.51+（项目 SDK：`^3.15.0`）
- 小米路由器已开启 SSH 或 Telnet，并具备可登录的 root 凭据

## 下载安装包

正式版见 [Releases](https://github.com/lunavaledev/xiaomi-router-firewall/releases)：

| 平台 | 产物 |
| --- | --- |
| Windows x64 | `XiaomiRouterFirewall-Setup-x64.exe` |
| macOS Apple Silicon | `XiaomiRouterFirewall-macos-arm64.dmg` |
| Linux amd64 | `XiaomiRouterFirewall_<version>_amd64.deb` |

> macOS 当前为未公证构建：若系统拦截，可右键应用 →「打开」。

## 快速开始

```bash
git clone https://github.com/lunavaledev/xiaomi-router-firewall.git
cd xiaomi-router-firewall
flutter pub get
flutter run -d macos   # 或 windows / linux
```

首次打开后，点击侧栏底部「连接路由器」，填写主机、端口、账号密码与传输方式（SSH / Telnet）。

## 目录结构

```
lib/
  models/           # 快照、规则、封禁目标等数据模型
  services/         # 防火墙、连接跟踪、WAN、SN 密码等业务层
  ui/
    pages/          # 各功能页
    widgets/        # 通用组件与图表
packaging/
  windows/          # Inno Setup → setup.exe
  macos/            # hdiutil → .dmg
  linux/            # dpkg-deb → .deb
assets/
  brand/            # 应用图标
  echarts/          # 公网健康图表脚本
docs/screenshots/   # README 截图
```

## 开发与测试

```bash
flutter analyze
flutter test
```

## 注意事项

1. 本工具会改写路由器防火墙规则，请先确认目标设备与操作范围，避免误封自身管理 IP。
2. SN 密码推算使用社区公开的固件盐值算法，仅用于找回初始 root 密码；若你已修改过密码则无效。
3. 仓库不包含任何个人路由器凭据；连接信息保存在本机偏好设置中。

## License

个人 / 学习用途。使用本工具修改路由器配置的风险由使用者自行承担。
