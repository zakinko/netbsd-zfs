#!/bin/sh
# fb-test2.sh (2026-12-18): on the patched kernel and daemons only.
# Items left open in the 12-03 run: rpcbind after 28cc0bc06, v2 SYMLINK with
# type bits, READDIR of a r-- directory and over NFSv4, link-local local
# callers, and source address validation turned off.
T=/root/t
say() { echo; echo "=== $*"; }
say "kernel"; uname -a; sysctl kern.bootfile kern.features.invariants kern.features.witness kern.features.vimage
say "which daemons (must be the patched builds)"; for d in rpcbind rpc.statd rpc.lockd; do echo "$d $(sha256 -q /usr/sbin/$d) $(cat /root/built/$d.sha256)"; done

mkdir -p /export/tmpfs /export/ufs /mnt/t /mnt/u /mnt/u2 /mnt/v4
mount | grep -q '/export/tmpfs' || mount -t tmpfs tmpfs /export/tmpfs
if ! mount | grep -q '/export/ufs'; then
	md=$(mdconfig -a -t swap -s 128m); echo $md > /root/md; newfs -U /dev/$md >/dev/null; mount /dev/$md /export/ufs
fi
md=$(cat /root/md)
printf 'V4: / -network 127.0.0.0/8\n/export/tmpfs -maproot=root -network 127.0.0.0/8\n/export/ufs -maproot=root -network 127.0.0.0/8\n' > /etc/exports
sysrc -q rpcbind_enable=YES nfs_server_enable=YES nfsv4_server_enable=YES nfsuserd_enable=YES mountd_enable=YES rpc_statd_enable=YES rpc_lockd_enable=YES rpc_statd_flags=-d nfs_client_enable=YES >/dev/null
for s in rpcbind nfsuserd mountd nfsd statd lockd; do service $s onestart >/dev/null 2>&1; done
sleep 3; rpcinfo -p 127.0.0.1 | awk '$1==100024||$1==100021'
for e in /export/tmpfs /export/ufs; do
	mkdir -p $e/d755 $e/d711 $e/d744; chmod 755 $e/d755; chmod 711 $e/d711; chmod 744 $e/d744
	for d in d755 d711 d744; do : > $e/$d/a; : > $e/$d/b; done
done

say "1. rpcbind answers to a loopback caller (tree has 28cc0bc06)"
for p in udp tcp; do $T/nfst getaddr 127.0.0.1 $p 100024 1; $T/nfst getaddr 127.0.0.1 $p 100021 4; done
for p in udp6 tcp6; do $T/nfst getaddr ::1 $p 100024 1; $T/nfst getaddr ::1 $p 100021 4; done
ifconfig vtnet0 | grep inet; ifconfig lo0 | grep inet
say "1. where the local NLM <-> statd calls come from (tcpdump on lo0 and vtnet0 while locking)"
SP="$(rpcinfo -p 127.0.0.1 | awk '$1==100024{print $4}' | sort -u | tr '\n' ' ')"
F=""; for p in $SP; do F="$F${F:+ or }port $p"; done; echo "statd ports: $SP"
tcpdump -n -l -i lo0 "$F" > /root/td-lo0.txt 2>/dev/null & P1=$!
tcpdump -n -l -i vtnet0 "$F" > /root/td-vtnet0.txt 2>/dev/null & P2=$!
sleep 2
mount -t nfs -o nfsv3,tcp 127.0.0.1:/export/tmpfs /mnt/t
$T/lk /mnt/t/lockfile hold 3; $T/lk /mnt/t/lockfile test
sleep 3; kill $P1 $P2; sleep 1
echo "--- lo0"; cat /root/td-lo0.txt; echo "--- vtnet0"; cat /root/td-vtnet0.txt
dmesg | grep -E 'NSM|ignored SM_NOTIFY' | tail -4
grep 'rpc.statd' /var/log/messages | tail -6; grep 'rpc.statd' /var/log/debug.log | tail -6

say "2. NFSv2 SYMLINK with file type bits in the mode (UFS export)"
for m in 020777 040777 0777; do $T/nfst symlink2 127.0.0.1 /export/ufs s$m d755/a $m; done
for m in 020777 040777 0777; do stat -f "s$m: %HT mode %Mp%Lp -> %Y" /export/ufs/s$m; done
mount -t nfs -o nfsv2,tcp 127.0.0.1:/export/ufs /mnt/u2
for m in 020777 040777 0777; do readlink /mnt/u2/s$m; rm /mnt/u2/s$m && echo "removed s$m over v2"; done
umount /mnt/u2; ls -la /export/ufs
umount /export/ufs && fsck_ufs -n /dev/$md; echo "fsck rc=$?"; mount /dev/$md /export/ufs
service mountd onereload >/dev/null 2>&1; sleep 1

