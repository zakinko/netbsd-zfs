#!/bin/sh
#
# On the Linux runner, with "ssh netbsd" reaching the server and its port
# 2049 forwarded to 127.0.0.1: the same as scene-local.sh, through an
# NFSv4.1 mount.  The users act on the client; the server is asked
# nothing but the result.
#
#   scene-nfs.sh LOG

set -u
LOG=$1
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q nfs-common nfs4-acl-tools >/dev/null 2>&1
sudo modprobe nfs || {
	sudo apt-get install -y -q "linux-modules-extra-$(uname -r)" >/dev/null 2>&1
	sudo modprobe nfs
}
sudo modprobe nfsv4
echo Y | sudo tee /sys/module/nfs/parameters/nfs4_disable_idmapping >/dev/null
getent group proj >/dev/null || sudo groupadd -g 3000 proj
id m1 >/dev/null 2>&1 || sudo useradd -u 2001 -g 100 -G proj -m m1
id m2 >/dev/null 2>&1 || sudo useradd -u 2002 -g 100 -G proj -m m2
id out >/dev/null 2>&1 || sudo useradd -u 2003 -g 100 -m out

as() { timeout 60 sudo -u "$1" sh -c "$2" </dev/null >/dev/null 2>&1; }
check() {	# mnt label action rc
	f=$1/area/f
	r=ok
	as m2 "cat $f" || r="m2 cannot read"
	[ "$r" = ok ] && { as m2 "echo m2 >> $f" || r="m2 cannot write"; }
	[ "$r" = ok ] && { as out "cat $f" && r="out can read"; }
	if [ "$r" = ok ]; then
		echo "PASS $2 $3 (rc=$4)"
	else
		echo "BROKEN $2 $3 (rc=$4): $r"
	fi
	timeout 60 sudo nfs4_getfacl "$f" 2>&1 | sed 's/^/      /'
}
act() {		# mnt label action-as-m1
	f=$1/area/f
	timeout 60 sudo rm -f "$f"
	as m1 "umask 077; echo m1 > $f"
	as m1 "$3"; rc=$?
	check "$1" "$2" "$3" $rc
}

{
uname -a
for a in or as plain; do
	m=/mnt/$a
	sudo mkdir -p $m
	sudo mount -t nfs -o vers=4.1,proto=tcp,port=2049,addr=127.0.0.1,clientaddr=127.0.0.1,sec=sys,hard,timeo=100,retrans=2 \
	    127.0.0.1:/tank/$a $m || { echo "BROKEN $a mount"; continue; }
	f=$m/area/f
	act $m $a "true"
	act $m $a "chmod 600 $f"
	act $m $a "chmod 000 $f"
	act $m $a "chmod 777 $f"
	act $m $a "nfs4_setfacl -s A::OWNER@:rwatTnNcCy $f"
	act $m $a "nfs4_setfacl -a A::2003:r $f"
	act $m $a "nfs4_setfacl -a D:g:3000:rw $f"
	act $m $a "cp -p /etc/hostname $f"
	sudo umount $m
done
} 2>&1 | tee "$LOG"
