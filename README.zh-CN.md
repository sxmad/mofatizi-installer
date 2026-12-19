# mofatizi-installer

[简体中文](README.zh-CN.md) · [English](README.md)

[安装](#一键安装) · [密码与二维码](#密码与二维码) · [自检与改端口](#自检与改端口) · [重装](#重装) · [卸载](#卸载)

## 一键安装

使用带 systemd 的 x86_64 Debian 或 Ubuntu。Trojan / HY2 需将域名 A 记录指向 VM。这两个协议需在云端及主机防火墙放行 TCP 80（证书签发和续期）及所用端口（Trojan TCP 443、HY2 UDP 443）。

GCP 的“允许 HTTPS 流量”只放行 TCP 443。HY2 需单独放行 UDP 443，选用 8443 时放行 UDP 8443。

任选一条，替换域名、邮箱和示例密码。保留 `--` 后的空格。

**只装 VLESS + REALITY + Vision（TCP 443）**

域名或公网 IPv4 均可，无需邮箱或 TCP 80。若 TCP 443 已被占用，可追加 `--port 8443` 并放行 TCP 8443。安装后在小火箭扫码。

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- vless proxy.example.com
```

**三个协议一起装，跳过已有配置**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- all proxy.example.com you@example.com --with-vless
```

全新三装使用 Trojan TCP 443、HY2 UDP 443、VLESS TCP 8443，需另放行 TCP 8443。补装时会保留已装服务，自动错开两个 TCP 端口。可加 `--vless-port 9443` 指定端口。`--add-pass` 仅用于 Trojan 和 HY2，VLESS 自动生成 UUID，可加 `--add-uuid "旧UUID1,旧UUID2"`。

**Trojan + HY2，跳过已有配置**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- all proxy.example.com you@example.com
```

**只装 Trojan（TCP 443）**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- trojan proxy.example.com you@example.com
```

**只装 HY2（UDP 443）**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- hy2 proxy.example.com you@example.com
```

<details>
<summary>导入旧密码和使用 8443 端口</summary>

**只装 HY2，使用 UDP 8443 并导入旧密码**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- hy2 proxy.example.com you@example.com --port 8443 --add-pass "001234,abc789"
```

**双装，使用 TCP 443 和 UDP 8443，为新装的协议导入旧密码**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- all proxy.example.com you@example.com --hy2-port 8443 --add-pass "001234,abc789"
```

两个协议可以共用域名和 443 端口。双装可追加 `--trojan-port 443` 或 `--hy2-domain hy.example.com`。单装用 `--port 8443`。省略 `--` 后的所有参数可打开菜单。

</details>

## 密码与二维码

Trojan 和 HY2 新装时各生成一个独立的 16 位随机密码。可加 `--add-pass "001234,abc789"` 保留旧密码（6–128 位，允许英文字母、数字及 `._-`，保留前导零）。明文参数可能进入命令历史。也可改用 `--password-file /root/passwords.txt`，每行一个，权限设为 `600`。

**只给 Trojan 追加密码，自动去重**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- add-password trojan --add-pass "xyz789"
```

**只给 HY2 追加密码，自动去重**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- add-password hy2 --add-pass "xyz789"
```

两个协议都已安装时，将 `add-password hy2` 换成 `add-password all` 可同时追加。

**刷新全部 Shadowrocket 链接和二维码**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- passwords all
```

将 `passwords all` 的 `all` 换成 `trojan`、`hy2` 或 `vless` 可只查看一个协议。

- **VLESS** 的配置在 `/etc/vless/config.json`。运行 `sudo vless add-user` 新增用户，`sudo vless links` 查看二维码，`sudo vless check` 自检，`sudo vless --port 9443` 改端口，`sudo vless reinstall --yes` 保留密钥重装。[用户管理、迁移和离线安装](https://github.com/sxmad/vless-installer/blob/main/README.zh-CN.md)。
- **Trojan** 的汇总文件为 `/root/trojan-域名.txt`。替换或删除密码时，编辑 `/etc/trojan/server.json` 的 `password` 字符串数组，执行 `sudo systemctl restart trojan`。
- **HY2** 的汇总文件为 `/root/hysteria2-域名.txt`。有多个密码时编辑 `/etc/hysteria/passwords.txt`，每行一个，下次认证时生效。只有一个密码时，编辑 `/etc/hysteria/config.yaml` 后执行 `sudo systemctl restart hysteria-server`。

链接和二维码的节点备注只用绑定域名（如 `hk0.mofatizi.com`），不加协议、端口或用户编号。不同用户的 PNG 分开保存，手动修改配置后请刷新。

## 自检与改端口

**本机检查服务、监听端口、认证及代理出站**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- check all
```

单独检查可用 `check trojan`、`check hy2` 或 `check vless`。VLESS 自检只验证本机认证和 TLS。公网连通性还需在客户端验证。

**检查手机请求是否到达 Trojan 网页，60 秒内扫码打开**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- check trojan --phone
```

**将 Trojan 改为 TCP 443，保留密码和证书**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- trojan --port 443
```

**将 HY2 改为 UDP 8443，保留密码和证书**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- hy2 --port 8443
```

先放行新端口。单装改回默认端口时用 `--port 443`。改端口会重启运行中的服务，完成后需更新客户端端口或重新扫码。

## 重装

重装时省略密码参数可沿用本安装器管理的密码。显式传入会替换原列表。自定义端口及 `--acme-webroot` 需再次指定。

**重装 Trojan**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- reinstall trojan proxy.example.com you@example.com --yes
```

**重装 HY2 并指定 UDP 8443**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- reinstall hy2 proxy.example.com you@example.com --port 8443 --yes
```

要重装两个协议，将第一条重装命令的 `reinstall trojan` 换成 `reinstall all`。双装时用 `--hy2-port 8443` 指定 HY2 端口。

## 卸载

**先备份要保留的密码和密钥。** `uninstall all` 包括已安装的 VLESS。 卸载会删除服务和配置，不改 DNS 或防火墙。

- VLESS 会删除配置、密钥和导出文件。
- Trojan 会删除安装器备份及当前域名的导出文件。
- HY2 把配置、受管密码及当前域名的导出文件归档到 `/var/backups/hysteria2-installer/`。新装不会自动导入。

配置丢失时，卸载仍能识别安装器的状态记录。将 `--yes` 换成 `--dry-run` 可预览对应操作。

**预览卸载范围，不删除文件**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- uninstall all --dry-run
```

**只卸载 VLESS**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- uninstall vless --yes
```

**只卸载 HY2，保留 Trojan**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- uninstall hy2 --yes
```

**只卸载 Trojan，保留 HY2**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- uninstall trojan --yes
```

**卸载全部已装协议**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- uninstall all --yes
```

## TCP 80 已有网站时

确认网站能从根目录提供 `/.well-known/acme-challenge/` 下的验证文件，再给安装命令加 `--acme-webroot /实际网站根目录`。请保留该路径供后续续期。安装中断时先用 `check all`，修复后只重装失败的协议。
