# AmneziaWG + private web panel

This `awg-only` branch installs **AmneziaWG 3** with **AWG-Easy 3** on a fresh Ubuntu 24.04 x86_64 VPS. Hysteria is not installed. A simple status page is served on TCP/80 unless `--no-web` is used.

## Install

Run as root on a fresh server:

```bash
apt-get update && apt-get install -y git curl
git clone --branch awg-only --single-branch https://github.com/DmitriyKon2221/vps-install-stack.git
cd vps-install-stack
bash install.sh
```

Options: `--host PUBLIC_IPV4`, `--awg-port UDP_PORT` (default `443`), `--no-web`. The server must allow SSH TCP/22 and AWG UDP/443 in its provider firewall. The optional status page needs TCP/80. The private panel listens at `http://10.8.0.1:51821/` and is accessible to the initial Home profile. On machines with less than 1.5 GB RAM and no swap, the installer adds a 1 GiB `/swapfile`.

## Access files

After successful health checks, root-only files appear in `/root/vps-access`:

- `awg-admin.txt` — first Home profile for AmneziaVPN (`vpn://`). Its full tunnel markers are normalized for site split tunneling.
- `panel.txt` — private panel address and password.
- `server.txt` — public IP and ports, without secrets.

For another device, create a separate Home or Guest profile in the panel. Downloaded `vpn://` exports from the panel may need normalization before import to AmneziaVPN:

```bash
python3 fix-amnezia-profile.py source.txt compatible.txt
```

Do not publish these files. The installer generates keys and passwords on the VPS, stores them with root-only permissions, disables AWG-Easy automatic updates, and pins the AWG source revision and container digest. It refuses to overwrite an existing installation. If it fails after making changes, inspect `/root/.vps-install-stack-stage` before retrying.

## Check

```bash
docker inspect -f '{{.State.Health.Status}}' awg-easy-3
systemctl is-active vps-stack-firewall.service
curl -fsS http://10.8.0.1:51821/ >/dev/null
```

The panel is only available while connected to a Home profile. If site split tunneling is set to “only listed addresses through VPN”, add `10.8.0.1/32` to that list to reach the panel.
