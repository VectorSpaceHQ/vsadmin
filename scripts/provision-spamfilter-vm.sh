#!/usr/bin/env bash
# Create the Debian 13 (trixie) spam-filter VM on a Proxmox VE host.
#
# Run ON the Proxmox host as root:
#   ./provision-spamfilter-vm.sh --vmid 240 --name spamfilter \
#       --ip 10.0.0.240/24 --gw 10.0.0.1 --storage local-lvm
# Omit --ip/--gw for DHCP. After it finishes, configure the guest with
#   ansible-playbook -i hosts playbooks/spamassassin_vm.yml --limit <ip> -u root \
#       -e ansible_become=false -e zoho_user=you@yourdomain
# and add the address under [spamfilter] in ~/ansible/hosts.
#
# Nothing here touches DNS or mail delivery: Zoho keeps receiving mail; the VM
# only polls the mailbox over IMAP.
set -euo pipefail

VMID=""; NAME="spamfilter"; IP=""; GW=""; NS=""; STORAGE=""; BRIDGE="vmbr0"
CORES=2; MEM=2048; DISK=16; SSH_PUBKEY="${SSH_PUBKEY:-/root/.ssh/authorized_keys}"
IMAGE_DIR="/var/lib/vz/template/iso"
IMAGE_URL="https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2"
IMAGE="$IMAGE_DIR/debian-13-genericcloud-amd64.qcow2"

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --vmid) VMID="$2"; shift 2;;
    --name) NAME="$2"; shift 2;;
    --ip) IP="$2"; shift 2;;
    --gw) GW="$2"; NS="${NS:-$2}"; shift 2;;
    --nameserver) NS="$2"; shift 2;;
    --storage) STORAGE="$2"; shift 2;;
    --bridge) BRIDGE="$2"; shift 2;;
    --cores) CORES="$2"; shift 2;;
    --memory) MEM="$2"; shift 2;;
    --disk) DISK="$2"; shift 2;;
    --ssh-pubkey) SSH_PUBKEY="$2"; shift 2;;
    -h|--help) usage 0;;
    *) echo "unknown argument: $1" >&2; usage 1;;
  esac
done

[ "$(id -u)" = 0 ] || { echo "run as root on the Proxmox host" >&2; exit 1; }
command -v qm >/dev/null || { echo "qm not found: this is not a Proxmox VE host" >&2; exit 1; }
[ -n "$VMID" ] || { echo "--vmid is required" >&2; usage 1; }
[ -n "$IP" ] && [ -z "$GW" ] && { echo "--ip needs --gw" >&2; exit 1; }
[ -f "$SSH_PUBKEY" ] || { echo "SSH public key file not found: $SSH_PUBKEY" >&2; exit 1; }
if qm status "$VMID" >/dev/null 2>&1; then echo "VMID $VMID already exists" >&2; exit 1; fi

# Pick the first storage that accepts VM images if none was given.
if [ -z "$STORAGE" ]; then
  STORAGE=$(pvesm status --content images | awk 'NR>1 {print $1; exit}')
  [ -n "$STORAGE" ] || { echo "no storage with 'images' content; pass --storage" >&2; exit 1; }
fi
pvesm status --content images | awk 'NR>1 {print $1}' | grep -qx "$STORAGE" || {
  echo "storage $STORAGE does not accept VM images" >&2; exit 1; }

if [ ! -s "$IMAGE" ]; then
  echo "downloading $IMAGE_URL"
  mkdir -p "$IMAGE_DIR"
  curl -fsSL --retry 3 -o "$IMAGE.part" "$IMAGE_URL"
  mv "$IMAGE.part" "$IMAGE"
fi
echo "image: $IMAGE ($(du -h "$IMAGE" | cut -f1))"

# 1. Skeleton VM with the cloud image as its disk.
qm create "$VMID" --name "$NAME" --memory "$MEM" --cores "$CORES" --cpu host \
  --ostype l26 --scsihw virtio-scsi-pci --net0 "virtio,bridge=$BRIDGE" \
  --agent enabled=1 --onboot 1 --serial0 socket --vga serial0 --tags spamfilter
qm importdisk "$VMID" "$IMAGE" "$STORAGE" >/dev/null
VOL=$(qm config "$VMID" | awk '/^unused0:/ {print $2}')
[ -n "$VOL" ] || { echo "importdisk did not produce an unused disk" >&2; exit 1; }
set_args=(--scsi0 "$VOL" --boot order=scsi0 --ide2 "$STORAGE:cloudinit"
          --ciuser root --sshkeys "$SSH_PUBKEY" --ciupgrade 0)
if [ -n "$IP" ]; then
  set_args+=(--ipconfig0 "ip=$IP,gw=$GW" --nameserver "$NS")
fi
qm set "$VMID" "${set_args[@]}"
qm disk resize "$VMID" scsi0 "${DISK}G" >/dev/null

# 2. Start it and report how to reach it.
qm start "$VMID"
echo "VM $VMID ($NAME) started on $BRIDGE."
if [ -n "$IP" ]; then
  echo "address: ${IP%%/*}  (add it under [spamfilter] in ~/ansible/hosts)"
  echo "wait for boot, then: ansible-playbook -i hosts playbooks/spamassassin_vm.yml --limit ${IP%%/*} -u root -e ansible_become=false -e zoho_user=you@yourdomain"
else
  MAC=$(qm config "$VMID" | sed -n 's/^net0:.*virtio=\([^,]*\).*/\1/p' | tr 'A-F' 'a-f')
  echo "MAC $MAC; find the DHCP lease with:"
  echo "  grep -i $MAC /var/lib/misc/dnsmasq.leases   # or your DHCP server's lease file"
fi
