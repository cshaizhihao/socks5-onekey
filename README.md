# socks5-onekey

一键安装并生成带账号密码认证的 SOCKS5 代理，基于 `dante-server`，适用于 Debian/Ubuntu VPS。

## 一键安装

```bash
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash
```

安装完成后会输出：

- `SOCKS5_HOST`
- `SOCKS5_PORT`
- `SOCKS5_USER`
- `SOCKS5_PASSWORD`
- `SOCKS5_LINK`
- `SOCKS5_URI`

`SOCKS5_LINK` 是可直接复制到支持 SOCKS5 URI 的客户端里的链接，格式类似：

```text
socks5://用户名:密码@服务器IP:端口
```

默认端口是 `1080`，默认用户名是 `socks5proxy`，密码会自动随机生成。

## 常用命令

指定端口：

```bash
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash -s -- --port 10808
```

指定用户名和密码：

```bash
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash -s -- --user myproxy --password 'ChangeThisPassword'
```

只允许你的公网 IP 连接：

```bash
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash -s -- --allow-cidr YOUR_PUBLIC_IP/32
```

查看当前连接信息：

```bash
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash -s -- --show
```

如果是通过一键命令安装，可以直接这样查看：

```bash
sudo awk -F= '/^SOCKS5_/ {print}' /etc/socks5-onekey/credentials
```

卸载：

```bash
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash -s -- --uninstall
```

## 参数

```text
--port PORT              SOCKS5 监听端口，默认 1080
--user USER              认证用户名，默认 socks5proxy
--password PASSWORD      认证密码，默认自动生成
--listen ADDR            监听地址，默认 0.0.0.0
--allow-cidr CIDR        允许连接代理的客户端来源 CIDR，默认 0.0.0.0/0
--host HOST              最终输出连接串里的公网 IP/域名
--external IFACE         出站网卡，默认自动检测
--allow-private-dest     允许代理访问私有/链路本地目标网段
--no-firewall            不修改 active ufw/firewalld 规则
--show                   显示已保存连接信息
--uninstall              卸载本脚本管理的配置
```

## 安全默认值

- 强制 SOCKS5 用户名/密码认证，不创建无认证开放代理。
- 默认阻止代理访问 `127.0.0.0/8`、`10.0.0.0/8`、`172.16.0.0/12`、`192.168.0.0/16`、`169.254.0.0/16`。
- 仅在 `ufw` 或 `firewalld` 已启用时追加端口规则，不主动启用或重置防火墙。
- 凭据保存到 `/etc/socks5-onekey/credentials`，权限为 `600`。

## 服务管理

```bash
sudo systemctl status danted
sudo systemctl restart danted
sudo journalctl -u danted -n 100 --no-pager
```

## 支持系统

- Debian 10+
- Ubuntu 20.04+

当前脚本只支持带 `apt-get` 的 Debian/Ubuntu 系统。
