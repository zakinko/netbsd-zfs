#!/bin/sh
# In the DragonFly guest, as root.  df.sh build A|B | setup | new | fifo | cookie | stale | after
# A is master with 0001-0008, B is A plus 0009-0012.  Requests go only to a
# kernel and daemons built from this tree: guard() refuses the release's.
PATH=/sbin:/usr/sbin:/bin:/usr/bin:/root/t; export PATH
H=$(cd $(dirname $0) && pwd)
say() { echo; echo "== $*"; }
guard() {
	T=$(cat /root/tree)
	[ "$(sysctl -n kern.version | head -1)" = "$(cat /root/kver)" ] ||
	    { echo "REFUSING: not the built kernel: $(sysctl -n kern.version | head -1)"; exit 99; }
	for d in rpc.lockd rpc.statd rpcbind mountd; do
		[ "$(md5 -q $(cat /root/inst.$d))" = "$(md5 -q $(cat /root/obj.$d))" ] || { echo "REFUSING: not the built $d"; exit 99; }
	done
	echo "guard: $(sysctl -n kern.version | head -1) phase $(cat /root/phase)"
}
md() { for f in "$@"; do stat -f '  %Sp %p %N' $f 2>&1; done; }
up() { echo "  rpc.lockd answers NULL: $(rpcinfo -T udp 127.0.0.1 100021 4 2>&1 | head -1)"; }
case $1 in
build)
	T=$H/dfsrc; echo $T >/root/tree; echo $2 >/root/phase
	if [ $2 = B ]; then
		for p in $H/df-patches/*.patch; do (cd $T && patch -s -p1 <$p) && echo "applied $(basename $p)"; done
	fi
	mkdir -p /root/t; cp $H/rawnfs.c /root/t/
	(cd /root/t && cc -O2 -Wall -Wextra -o rawnfs rawnfs.c && echo "rawnfs built")
	for d in rpc.statd rpc.lockd rpcbind; do
		l=/root/log-$2-$d.txt
		(cd $T/usr.sbin/$d && make clean >/dev/null 2>&1; make WARNS=6 NO_WERROR=yes 2>&1) >$l; echo "$d WARNS=6 NO_WERROR rc=$? warnings $(grep -c 'warning:' $l)"
		grep 'warning:' $l | sed 's/^/  /'
		l=/root/log-$2-$d-tree.txt
		(cd $T/usr.sbin/$d && make clean >/dev/null 2>&1; make 2>&1) >$l; echo "$d as the tree sets it (-Werror) rc=$? warnings $(grep -c 'warning:' $l)"
		grep -q 'warning:' $l || [ -x $T/usr.sbin/$d/$d ] || [ -x "$(cd $T/usr.sbin/$d && make -V .OBJDIR)/$d" ] || tail -15 $l | sed 's/^/  log: /'
		o=$T/usr.sbin/$d/$d; [ -f $o ] || o=$(cd $T/usr.sbin/$d && make -V .OBJDIR)/$d; echo $o >/root/obj.$d
		[ -f /usr/sbin/$d.rel ] || cp -p /usr/sbin/$d /usr/sbin/$d.rel
		install -m 555 $o /usr/sbin/$d; echo /usr/sbin/$d >/root/inst.$d
	done
	# mountd too, against the tree's sys headers: struct ucred in export_args grew
	# after 6.4.2, and tmpfs_mountctl() refuses the old size with EINVAL
	(cd $T/sbin/mountd && make clean >/dev/null 2>&1; make CFLAGS="-O2 -pipe -I$T/sys" 2>&1) >/root/log-$2-mountd.txt; echo "mountd rc=$? warnings $(grep -c 'warning:' /root/log-$2-mountd.txt)"
	o=$T/sbin/mountd/mountd; [ -f $o ] || o=$(cd $T/sbin/mountd && make -V .OBJDIR)/mountd; echo $o >/root/obj.mountd
	[ -f /sbin/mountd.rel ] || cp -p /sbin/mountd /sbin/mountd.rel; install -m 555 $o /sbin/mountd; echo /sbin/mountd >/root/inst.mountd
	cd $T; a=$(date +%s)
	make -j4 nativekernel KERNCONF=X86_64_GENERIC $([ $2 = B ] && echo NO_KERNELCLEAN=yes) >/root/log-kernel-$2.txt 2>&1; rc=$?
	echo "kernel $2 rc=$rc in $(( $(date +%s) - a ))s warnings $(grep -c 'warning:' /root/log-kernel-$2.txt)"
	grep -E 'warning:|error' /root/log-kernel-$2.txt | grep -v 'Werror' | head; tail -3 /root/log-kernel-$2.txt
	[ $rc = 0 ] || exit 1
	make installkernel KERNCONF=X86_64_GENERIC >/root/log-install-$2.txt 2>&1; echo "installkernel rc=$?"
	strings /boot/kernel/kernel | grep -m1 '^DragonFly .* #[0-9]' >/root/kver
	echo "built: $(cat /root/kver)"
	grep -q debugger_on_panic /etc/sysctl.conf || echo 'debug.debugger_on_panic=0' >>/etc/sysctl.conf
	;;
setup)
	guard
	sysctl debug.debugger_on_panic=0
	sw=$(swapctl -l 2>/dev/null | awk 'NR==2 {print $1}'); [ -n "$sw" ] && dumpon $sw && echo "dump to $sw"
	mkdir -p /var/crash
	mkdir -p /export/tmpfs /export/ufs
	mount | grep -q ' /export/tmpfs ' || mount -t tmpfs -o size=256m tmpfs /export/tmpfs
	if ! mount | grep -q ' /export/ufs '; then
		dd if=/dev/zero of=/root/ufs.img bs=1m count=64 2>/dev/null; vnconfig vn0 /root/ufs.img
		newfs /dev/vn0 >/dev/null 2>&1; mount /dev/vn0 /export/ufs
	fi
	for m in /export/tmpfs /export/ufs; do mkdir -p $m/d; i=0; while [ $i -lt 20 ]; do : >$m/d/n$i; i=$((i + 1)); done; done
	printf '/export/tmpfs -maproot=root -network 127.0.0.0 -mask 255.0.0.0\n/export/ufs -maproot=root -network 127.0.0.0 -mask 255.0.0.0\n' >/etc/exports
	for s in rpcbind mountd nfsd; do /etc/rc.d/$s onestart >/dev/null 2>&1; done
	pgrep -x mountd >/dev/null || mountd; pgrep -x nfsd >/dev/null || nfsd -tu -n 4
	rpc.statd; sleep 1; rpc.lockd; sleep 2
	rpcinfo -p 127.0.0.1 | grep -E 'nfs|mount|status|nlock' | sort -u -k5 | head
	mount | grep /export; showmount -e 127.0.0.1
	grep -E 'mountd|tmpfs' /var/log/messages | tail -5
	kldstat | grep -i tmpfs; mount -p | grep export
	if ! showmount -e 127.0.0.1 | grep -q tmpfs; then
		# find the errno behind "can't export"
		kill $(cat /var/run/mountd.pid) 2>/dev/null; sleep 1
		ktrace -i -f /root/kt mountd -d </dev/null >/root/mountd-d.txt 2>&1 &
		sleep 4; kill $! 2>/dev/null; sleep 1
		kdump -f /root/kt | grep -B1 -A2 'NAMI  "/export' | head -30; dmesg | grep -i -E 'tmpfs|export' | tail -5
		tail -20 /root/mountd-d.txt; mountd
	fi
	;;
new)
	guard
	for m in /export/tmpfs /export/ufs; do
		say "$m: v2 SYMLINK with the mode unset (0xffffffff, 0xffff) and 0755"
		rawnfs symlink2 $m v2a 10 ffffffff; rawnfs symlink2 $m v2b 10 ffff; rawnfs symlink2 $m v2c 10 1ed
		md $m/v2a $m/v2b $m/v2c
		say "$m: v3 SYMLINK and CREATE with the mode unset (control: the tree gives 0)"
		rawnfs symlink3 $m s3 10 unset; rawnfs create3 $m c3 unchecked unset; md $m/s3 $m/c3
	done
	say "/export/ufs: v2 CREATE of a FIFO (control)"
	rawnfs create2 /export/ufs fifo 11a4 0; md /export/ufs/fifo
	say "NLM4_TEST with a zero-length file handle"
	up; rawnfs nlmtest0 dfly; sleep 1; up
	say "kernel messages"; dmesg | tail -3
	;;
fifo)
	guard; sync
	say "/export/tmpfs: v2 CREATE of a FIFO"
	rawnfs create2 /export/tmpfs fifo 11a4 0; md /export/tmpfs/fifo; echo "  still up"
	;;
cookie)
	guard; sync
	say "/export/tmpfs: READDIR of d with a cookie that names no entry"
	rawnfs readdir3 /export/tmpfs d 7ffffffffffffff0; echo "  still up"
	say "/export/tmpfs: READDIR of d with a cookie below every entry (2)"
	rawnfs readdir3 /export/tmpfs d 2; echo "  still up"
	;;
stale)
	guard; sync
	say "/export/tmpfs: READDIR with the cookie of an entry removed since"
	l=$(rawnfs readdir3list /export/tmpfs d | sed -n 5p); set -- $l
	echo "  entry $1 cookie $2"; rm /export/tmpfs/d/$1
	rawnfs readdir3 /export/tmpfs d $2; echo "  still up"
	;;
after|aftersetup)
	say "after: uptime, dumps, panic messages"
	uptime; ls -l /var/crash 2>&1 | sed 's/^/  /'
	dmesg | grep -iE -A8 'panic|assert' | head -30
	[ $1 = aftersetup ] && sh $0 setup >/dev/null 2>&1
	;;
esac
