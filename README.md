# mofatizi-installer

[简体中文](README.zh-CN.md) · [English](README.md)

[Install](#install) · [Passwords and QR codes](#passwords-and-qr-codes) · [Checks and ports](#checks-and-port-changes) · [Reinstall](#reinstall) · [Uninstall](#uninstall)

## Install

Use x86_64 Debian or Ubuntu with systemd. For Trojan and HY2, point the domain’s A record at the VM. Allow TCP 80 for certificate issuance and renewal, Trojan TCP 443 and HY2 UDP 443 in cloud and host firewalls.

On GCP, “Allow HTTPS traffic” opens TCP 443. Allow UDP 443 separately for HY2, or UDP 8443 if selected.

Choose one command. Replace the domain, email and example passwords. Keep the space after `--`.

**Install VLESS + REALITY + Vision only (TCP 443)**

Use a DNS name or public IPv4. No email or port 80 required. If TCP 443 is taken, append `--port 8443` and allow TCP 8443. Scan the QR in Shadowrocket.

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- vless proxy.example.com
```

**Install all three, skipping existing configurations**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- all proxy.example.com you@example.com --with-vless
```

A fresh three-service install uses Trojan TCP 443, HY2 UDP 443 and VLESS TCP 8443. Allow TCP 8443 as well. Adding a missing service preserves the existing TCP listener and selects a distinct port. Use `--vless-port 9443` to override the VLESS port. Only Trojan and HY2 receive `--add-pass`. VLESS generates a UUID and accepts `--add-uuid "UUID1,UUID2"`.

**Install Trojan and HY2, skipping existing configurations**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- all proxy.example.com you@example.com
```

**Install Trojan only (TCP 443)**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- trojan proxy.example.com you@example.com
```

**Install HY2 only (UDP 443)**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- hy2 proxy.example.com you@example.com
```

<details>
<summary>Import passwords and use port 8443</summary>

**Install HY2 on UDP 8443 with existing passwords**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- hy2 proxy.example.com you@example.com --port 8443 --add-pass "001234,abc789"
```

**Install both on TCP 443 and UDP 8443 and import passwords into new services**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- all proxy.example.com you@example.com --hy2-port 8443 --add-pass "001234,abc789"
```

TCP and UDP can share the same domain and port number. For `all`, use `--trojan-port 443` or `--hy2-domain hy.example.com` to override defaults. For a single service, use `--port 8443`. Omit everything after `--` for the menu.

</details>

## Passwords and QR codes

Each of Trojan and HY2 generates its own 16-character random password. Use `--add-pass "001234,abc789"` to keep old passwords too (6–128 letters, digits or `._-`, leading zeros preserved). Arguments may appear in shell history. Alternatively, use `--password-file /root/passwords.txt` with one entry per line and mode `600`.

**Append unique passwords to Trojan**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- add-password trojan --add-pass "xyz789"
```

**Append unique passwords to HY2**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- add-password hy2 --add-pass "xyz789"
```

If both services are installed, use `add-password all` in place of `add-password hy2` to append to both.

**Refresh all Shadowrocket links and QR codes**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- passwords all
```

Replace `all` in `passwords all` with `trojan`, `hy2` or `vless` for one service.

- **VLESS** stores its configuration in `/etc/vless/config.json`. Run `sudo vless add-user` for another UUID, `sudo vless links` for QR codes, `sudo vless check` to test, `sudo vless --port 9443` to move or `sudo vless reinstall --yes` to reinstall with the same keys. See [migration and offline installation](https://github.com/sxmad/vless-installer).
- **Trojan** saves links in `/root/trojan-DOMAIN.txt`. To replace or remove passwords, edit the `password` string array in `/etc/trojan/server.json` and run `sudo systemctl restart trojan`.
- **HY2** saves links in `/root/hysteria2-DOMAIN.txt`. Edit `/etc/hysteria/passwords.txt` for multiple passwords, one per line. New logins read the updated list. For a single password edit `/etc/hysteria/config.yaml` and run `sudo systemctl restart hysteria-server`.

Links and QR codes use only the configured hostname as the node label (e.g. `hk0.mofatizi.com`). Each user has a separate PNG. Refresh the exports after manual edits.

## Checks and port changes

**Check local services, listeners, authentication and outbound forwarding**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- check all
```

Use `check trojan`, `check hy2` or `check vless` for one service. The VLESS probe checks local authentication and TLS. Verify public access from a client.

**Check whether a phone reaches the Trojan web page by scanning the code within 60 seconds**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- check trojan --phone
```

**Move Trojan to TCP 443, keeping passwords and certificates**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- trojan --port 443
```

**Move HY2 to UDP 8443, keeping passwords and certificates**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- hy2 --port 8443
```

Allow the new port first. Use `--port 443` to restore the single-service default. A running service restarts when its port changes. Update the client port or scan the new QR code.

## Reinstall

Omit password options on reinstall to reuse managed passwords. Explicit credentials replace the list. Repeat any custom port and `--acme-webroot` options.

**Reinstall Trojan**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- reinstall trojan proxy.example.com you@example.com --yes
```

**Reinstall HY2 on UDP 8443**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- reinstall hy2 proxy.example.com you@example.com --port 8443 --yes
```

For both services replace `reinstall trojan` with `reinstall all`. Use `--hy2-port 8443` to select UDP 8443.

## Uninstall

**Back up passwords and keys first.** `uninstall all` includes installed VLESS. Removal deletes the service and configuration and leaves DNS and firewall rules unchanged.

- VLESS deletes its configuration, keys and exports.
- Trojan deletes installer backups and current-domain exports.
- HY2 archives configuration, managed credentials and current-domain exports in `/var/backups/hysteria2-installer/`. Fresh installs do not import them.

Uninstall recognizes saved installer state even when a configuration is missing. Replace `--yes` with `--dry-run` to preview the selected removal.

**Preview removal without deleting files**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- uninstall all --dry-run
```

**Remove VLESS only**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- uninstall vless --yes
```

**Remove HY2 only and keep Trojan**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- uninstall hy2 --yes
```

**Remove Trojan only and keep HY2**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- uninstall trojan --yes
```

**Remove all installed services**

```bash
curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- uninstall all --yes
```

## Existing HTTP server on port 80

Serve `/.well-known/acme-challenge/` from the existing site root and append `--acme-webroot /path/to/site` to the install command. Keep this route available for renewal. After a partial installation run `check all`, fix the cause and reinstall only the affected service.
