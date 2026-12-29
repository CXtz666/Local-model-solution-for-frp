# 本地模型跨 Harness 通用接入方案

> 目标：让**任意** Harness / 客户端（dsh-go、网页版、桌面端、Claude Code、Codex、
> 任何 OpenAI 兼容客户端）都能稳定调用你台式机上的本地模型，而不必每次手动修证书。

---

## 0. 先理解架构与唯一的难点

```
[台式机]                          [公网]                     [任意客户端]
strata (局域网 API)  ──frp──▶  Sakura 节点  ──?──▶  Harness / 工具
 192.168.x.x:port              终止 TLS + 转发          发起 HTTPS 请求
```

整条链路里，**唯一难的部分是「证书信任」**：

- Sakura 的自动 HTTPS 节点会**自己生成一张自签名证书**（SAN 是 `yd.frp-bar.com`）。
- 这张证书**不在任何系统的信任库里**，所以严格校验的客户端会报
  `连不上 / self-signed / DEPTH_ZERO_SELF_SIGNED_CERT`。
- 你**无法用自己的 CA 去签 Sakura 的证书**（私钥在 Sakura 手里）。

所以「通用」的本质 = **把证书信任做成标准机制**，或者**干脆绕开证书**。

---

## 1. 决策树：选哪条路

| 你的情况 | 推荐方案 | 证书 hassle |
|---|---|---|
| 设备都能装 Tailscale / 同一内网可达 | **方案 A：Tailscale 网格** | ✅ 零 |
| 必须走公网 frp，想要「一次配置、到处能用」 | **方案 B：自建 TLS + 自己的 CA** | ⚠️ 装一次 CA 根证书 |
| 只想让当前这台 dsh-go 先能用（已做） | **方案 C：信任 Sakura 叶子证书** | ❌ 每个运行时手动修 |

**结论：真正通用的是 A 和 B。** C 是 dsh-go 上的应急做法（node 包装器注入
`NODE_EXTRA_CA_CERTS`），它只修了 Node 这一个运行时，换个 Harness 就得重来——所以不通用。

---

## 2. 方案 A：Tailscale 网格（最通用，强烈推荐）

**原理**：让台式机和所有客户端加入同一个私有 WireGuard 网格（Tailnet）。
模型直接通过内网 IP / 域名访问，**应用层不需要任何证书**。

### 步骤
1. 台式机装 Tailscale：`curl -fsSL https://tailscale.com/install.sh | sh`，`tailscale up`
2. 所有 Harness 客户端所在设备也装 Tailscale 并登录同一账户
3. strata 监听局域网地址（或 `0.0.0.0`），frp **可以完全撤掉**
4. 客户端直接访问：`http://<台式机tailscale-ip>:<strata端口>` 或
   `https://<台式机>.tsnet.net`（Tailscale 自带有效证书，用 `tailscale serve`）

### 为什么通用
- 任何 HTTP 客户端都能用，**不挑运行时**（Node/Python/Go/Java/浏览器都行）
- 没有自签名证书问题
- frp、Sakura、证书信任全部消失

> 如果不想装 Tailscale，ZeroTier / 公网 VPN 同理。核心是「让客户端和服务器在同一个
> 私有网络里，用 HTTP 或有效证书访问」。

---

## 3. 方案 B：自建 TLS + 自己的 CA（必须走公网 frp 时）

**原理**：把 TLS 从 Sakura 手里拿回来。
- frp 用 **TCP 隧道**（Sakura 不终止 TLS，只转发字节）
- 在台式机上跑一个**反向代理**（Caddy / nginx），用**你自己的证书**终止 TLS，再转发给 strata
- 这张证书由**你自己的 CA** 签发 → 把 **CA 根证书**装进每个客户端的信任库

**为什么比方案 C 通用**：CA 根证书是** universal 信任锚**。装一次 CA，
Node / Python / Go / curl / Java / 浏览器都能通过标准机制信任它；而方案 C 信任的是
「某一张具体叶子证书」，换个运行时就得重新修。

### 步骤概览
1. 生成自己的 CA（`scripts/make-ca-and-cert.sh`）
2. 用 CA 签一张含隧道域名 SAN 的服务端证书
3. frp 改成 **TCP 隧道**，本地指向反向代理端口
4. 台式机跑 Caddy/nginx，用你的证书终止 TLS，反代到 strata
5. 把 `ca.crt` 装进所有客户端（`scripts/install-ca-trust.sh` 覆盖了主流运行时）
6. 客户端 Base URL 填 `https://<你的域名>:<端口>`

> 详见 `scripts/` 里的两个脚本和 `config/` 里的模板。

---

## 4. 方案 C：信任 Sakura 叶子证书（dsh-go 当前做法，应急用）

dsh-go 上已经做好：`/opt/node/bin/node` 包装器注入
`NODE_EXTRA_CA_CERTS=/root/.dsh/certs/sakura-frp-automatic-tls.crt`。

**局限**：只修 Node。别的 Harness 如果跑在 Python/Go/Java 上，会再次报证书错。
每个运行时的修法见 `scripts/install-ca-trust.sh` 的注释。

**注意**：运行环境更新会替换 `/opt/node`，包装器会被清掉 → 需要重装。

---

## 5. 通用配置要点（不管选哪条路）

- **Base URL**：填到「服务根」，**不要**带 `/v1`（客户端会自己拼 `/v1/chat/completions`）。
  如果客户端要求带，就带上，以它的文档为准。
- **兼容协议**：strata 是 OpenAI 兼容 → 选 **OpenAI**（不要选 Responses）。
- **API Key**：strata 开了鉴权就必须填；公网裸奔反而危险，开了是好事。
- **模型 ID**：用 strata 实际加载的模型名（`获取模型` 能列出来，或手动填）。
- **Host 校验**：strata 若校验 Host 头，把隧道域名加进它的白名单（之前那个 403 bad-host）。

---

## 6. 文件清单

```
local-model-solution/
├── README.md                      ← 本文件
├── LICENSE                        ← MIT 许可证
├── .gitignore                     ← 忽略私钥、临时文件等
├── scripts/
│   ├── make-ca-and-cert.sh        ← 生成 CA + 签服务端证书（方案 B）
│   └── install-ca-trust.sh        ← 把 CA 装进主流运行时信任库
├── config/
│   ├── frpc.toml.example          ← frp 客户端配置模板（TCP 隧道）
│   ├── caddy-config.example       ← Caddy 反代 + 自有证书（方案 B）
│   └── env.template               ← 各运行时环境变量模板
```

---

## 7. 许可证

[MIT License](LICENSE) —— 可免费使用、修改、分发，保留版权声明即可。
