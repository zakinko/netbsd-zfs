#!/bin/sh
#
# Boot a Debian 13 cloud image under KVM on the runner and run
# client-test.sh in it.  Debian packages an AFS client for the kernel
# it ships.  The guest reaches the NetBSD VM's ssh and AFS ports at its
# slirp gateway, the runner's loopback, where vmactions forwards them.
#
set -ex
: "${AFS_ADDR:?}"
D=$RUNNER_TEMP/deb
mkdir -p $D

sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
    qemu-system-x86 qemu-utils cloud-image-utils >/dev/null
sudo chmod 666 /dev/kvm

curl -sSfL -o $D/base.qcow2 \
    https://cloud.debian.org/images/cloud/trixie/latest/debian-13-generic-amd64.qcow2
qemu-img create -q -f qcow2 -b $D/base.qcow2 -F qcow2 $D/disk.qcow2 8G
ssh-keygen -q -t ed25519 -N '' -f $D/key
cat > $D/user-data <<EOF
#cloud-config
users:
  - name: debian
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys:
      - $(cat $D/key.pub)
EOF
printf 'instance-id: afs-client\nlocal-hostname: afs-client\n' > $D/meta-data
cloud-localds $D/seed.iso $D/user-data $D/meta-data

qemu-system-x86_64 -enable-kvm -cpu host -m 2048 -smp 2 -display none \
    -daemonize -pidfile $D/qemu.pid -serial file:$D/serial.log \
    -drive file=$D/disk.qcow2,if=virtio -drive file=$D/seed.iso,if=virtio,format=raw \
    -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:2222-:22

DSSH="ssh -q -i $D/key -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null debian@127.0.0.1"
i=0
until $DSSH true 2>/dev/null; do
	i=$((i + 1)); [ $i -lt 60 ] || { tail -40 $D/serial.log; exit 1; }
	sleep 5
done
$DSSH 'cloud-init status --wait >/dev/null; uname -a'

# Hand the guest the way to the NetBSD VM that the runner has.
port=$(ssh -G netbsd | awk '$1 == "port" { print $2 }')
user=$(ssh -G netbsd | awk '$1 == "user" { print $2 }')
idf=$(ssh -G netbsd | awk '$1 == "identityfile" { print $2 }' |
    sed "s|^~|$HOME|" | while read f; do [ -f "$f" ] && echo "$f"; done | head -1)
$DSSH 'mkdir -p .ssh && chmod 700 .ssh && cat > .ssh/netbsd_key && chmod 600 .ssh/netbsd_key' < "$idf"
printf 'Host netbsd\n\tHostName %s\n\tPort %s\n\tUser %s\n\tIdentityFile ~/.ssh/netbsd_key\n\tStrictHostKeyChecking no\n\tUserKnownHostsFile /dev/null\n\tLogLevel ERROR\n' \
    $AFS_ADDR $port $user | $DSSH 'cat > .ssh/config'
$DSSH 'ssh netbsd uname -a'

$DSSH 'sudo mkdir -p /var/tmp/rt && sudo chown debian /var/tmp/rt && cat > /var/tmp/rt/client-test.sh' \
    < afs/client-test.sh
rc=0
sudo sh -c "timeout 900 tcpdump -n -i any -w $D/td.pcap udp portrange 7000-7007 >/dev/null 2>&1 &"
$DSSH "AFS_ADDR=$AFS_ADDR RUNNER_TEMP=/var/tmp/rt sh /var/tmp/rt/client-test.sh" || rc=$?
sudo pkill tcpdump || true; sleep 1
echo "### runner-side capture"; sudo tcpdump -n -r $D/td.pcap 2>/dev/null | head -30
exit $rc
