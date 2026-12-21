#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

# Install only on a clean Ubuntu 24.04 VPS. No server addresses or credentials
# are stored in this repository. The first Home peer and all passwords are new.
AWG_REVISION=930dc6021024db9c8bbda7d92944aa9fef7baf3c
AWG_IMAGE=ghcr.io/alexsemenovru/awg-easy-3@sha256:4a218ff42b401fd84a25c576090a42d52e204d8f3b4fd530ec352021580199ec
AWG_PORT=443
PANEL_PORT=51821
PUBLIC_IP=
NO_WEB=0
STATE_DIR=/opt/vps-install-stack
AWG_DIR=/opt/awg-easy-3-panel
ACCESS_DIR=/root/vps-access
STAGE_DIR=/root/.vps-install-stack-stage

usage() {
  cat <<'EOF'
Usage: sudo bash install.sh [--host PUBLIC_IPV4] [--awg-port UDP_PORT]
                            [--no-web]

Ubuntu 24.04, x86_64. Installs AWG-Easy 3 and a private panel.
Run on a fresh VPS. Provider firewall must permit AWG UDP, SSH and
optionally TCP/80. Credentials appear only in /root/vps-access after success.
EOF
}
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
log() { printf '[stack] %s\n' "$*"; }
valid_port() { [[ $1 =~ ^[0-9]+$ ]] && (( 1 <= 10#$1 && 10#$1 <= 65535 )); }
valid_ipv4() {
  local part
  [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  IFS=. read -r -a parts <<< "$1"
  for part in "${parts[@]}"; do (( 10#$part <= 255 )) || return 1; done
  [[ $1 != 0.0.0.0 && $1 != 255.255.255.255 ]]
}

while (($#)); do
  case "$1" in
    --host|--awg-port)
      (($# >= 2)) || die "$1 requires a value"
      case "$1" in
        --host) PUBLIC_IP=$2 ;;
        --awg-port) AWG_PORT=$2 ;;
      esac
      shift 2 ;;
    --no-web) NO_WEB=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

[[ $(id -u) == 0 ]] || die 'run as root'
[[ $(uname -m) == x86_64 ]] || die 'x86_64 is required'
# shellcheck disable=SC1091
. /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 ]] || die 'Ubuntu 24.04 is required'
valid_port "$AWG_PORT" || die 'invalid AWG port'
[[ ! -e $ACCESS_DIR && ! -e $AWG_DIR && ! -e $STATE_DIR ]] || die 'an installation or access directory already exists'
[[ ! -e /etc/awg-easy-3-install-dir && ! -e /etc/hysteria/config.yaml ]] || die 'AWG-Easy or Hysteria already exists'
[[ ! -e /etc/nftables-vps-stack.conf && ! -e /etc/systemd/system/vps-stack-firewall.service ]] || die 'stack firewall already exists'
[[ ! -e /sys/class/net/awg0 ]] || die 'AWG network interface already exists'
command -v ss >/dev/null || die 'iproute2/ss is required on the base image'
ss -H -lun | awk '{print $4}' | grep -Eq ":${AWG_PORT}$" && die 'a requested UDP port is occupied'
[[ $NO_WEB == 1 ]] || { ss -H -ltn | awk '{print $4}' | grep -Eq ':80$' && die 'TCP/80 is occupied; use --no-web'; }
command -v curl >/dev/null || die 'curl is required on the base image; install it or pass --host after installing it'

if [[ -z $PUBLIC_IP ]]; then
  PUBLIC_IP=$(curl -4fsS --max-time 12 https://api.ipify.org) || die 'cannot discover public IPv4; pass --host'
fi
valid_ipv4 "$PUBLIC_IP" || die 'public endpoint must be an IPv4 address'
[[ $PUBLIC_IP != 10.* && $PUBLIC_IP != 192.168.* && $PUBLIC_IP != 172.1[6-9].* && $PUBLIC_IP != 172.2[0-9].* && $PUBLIC_IP != 172.3[01].* ]] || die 'private IPv4 detected; pass the public address'

install -d -m 700 "$STAGE_DIR"
on_error() {
  local status=$?
  printf 'Installation failed (exit %s). Diagnostic files remain in %s (root only).\n' "$status" "$STAGE_DIR" >&2
  printf 'Some services may already be installed. Do not rerun blindly.\n' >&2
}
trap on_error ERR
export DEBIAN_FRONTEND=noninteractive
log 'Installing required packages'
apt-get update -qq > "$STAGE_DIR/apt.log" 2>&1
apt-get install -yq --no-install-recommends ca-certificates curl git openssl nftables nginx python3 docker.io docker-compose-v2 > "$STAGE_DIR/apt.log" 2>&1
# A small VPS can run out of memory while Docker pulls the AWG image.
if (( $(awk '/MemTotal:/ {print $2}' /proc/meminfo) < 1500000 )) &&
   [[ $(awk '/SwapTotal:/ {print $2}' /proc/meminfo) == 0 ]]; then
  log 'Adding 1 GiB swap for low-memory VPS'
  if [[ ! -e /swapfile ]]; then
    fallocate -l 1G /swapfile
    chmod 600 /swapfile
    mkswap /swapfile > "$STAGE_DIR/swap.log" 2>&1
  fi
  swapon /swapfile
  grep -qE '^/swapfile[[:space:]]' /etc/fstab || printf '/swapfile none swap sw 0 0\n' >> /etc/fstab
fi
systemctl enable --now docker > "$STAGE_DIR/docker.log" 2>&1

log 'Installing pinned AWG-Easy 3'
git clone -q https://github.com/alexsemenovru/awg-easy-3.git "$AWG_DIR" > "$STAGE_DIR/awg-git.log" 2>&1
git -C "$AWG_DIR" checkout -q --detach "$AWG_REVISION"
[[ $(git -C "$AWG_DIR" rev-parse HEAD) == "$AWG_REVISION" ]] || die 'AWG source revision mismatch'
printf 'AWG_IMAGE=%s\n' "$AWG_IMAGE" > "$AWG_DIR/.env"
chmod 600 "$AWG_DIR/.env"
AWG_IMAGE=$AWG_IMAGE AWG_HOST=$PUBLIC_IP AWG_PORT=$AWG_PORT AWG_PANEL_PORT=$PANEL_PORT AWG_LANG=ru \
  bash "$AWG_DIR/install.sh" --host "$PUBLIC_IP" --port "$AWG_PORT" --panel-port "$PANEL_PORT" --lang ru \
  > "$STAGE_DIR/awg-install.log" 2>&1
awg-easy-3 auto-update disable > "$STAGE_DIR/awg-update.log" 2>&1

PANEL_PASSWORD=$(sed -n 's/^Panel password (shown once): //p' "$STAGE_DIR/awg-install.log" | head -n 1)
AWG_LINK=$(sed -n '/^vpn:\/\//{p;q;}' "$STAGE_DIR/awg-install.log")
[[ -n $PANEL_PASSWORD && $AWG_LINK == vpn://* ]] || die 'AWG did not return a panel password and first profile'
[[ $(docker inspect -f '{{.State.Health.Status}}' awg-easy-3) == healthy ]] || die 'AWG container unhealthy'
curl -fsS --max-time 5 -o /dev/null "http://10.8.0.1:${PANEL_PORT}/" || die 'private panel is not responding'

# shellcheck disable=SC1091
source "$(dirname "$(realpath "$0")")/finish.sh"
