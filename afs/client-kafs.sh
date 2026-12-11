#!/bin/sh
#
# Run as an ordinary user with sudo inside a Debian VM on the runner
# (linux-vm.sh), after server-setup.sh has built the cell inside the
# NetBSD VM ("ssh netbsd" reaches it).  The kernel's own AFS client
# (kAFS) mounts the cell; Kerberos tickets come from the NetBSD KDC
# through the runner's forwarded port 10088.
#
# ACLs are read and written through the afs.acl xattr, which carries
# the same text as "fs listacl -raw": positive count, negative count,
# then "name rights" lines, rights being r=1 l=2 i=4 w=8 d=16 k=32 a=64.
#
set -e

CELL=test.afs
REALM=TEST.AFS
M=/mnt/afs
K=$RUNNER_TEMP/kt
W=$RUNNER_TEMP/work
: "${AFS_ADDR:?}"
VL=$AFS_ADDR

say() { printf '\n### %s\n' "$*"; }

say client setup
uname -a
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
    kafs-client krb5-user keyutils attr rsync vim-tiny >/dev/null
# fs/afs builds kafs.ko; "afs" is only the filesystem type name.
find /lib/modules/$(uname -r) -name "kafs*" -o -name "rxrpc*"
sudo modprobe kafs
lsmod | grep -E "^(kafs|rxrpc) "
command -v aklog-kafs

sudo tee /etc/krb5.conf >/dev/null <<EOF
[libdefaults]
	default_realm = $REALM
	dns_lookup_kdc = false
	dns_lookup_realm = false
[realms]
	$REALM = {
		kdc = $AFS_ADDR:10088
	}
[domain_realm]
	$CELL = $REALM
EOF

mkdir -p $K $W
for u in admin alice bob carol dave; do
	id $u >/dev/null 2>&1 || sudo useradd -m $u
	scp -q netbsd:/root/kt/$u.keytab $K/$u.keytab
	sudo chown $u $K/$u.keytab
	sudo chmod 400 $K/$u.keytab
done
chmod 755 $RUNNER_TEMP $K
mkdir -p $K/cc; chmod 1777 $K/cc

cat /etc/krb5.conf
# kafs-client's own configuration, loaded by kafs-preload, rather than
# DNS: the cell name resolves nowhere.
sudo mkdir -p /etc/kafs/client.d
sudo tee /etc/kafs/client.d/test.conf <<EOF
[defaults]
	thiscell = $CELL