say "3. READDIR of a r-- (0744) directory as uid 65534, and READDIR over NFSv4"
for e in /export/tmpfs /export/ufs; do for k in plain plus; do
	$T/nfst readdir 127.0.0.1 $e d744 65534 $k
	$T/nfst readdir 127.0.0.1 $e d711 65534 $k
done; done
mount -t nfs -o nfsv3,tcp 127.0.0.1:/export/ufs /mnt/u 2>/dev/null
for m in /mnt/t /mnt/u; do echo "v3 $m/d744 as nobody: $(su -m nobody -c "ls $m/d744" 2>&1 | tr '\n' ' ') rc=$?"; done
for e in tmpfs ufs; do
	mount -t nfs -o nfsv4,tcp 127.0.0.1:/export/$e /mnt/v4 || echo "v4 mount of $e failed"
	for d in d755 d744 d711; do echo "v4 $e/$d as nobody: $(su -m nobody -c "ls /mnt/v4/$d" 2>&1 | tr '\n' ' ')"; done
	umount /mnt/v4
	for d in d755 d744 d711; do $T/nfst readdir4 127.0.0.1 65534 export $e $d; done
	$T/nfst readdir4 127.0.0.1 0 export $e d711
done

say "4. local callers from link-local addresses"
LL=$(ifconfig vtnet0 | awk '/inet6 fe80/{print $2}')
echo "vtnet0 link-local: $LL"
for h in ::1 fe80::1%lo0 $LL; do
	NFST_PROTO=udp6 $T/nfst statd "$h" unmon 2>&1
	NFST_PROTO=tcp6 $T/nfst statd "$h" unmon 2>&1
done
grep 'rpc.statd' /var/log/messages | tail -4
$T/lk /mnt/t/llk hold 20 & sleep 3; $T/lk /mnt/t/llk test
for h in fe80::1%lo0 $LL; do for s in 1 2 3 4 5 6 7 8; do NFST_PROTO=tcp6 $T/nfst smnotify "$h" $s >/dev/null 2>&1; done; echo "NLM_SM_NOTIFY sysid 1..8 from $h sent"; $T/lk /mnt/t/llk test; done
wait; dmesg | grep 'ignored SM_NOTIFY' | tail -3

say "5. forged UDP source (an address of this host) from another host, by source_address_validation"
kldload -n if_epair
ifconfig epair0 create >/dev/null && ifconfig epair0a inet 192.168.77.1/24 up
jail -c name=rem path=/ vnet vnet.interface=epair0b allow.raw_sockets persist
jexec rem ifconfig lo0 inet 127.0.0.1/8 up; jexec rem ifconfig epair0b inet 192.168.77.2/24 up; sleep 2
UP=$(rpcinfo -p 127.0.0.1 | awk '$1==100024 && $3=="udp"{print $4; exit}'); echo "statd udp port $UP"
for v in 1 0; do
	sysctl net.inet.ip.source_address_validation=$v net.inet6.ip6.source_address_validation=$v
	echo "state before: $($T/nfst statd 127.0.0.1 stat)"
	n0=$(grep -c 'refused a request' /var/log/messages)
	jexec rem $T/fsend 10.0.2.15 192.168.77.1 $UP simu x
	jexec rem $T/fsend 127.0.0.1 192.168.77.1 $UP simu x
	jexec rem $T/fsend 10.0.2.15 192.168.77.1 $UP mon forged$v
	sleep 2
	echo "state after:  $($T/nfst statd 127.0.0.1 stat)"
	echo "refusals logged: $(( $(grep -c 'refused a request' /var/log/messages) - n0 ))"
	grep 'rpc.statd' /var/log/debug.log | grep -i forged$v | tail -2
	netstat -s -p ip | grep -i -E 'source|martian|bad' | head -3
done
sysctl net.inet.ip.source_address_validation=1 net.inet6.ip6.source_address_validation=1
jail -r rem; ifconfig epair0a destroy
umount /mnt/t /mnt/u 2>/dev/null
dmesg | grep -i -E 'panic|lock order reversal' | head
echo TEST-DONE
