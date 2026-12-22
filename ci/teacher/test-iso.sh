#!/bin/sh
#
# Install what the ISO carries with root on ZFS (anita, with the patch that
# knows the menu entry), let the installed system take an ssh key, boot
# it under qemu with its port 22 at 127.0.0.1:2222, and leave
# "ssh netbsd" reaching it.
#
#   test-iso.sh <ISO>
#
# EXTRA_DISK, if set, is a raw image attached as the second disk (wd1).

set -eu
TOP=$(cd "$(dirname "$0")/../.." && pwd)
ISO=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
WORK=${WORK:-$TOP/nbsrc}
ANITA_VER=2.18
LOG=$WORK/anita-teacher.log
mkdir -p "$WORK"
if [ ! -d "$WORK/anita-$ANITA_VER" ]; then
	curl -sSfL -o "$WORK/anita-$ANITA_VER.tar.gz" \
	    "https://www.gson.org/netbsd/anita/download/anita-$ANITA_VER.tar.gz"
	tar xzf "$WORK/anita-$ANITA_VER.tar.gz" -C "$WORK"
	patch -f -p1 -d "$WORK/anita-$ANITA_VER" <"$TOP/ci/anita-zfs-root.patch"
fi
[ -f ~/.ssh/id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519
KEY=$(cat ~/.ssh/id_ed25519.pub)

# anita installs amd64 only from a release tree, so the tree is taken
# out of the ISO: the sets installed are the ones on it.
X=$WORK/iso-tree
rm -rf "$X" && mkdir -p "$X"
bsdtar -C "$X" -xf "$ISO" amd64
# The ISO boots on the VGA console; anita drives the serial one, from
# the release's boot-com.iso of the same build.
mkdir -p "$X/amd64/installation/cdrom"
cp "${BOOTCOM:?}" "$X/amd64/installation/cdrom/boot-com.iso"
ls "$X/amd64" "$X/amd64/installation" "$X/amd64/binary/sets"

WD=$WORK/anita-wd
rm -rf "$WD"
cd "$WORK/anita-$ANITA_VER"
python3 ./anita --vmm qemu --workdir "$WD" \
    --disk-size 8G --memory-size 2G --zfs-root --persist --qemu-args "-accel kvm" \
    --run "mount | grep ' on / '; uname -a; echo dhcpcd=YES >>/etc/rc.conf; echo sshd=YES >>/etc/rc.conf; mkdir -p /root/.ssh; echo '$KEY' >/root/.ssh/authorized_keys; chmod 700 /root/.ssh; chmod 600 /root/.ssh/authorized_keys; zpool sync; sync; sleep 6; date >/root/written-just-before-halt; mount | grep -q ' on / type zfs' && echo ZFS-ROOT-\"OK\"" \
    boot "$X/amd64/" 2>&1 | tee "$LOG"
grep -q 'ZFS-ROOT-OK' "$LOG" || { echo "root is not on ZFS"; exit 1; }
ls -l "$WD"

qemu-system-x86_64 -accel kvm -m 3072 -smp 2 \
    -drive file="$WD/wd0.img",format=raw,media=disk \
    ${EXTRA_DISK:+-drive file="$EXTRA_DISK",format=raw,media=disk} \
    -netdev user,id=n0,hostfwd=tcp:127.0.0.1:2222-:22 \
    -device e1000,netdev=n0 -display none \
    -serial file:"$WORK/iso-serial.log" -pidfile "$WORK/qemu.pid" -daemonize
mkdir -p ~/.ssh
cat >>~/.ssh/config <<EOT
Host netbsd
	HostName 127.0.0.1
	Port 2222
	User root
	StrictHostKeyChecking no
	UserKnownHostsFile /dev/null
	LogLevel ERROR
	ServerAliveInterval 30
EOT
i=0
until ssh -o ConnectTimeout=5 netbsd true 2>/dev/null; do
	i=$((i + 1))
	[ $i -lt 60 ] || { echo "no ssh"; tail -40 "$WORK/iso-serial.log"; exit 1; }
	sleep 5
done
ssh netbsd 'PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/pkg/sbin:/usr/pkg/bin; export PATH; uname -a; mount | grep " on / "; ls -l /root/written-just-before-halt || echo "the write just before halt did not survive"'