[cells]
$CELL = {
	description = "OpenAFS on NetBSD ZFS"
	use_dns = no
	servers = {
		afs1.$CELL = {
			address = $VL
		}
	}
}
EOF
kafs-check-config $CELL || true
sudo kafs-preload -v /etc/kafs/client.conf
cat /proc/fs/afs/cells
sudo mkdir -p $M
echo 7 | sudo tee /sys/module/kafs/parameters/debug >/dev/null || true
ls -l /proc/fs/afs /proc/net/afs 2>&1 | head
sudo cat /proc/net/afs/cells /proc/net/afs/test.afs/vlservers 2>&1 || true
head -50 /etc/request-key.conf /etc/request-key.d/* 2>&1 || true
sudo keyctl request2 dns_resolver "afsdb:$CELL" "" @s 2>&1 && sudo keyctl show @s || true
# Packet captures are written with -w and read only after tcpdump has
# stopped; reading a live capture's text output shows nothing, as its
# stdout is block buffered.
ssh netbsd 'nohup tcpdump -n -i $(ifconfig -l | cut -d" " -f1) -w /root/td.pcap udp >/dev/null 2>&1 &'
sudo sh -c "tcpdump -n -i any -w $RUNNER_TEMP/td.pcap udp portrange 7000-7007 >/dev/null 2>&1 &"
sleep 2
python3 -c 'import socket,sys; socket.socket(socket.AF_INET,socket.SOCK_DGRAM).sendto(b"plain-udp-probe", (sys.argv[1], 7003))' $VL
mrc=0
sudo mount -t afs "%$CELL:root.cell." $M || mrc=$?
sleep 2
sudo pkill tcpdump; ssh netbsd 'pkill tcpdump'; sleep 1
echo "--- capture in the Debian guest"; sudo tcpdump -n -r $RUNNER_TEMP/td.pcap 2>/dev/null | head -20
echo "--- capture in the NetBSD guest"; ssh netbsd 'tcpdump -n -r /root/td.pcap 2>/dev/null | head -20'
if [ $mrc != 0 ]; then
	sudo dmesg | grep -iE 'afs|rxrpc' | tail -10
	sudo cat /proc/net/afs/cells /proc/net/afs/test.afs/vlservers 2>&1
	exit 1
fi
mount | grep afs

# as USER CMD...: run CMD as USER holding a token for the cell, in a
# fresh session keyring so tokens do not leak between users.
as() {
	u=$1; shift
	sudo -u $u env KRB5CCNAME=FILE:$K/cc/$u keyctl session - sh -c '
		kinit -k -t "$0" "$1" && aklog-kafs "$2" "$3" >/dev/null &&
		shift 3 && exec sh -c "$*"' \
	    $K/$u.keytab $u@$REALM $CELL $REALM "$@"
}
# try USER CMD: print OK or DENY and the error, never fail the script
try() {
	u=$1; shift
	if out=$(as $u "$@" 2>&1); then r=OK; else r=DENY; fi
	printf '%-6s %-4s %s\n' $u $r "$(echo "$out" | tail -1 | cut -c1-70)"
}
acl() {
	hex=$(printf "$2" | od -An -tx1 | tr -d ' \n')
	as admin "setfattr -n afs.acl -v 0x$hex $1" && return
	echo "acl: retrying with a trailing NUL"
	as admin "setfattr -n afs.acl -v 0x${hex}00 $1"
}
showacl() { as admin "getfattr --only-values -n afs.acl $1"; echo; }

say tokens
as alice 'klist; keyctl show @s'
as admin "ls -la $M; getfattr -d -m afs. $M"

say "(a) users, groups and directory ACLs"
as admin "getfattr -e hex -n afs.acl $M; getfattr --only-values -n afs.acl $M"
ssh netbsd 'PATH=$PATH:/usr/pkg/bin:/usr/pkg/sbin; pts membership readers -localauth; pts membership writers -localauth'
acl $M '3\n0\nsystem:administrators 127\nalice 127\nsystem:anyuser 2\n'
showacl $M
as alice "mkdir $M/proj && echo hello > $M/proj/f && echo two > $M/proj/g && ls -ln $M/proj"
acl $M/proj '4\n0\nsystem:administrators 127\nalice 127\nreaders 3\nwriters 63\n'
showacl $M/proj

say "check: a user named in the ACL versus one reached through a group"
as alice "mkdir $M/solo && echo solo > $M/solo/s"
acl $M/solo '3\n0\nsystem:administrators 127\nalice 127\nbob 3\n'
showacl $M/solo
try bob "cat $M/solo/s"
try bob "cat $M/proj/g"
try bob "cat $M/solo/s"
as admin "mkdir $M/open"
acl $M/open '2\n0\nsystem:administrators 127\nsystem:anyuser 127\n'
# Raise the fileserver's log level (each SIGTSTP steps it up).
ssh netbsd 'ps -ax -o pid,comm | grep -i server; p=$(ps -ax -o pid,comm | awk "\$2 ~ /fileserver/ { print \$1 }"); for i in 1 2 3; do kill -TSTP $p; sleep 1; done' || true
sudo sh -c "tcpdump -n -vv -i any -w $RUNNER_TEMP/bob.pcap udp port 7000 >/dev/null 2>&1 &"
sleep 2
for u in carol dave bob alice admin; do try $u "echo $u > $M/open/by.$u"; done
sleep 1; sudo pkill tcpdump; sleep 1
sudo tcpdump -n -vv -r $RUNNER_TEMP/bob.pcap 2>/dev/null | grep -iE 'abort|challenge|response|call|reply' | head -40
ssh netbsd 'grep -v "^$" /var/openafs/logs/FileLog | tail -100' || true
sudo dmesg | tail -15
as admin "ls -ln $M/open $M/solo"
as bob 'keyctl show @s; id'
ssh netbsd 'PATH=$PATH:/usr/pkg/bin:/usr/pkg/sbin; pts membership bob -localauth; pts examine readers -localauth; tail -20 /var/openafs/logs/FileLog'

say "(b) owner chmod vs. ACL (read = cat, write = append)"
for mode in 644 600 666 777 000 640; do
	as alice "chmod $mode $M/proj/f; ls -l $M/proj/f"
	for u in alice bob carol dave; do
		printf 'mode %s read  ' $mode; try $u "cat $M/proj/f >/dev/null"
		printf 'mode %s write ' $mode; try $u "echo $u$mode >> $M/proj/f"
	done
done
as alice "chmod 644 $M/proj/f"

say "(c) tools that chmod/chown after writing (as carol, a writer, and alice, the owner)"
mkdir -p $W/src/sub
echo data > $W/src/a; chmod 640 $W/src/a
echo more > $W/src/sub/b; chmod 600 $W/src/sub/b
chmod -R a+rX $W/src; chmod 755 $W
(cd $W && tar -cpf src.tar src) ; chmod 644 $W/src.tar
for u in carol alice; do
	echo "== $u"
	try $u "echo line1 > $M/proj/v.$u; chmod 640 $M/proj/v.$u"
	try $u "vi -E -s -c 'set backupcopy=no writebackup' -c 's/line1/line2/' -c wq $M/proj/v.$u; grep -q line2 $M/proj/v.$u"
	try $u "cp -p $W/src/a $M/proj/cp.$u && ls -l $M/proj/cp.$u"
	try $u "cd $M/proj && mkdir tar.$u && tar -xpf $W/src.tar -C tar.$u && ls -lR tar.$u | head -3"
	try $u "rsync -a $W/src/ $M/proj/rsync.$u/ && ls -l $M/proj/rsync.$u"
done
as alice "ls -lR $M/proj"

say "(d) changing the directory ACL takes effect on existing files at once"
try carol "echo before >> $M/proj/g"
try dave "cat $M/proj/g"
acl $M/proj '4\n0\nsystem:administrators 127\nalice 127\nreaders 3\ndave 3\n'
showacl $M/proj
try carol "echo after >> $M/proj/g"
try dave "cat $M/proj/g"
acl $M/proj '4\n0\nsystem:administrators 127\nalice 127\nreaders 3\nwriters 63\n'
try carol "echo restored >> $M/proj/g"
try dave "cat $M/proj/g"

say "(e) ZFS snapshot of /vicepa and rollback"
as alice "sync; cat $M/proj/f; cat $M/proj/g"
ssh netbsd 'PATH=$PATH:/usr/pkg/bin:/usr/pkg/sbin; zfs snapshot afspool/vicepa@s1 && zfs list -t snapshot'
as alice "echo changed > $M/proj/f; rm $M/proj/g; ls $M/proj"
ssh netbsd 'PATH=$PATH:/usr/pkg/bin:/usr/pkg/sbin; bos shutdown localhost fs -wait -localauth &&
    zfs rollback afspool/vicepa@s1 && bos start localhost fs -localauth &&
    sleep 15 && bos status localhost -long -localauth;
    vos examine root.cell -localauth | head -3;
    bos salvage -server localhost -partition a -volume root.cell -showlog -localauth | tail -15;
    sleep 5;
    vos examine root.cell -localauth | head -3'
sudo umount $M
echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null
sudo mount -t afs "%$CELL:root.cell." $M
i=0
until as alice "cat $M/proj/f" >/dev/null 2>&1; do
	i=$((i + 1)); [ $i -lt 30 ] || break; sleep 4
done
as alice "ls $M/proj; cat $M/proj/f; cat $M/proj/g"

say done
