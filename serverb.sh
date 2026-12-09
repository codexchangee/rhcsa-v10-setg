#!/bin/bash
set -euo pipefail

current_hostname=$(hostname)
new_hostname="serverb"

if [ "$current_hostname" != "$new_hostname" ]; then
    hostnamectl set-hostname "$new_hostname"
    sed -i "s/$current_hostname/$new_hostname/g" /etc/hosts || true
fi

echo "root:radiowits" | chpasswd

echo "Creating specified users..."


    id bammbamm &>/dev/null || useradd -m bammbamm
    echo "bammbamm:Admin#73" | chpasswd


echo "Checking GUI installation..."

if ! rpm -qa | grep -q "gnome-session"; then
    dnf group install -y "Server with GUI" --nobest || true
fi

echo "Creating partition on /dev/sdb..."

if [ ! -b /dev/sdb1 ]; then
cat <<EOF | fdisk /dev/sdb
o
n
p
1

+200M
w
EOF
fi

partprobe || true
sleep 2

echo "Creating LVM..."

pvs | grep -q "/dev/sdb1" || pvcreate /dev/sdb1
vgs | grep -q "myvg" || vgcreate myvg /dev/sdb1
lvs | grep -q "lv7" || lvcreate -L 100M -n lv7 myvg

blkid /dev/myvg/lv7 | grep -q ext4 || mkfs.ext4 -F /dev/myvg/lv7

mkdir -p /lv4

mount | grep -q "/lv4" || mount /dev/myvg/lv7 /lv4

grep -q "/dev/myvg/lv7" /etc/fstab || \
echo "/dev/myvg/lv7 /lv4 ext4 defaults 0 0" >> /etc/fstab

dnf reinstall -y kernel-core || true
dracut -f --regenerate-all || true
grub2-mkconfig -o /boot/grub2/grub.cfg || true

# Show GRUB menu for password reset practice
grub2-editenv - unset menu_auto_hide || true

sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=10/' /etc/default/grub || true
sed -i 's/^GRUB_TIMEOUT_STYLE=.*/GRUB_TIMEOUT_STYLE=menu/' /etc/default/grub || true

# BIOS systems
if [ -f /boot/grub2/grub.cfg ]; then
    grub2-mkconfig -o /boot/grub2/grub.cfg
fi

# UEFI systems
if [ -f /boot/efi/EFI/redhat/grub.cfg ]; then
    grub2-mkconfig -o /boot/efi/EFI/redhat/grub.cfg
fi

history -c || true

echo "serverb completed successfully"

# reboot
