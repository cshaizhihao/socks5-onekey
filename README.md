# socks5-onekey

一键安装带账号密码认证的 SOCKS5 代理，支持 Debian/Ubuntu。

## 安装

```bash
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash
```

安装完成后会输出 `SOCKS5_LINK`：

```text
socks5://用户名:密码@服务器IP:端口
```

## 常用

```bash
# 指定端口
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash -s -- --port 10808

# 指定用户名和密码
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash -s -- --user myproxy --password 'ChangeThisPassword'

# 查看连接信息
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash -s -- --show

# 卸载
curl -fsSL https://raw.githubusercontent.com/cshaizhihao/socks5-onekey/main/install.sh | sudo bash -s -- --uninstall
```

## 参数

```text
--port PORT
--user USER
--password PASSWORD
--allow-cidr CIDR
--show
--uninstall
```
