#!/bin/sh
# FreeBSD: run on the patched kernel only.  Normal operation over loopback
# NFSv3 plus the requests the fixes are meant to refuse.
T=/root/t
say() { echo; echo "=== $*"; }
say "kernel"; uname -a; sysctl -n kern.conftxt 2>/dev/null | grep -c . ; sysctl kern.features.vimage kern.features.invariants kern.features.witness 2>&1
sysctl vfs.nfsd.server_min_nfsvers vfs.nfsd.server_max_nfsvers 2>&1

say "exports"
mkdir -p /export/tmpfs /export/ufs /mnt/t /mnt/u /mnt/u2
mount | grep -q '/export/tmpfs' || mount -t tmpfs tmpfs /export/tmpfs
if ! mount | grep -q '/export/ufs'; then
	md=$(mdconfig -a -t swap -s 128m); newfs -U /dev/$md >/dev/null; mount /dev/$md /export/ufs
fi
printf '/export/tmpfs -maproot=root -network 127.0.0.0/8\n/export/ufs -maproot=root -network 127.0.0.0/8\n/export/tmpfs -maproot=root 10.0.2.15\n/export/ufs -maproot=root 10.0.2.15\n' > /etc/exports
sysrc -q rpcbind_enable=YES nfs_server_enable=YES mountd_enable=YES rpc_statd_enable=YES rpc_lockd_enable=YES rpc_statd_flags=-d nfs_client_enable=YES >/dev/null
service rpcbind onestart; service mountd onestart; service nfsd onestart; service statd onestart; service lockd onestart
sleep 3
say "which daemons (must be the patched builds)"; for d in rpcbind rpc.statd rpc.lockd; do sha256 -q /usr/sbin/$d; cat /root/built/$d.sha256; done
say "rpcinfo -p"; rpcinfo -p 127.0.0.1
showmount -e 127.0.0.1

say "mount"
mount -t nfs -o nfsv3,tcp 127.0.0.1:/export/tmpfs /mnt/t && mount -t nfs -o nfsv3,tcp 127.0.0.1:/export/ufs /mnt/u && mount | grep nfs

for m in /mnt/t /mnt/u; do
	say "basic ops on $m"
	mkdir -p $m/d755 $m/d711; chmod 755 $m/d755; chmod 711 $m/d711
	echo hello > $m/d755/f; echo secret > $m/d711/known; chmod 644 $m/d711/known
	cp /bin/ls $m/ls.copy && cmp /bin/ls $m/ls.copy && echo "cp+cmp ok"
	ln -s d755/f $m/sl && readlink $m/sl && cat $m/sl
	i=0; while [ $i -lt 300 ]; do : > $m/d755/n$i; i=$((i+1)); done
	echo "readdir count: $(ls $m/d755 | wc -l) (want 301)"
	ls -la $m | head -12
	say "0755 / 0711 as an unprivileged user through the mount ($m)"
	su -m nobody -c "ls $m/d755 | wc -l"; echo "rc=$?"
	su -m nobody -c "ls $m/d711"; echo "rc=$? (want Permission denied)"
	su -m nobody -c "cat $m/d711/known"; echo "rc=$? (lookup by name still works)"
done

say "READDIR/READDIRPLUS sent directly as uid 65534 (the client checks ACCESS first, so ask the server itself)"
for e in /export/tmpfs /export/ufs; do
	for k in plain plus; do
		$T/nfst readdir 127.0.0.1 $e d711 65534 $k   # want 13 NFS3ERR_ACCES
		$T/nfst readdir 127.0.0.1 $e d755 65534 $k   # want 0
		$T/nfst readdir 127.0.0.1 $e d711 0 $k       # owner: want 0
	done
done

say "symlink target length (tmpfs export): 1023 through the mount, 1023 and 1024 as SYMLINK3"
t=$(jot -b a -s '' 1023); ln -s $t /mnt/t/l1023 && echo "ln -s 1023: ok, readlink gives $(readlink /mnt/t/l1023 | wc -c | tr -d ' ') bytes incl. newline"
$T/nfst symlink 127.0.0.1 /export/tmpfs r1023 1023      # want 0
$T/nfst symlink 127.0.0.1 /export/tmpfs r1024 1024      # want 63 NFS3ERR_NAMETOOLONG
ls -la /export/tmpfs | awk '{print $1, $5, $9}' | grep -E 'l1023|r102'
$T/nfst symlink 127.0.0.1 /export/ufs r1023 1023
$T/nfst symlink 127.0.0.1 /export/ufs r1024 1024
uname -a | cut -c1-60; echo "still up"

say "NFSv2 SYMLINK with an ordinary mode (0001 path, UFS)"
if mount -t nfs -o nfsv2,tcp 127.0.0.1:/export/ufs /mnt/u2; then
	ln -s d755/f /mnt/u2/sl-v2 && ls -la /export/ufs/sl-v2 && stat -f '%HT %Mp%Lp' /export/ufs/sl-v2 && cat /mnt/u2/sl-v2 && rm /mnt/u2/sl-v2 && echo "v2 symlink create/read/remove ok"
	umount /mnt/u2
else
	echo "v2 mount refused"
fi

waitlock() { i=0; while [ $i -lt 30 ]; do $T/lk $1 test | grep -q 'locked by' && break; sleep 1; i=$((i+1)); done; }
say "locks through NLM (statd -d logs to /var/log/debug.log)"
sysctl debug.nlm_debug=3
$T/nfst statd 127.0.0.1 stat
for m in /mnt/t /mnt/u; do
	$T/lk $m/lockfile hold 6 & waitlock $m/lockfile
	$T/lk $m/lockfile test; $T/lk $m/lockfile try
	wait; $T/lk $m/lockfile test; $T/lk $m/lockfile try
	$T/lk $m/lockfile2 flock 1
	lockf -t 2 $m/lockfile3 echo "lockf(1) on $m: ok"; echo "rc=$?"
done
say "the kernel NLM registered with statd (want: monitor requests, no 'refuses to monitor', no 'refused')"
dmesg | grep -E 'NSM|NLM: monitoring' | tail -6
grep -E 'rpc.statd' /var/log/messages | tail -6; grep 'rpc.statd' /var/log/debug.log | tail -8
say "where rpcbind sends a caller on the loopback address"
$T/nfst getaddr 127.0.0.1 udp 100024 1; $T/nfst getaddr 127.0.0.1 tcp 100024 1; $T/nfst getaddr 127.0.0.1 udp 100021 0
ifconfig vtnet0 | grep inet

say "a second host: vnet jail 'rem' at 192.168.77.2, this host at 192.168.77.1"
kldload -n if_epair
ifconfig epair0 create >/dev/null && ifconfig epair0a inet 192.168.77.1/24 up
jail -c name=rem path=/ vnet vnet.interface=epair0b persist
jexec rem ifconfig lo0 inet 127.0.0.1/8 up; jexec rem ifconfig epair0b inet 192.168.77.2/24 up; sleep 2
jexec rem ping -c 1 -t 2 192.168.77.1 | tail -2
R="jexec rem $T/nfst"

say "statd: requests from the other host are refused, state unchanged"
$T/nfst statd 127.0.0.1 stat
$R statd 192.168.77.1 simu; $R statd 192.168.77.1 mon; $R statd 192.168.77.1 unmon; $R statd 192.168.77.1 unmonall
$T/nfst statd 127.0.0.1 stat
$T/nfst statd 10.0.2.15 unmon     # from an address of this host: taken (and finds nothing to unmonitor)
grep -E 'refused|unknown host' /var/log/messages | tail -6

say "NLM_SM_NOTIFY sent straight to the kernel: from the other host ignored (lock stays), from this host taken (lock dropped)"
$T/lk /mnt/t/nlk hold 30 & waitlock /mnt/t/nlk
$T/lk /mnt/t/nlk test
for s in 1 2 3 4 5 6 7 8; do $R smnotify 192.168.77.1 $s >/dev/null; done; echo "sent sysid 1..8 from 192.168.77.2"
$T/lk /mnt/t/nlk test      # want: still locked
for s in 1 2 3 4 5 6 7 8; do $T/nfst smnotify 10.0.2.15 $s >/dev/null; done; echo "sent sysid 1..8 from 10.0.2.15 (this host)"
$T/lk /mnt/t/nlk test      # want: not locked
wait
dmesg | grep -c 'ignored SM_NOTIFY not from this host'
uname -v | cut -c1-70; echo "still up after NLM_SM_NOTIFY"

say "a client restart as statd sees it: SM_NOTIFY naming the monitored host 'freebsd' (10.0.2.15 in /etc/hosts)"
grep -q ' freebsd$' /etc/hosts || echo '10.0.2.15 freebsd' >> /etc/hosts
$T/lk /mnt/t/e2e hold 40 & waitlock /mnt/t/e2e
$T/lk /mnt/t/e2e test
$R statd 192.168.77.1 notify freebsd; sleep 3; echo "notify from 192.168.77.2 (not that host):"; $T/lk /mnt/t/e2e test   # want: still locked
$T/nfst statd 127.0.0.1 notify freebsd; sleep 3; echo "notify from 127.0.0.1 (not an address of that name):"; $T/lk /mnt/t/e2e test   # want: still locked
n0=$(dmesg | grep -c 'ignored SM_NOTIFY')
$T/nfst statd 10.0.2.15 notify freebsd; sleep 5; echo "notify from 10.0.2.15 (its address):"; $T/lk /mnt/t/e2e test   # want: not locked
echo "kernel ignored $(( $(dmesg | grep -c 'ignored SM_NOTIFY') - n0 )) notifications during the last step (want 0)"
wait
grep -E 'rpc.statd' /var/log/messages | tail -4; grep 'rpc.statd' /var/log/debug.log | tail -5
dmesg | grep -E 'nlm_sm_notify|ignored|NSM' | tail -5

say "rpcbind CALLIT from the other host"
$R callit 192.168.77.1 100024 1 0    # NULLPROC is always allowed: shows CALLIT itself works
$R callit 192.168.77.1 100024 1 1    # SM_STAT: want timed out (denied)
n0=$(dmesg | grep -c 'nlm_sm_notify()')
$R callit 192.168.77.1 100021 0 1    # NLM_SM_NOTIFY: want timed out (denied)
echo "nlm_sm_notify() reached the kernel $(( $(dmesg | grep -c 'nlm_sm_notify()') - n0 )) times through CALLIT (want 0)"
grep -i -E 'rpcbind' /var/log/messages | tail -4

jail -r rem; ifconfig epair0a destroy
say "umount"
umount /mnt/t /mnt/u; mount | grep -c nfs
echo "witness/panic lines mentioning nlm, nfs, rpc, statd:"; dmesg | grep -i -E 'panic|lock order reversal|witness|^#[0-9]+ ' | grep -i -E 'nlm|nfs|rpc|svc|panic' | head
