#!/bin/sh
# In the OpenBSD guest, as root.  ob.sh build A|B | new | panic | after | old
# A is -current with the six patches of 2026-12-18, B is A plus 0007-0009.
# Requests go only to a kernel and daemons built from this tree: guard()
# refuses the snapshot's.  Nothing here is sent to an unpatched system.
PATH=/sbin:/usr/sbin:/bin:/usr/bin:/root/t; export PATH
H=$(cd $(dirname $0) && pwd); O=$H/../obsd-nfs
say() { echo; echo "== $*"; }
guard() {
	T=$(cat /root/tree)
	sysctl -n kern.version | head -1 | grep -qF "$(cat /root/kver)" ||
	    { echo "REFUSING: not the built kernel: $(sysctl -n kern.version | head -1)"; exit 99; }
	for d in usr.sbin/rpc.lockd sbin/mountd; do
		b=$(basename $d); s=/$(echo $d | sed 's/^usr\./usr\//'); o=$T/$d/obj/$b; [ -f $o ] || o=$T/$d/$b
		[ "$(sha256 -q $s)" = "$(sha256 -q $o)" ] || { echo "REFUSING: not the built $b"; exit 99; }
	done
	echo "guard: $(sysctl -n kern.version | head -1) phase $(cat /root/phase)"
}
md() { stat -f '%Sp %p %N' "$@" 2>&1 | sed 's/^/  /'; }
hang() {	# run a command in the background, say whether it came back in 5s
	"$@" </dev/null >/dev/null 2>&1 & p=$!; i=0
	while [ $i -lt 5 ] && kill -0 $p 2>/dev/null; do sleep 1; i=$((i + 1)); done
	if kill -0 $p 2>/dev/null; then echo "  $*: still waiting after 5s (wchan $(ps -o wchan= -p $p))"
	else echo "  $*: returned"; fi
}
case $1 in
build)
	T=$H/src; echo $T >/root/tree; echo $2 >/root/phase
	if [ $2 = B ]; then
		for p in $H/ob-patches/*.patch; do (cd $T && patch -s -p1 <$p) && echo "applied $(basename $p)"; done
	fi
	mkdir -p /root/t; cp $O/nfst.c $O/lk.c $H/rawnfs.c /root/t/
	(cd /root/t && cc -O2 -Wall -Wextra -o rawnfs rawnfs.c && echo "rawnfs built")
	for d in sbin/mountd usr.sbin/rpc.statd usr.sbin/rpc.lockd usr.sbin/portmap; do
		l=/root/log-$2-$(echo $d | tr / _).txt
		(cd $T/$d && make obj >/dev/null 2>&1; make clean >/dev/null 2>&1; make WARNINGS=Yes 2>&1) >$l; echo "$d rc=$? warnings $(grep -c 'warning:' $l)"
		grep 'warning:' $l | sed 's/^/  /'
	done
	cd $T/sys/arch/amd64/conf && config GENERIC.MP >/dev/null && cd ../compile/GENERIC.MP && make obj >/dev/null 2>&1
	a=$(date +%s); make -j$(sysctl -n hw.ncpuonline) >/root/log-kernel-$2.txt 2>&1; rc=$?
	echo "kernel $2 rc=$rc in $(( $(date +%s) - a ))s warnings $(grep -c 'warning:' /root/log-kernel-$2.txt)"
	echo "kernel rc=$rc" >/root/build5.out
	grep -E 'warning:|error:' /root/log-kernel-$2.txt | head; tail -2 /root/log-kernel-$2.txt
	strings obj/bsd | grep '^OpenBSD ' | head -1 >/root/kver; echo "built: $(cat /root/kver)"
	sh $O/og2-install.sh
	ip=$(ifconfig | awk '/inet / && $2 != "127.0.0.1" {print $2; exit}')
	sed -i "s/^10\.0\.2\.15 obself/$ip obself/" /etc/hosts
	grep -q '^ddb.panic' /etc/sysctl.conf || echo 'ddb.panic=0' >>/etc/sysctl.conf
	;;
new)
	guard
	# a fresh FFS for each phase, so that nothing of A is left for B
	ph=$(cat /root/phase); n=$([ $ph = A ] && echo 0 || echo 1)
	dd if=/dev/zero of=/root/exp-$ph.img bs=1m count=128 2>/dev/null
	mkdir -p /export; vnconfig vnd$n /root/exp-$ph.img && newfs -q /dev/rvnd${n}c >/dev/null && mount /dev/vnd${n}c /export
	echo "vnd$n" >/root/expdev; mount | grep ' /export '
	sh $O/og2-start.sh >/root/start.log 2>&1 || { cat /root/start.log; exit 1; }
	sysctl ddb.panic=0 >/dev/null; sysctl ddb.panic
	cd /export
	say "v3 CREATE, MKNOD and SYMLINK with the mode left unset (sattr3 set_mode false)"
	rawnfs create3 /export cu unchecked unset; rawnfs create3 /export cg guarded unset
	rawnfs create3 /export c644 unchecked 0644
	rawnfs mknod3 /export fu unset; rawnfs mknod3 /export f644 0644
	rawnfs symlink3 /export su 10 unset; rawnfs symlink3 /export s755 10 0755
	md cu cg c644 fu f644 su s755
	say "what /export holds now (ls -lia)"; ls -lia /export | sed 's/^/  /'
	say "v2 SYMLINK with the mode unset (0xffffffff, and the Sun 0xffff) and set"
	rawnfs symlink2 /export v2a 10 ffffffff; rawnfs symlink2 /export v2b 10 ffff; rawnfs symlink2 /export v2c 10 1ed
	md v2a v2b v2c
	say "NLM4_TEST with a zero-length file handle while a lock is held"
	: >/export/lockf; rawnfs nlmlock /export lockf obself 100
	echo "  rpc.lockd before: $(pgrep -x rpc.lockd | tr '\n' ' ')"
	rawnfs nlmtest0 obself
	sleep 1; echo "  rpc.lockd after: $(pgrep -x rpc.lockd | tr '\n' ' ')"
	tail -3 /var/log/lockdbg.log | sed 's/^/  log: /'
	say "kernel messages"; dmesg | tail -3
	;;
guarded)
	guard
	# last of a phase: on A this leaves a vnode locked for good
	d=$(cat /root/expdev); mount | grep -q ' /export ' || mount /dev/${d}c /export
	sh $O/og2-start.sh >/root/start2.log 2>&1 || { cat /root/start2.log; exit 1; }
	say "v3 CREATE GUARDED of a name that exists"
	echo x >/export/gx; rawnfs create3 /export gx guarded 0644
	hang stat /export/gx
	hang rawnfs create3 /export gx unchecked 0644
	hang rawnfs create3 /export other unchecked 0644
	;;
fsck)
	say "fsck_ffs -n of the export after umount"
	pkill -x rpc.lockd; pkill -x rpc.statd; pkill -x nfsd; pkill -x mountd; sleep 2
	ls -lia /export | sed 's/^/  /'
	d=$(cat /root/expdev); umount /export 2>/dev/null; mount | grep ' /export ' && exit 1
	vnconfig -l | grep -q "^$d: covering" || vnconfig $d /root/exp-$(cat /root/phase).img
	vnconfig -l | grep "^$d:"; fsck_ffs -n /dev/r${d}c 2>&1 | sed 's/^/  /'
	;;
panic)
	guard
	say "v3 SYMLINK, mode unset, target longer than the inode holds (200 bytes)"
	sync; sysctl ddb.panic=0 >/dev/null
	rawnfs symlink3 /export sl 200 unset
	md /export/sl; hang cat /export/sl; sync
	echo "  still up"
	;;
after)
	say "after the boot: uptime, crash dumps, last panic"
	uptime; ls -l /var/crash 2>&1 | sed 's/^/  /'
	for c in /var/crash/bsd.*.core; do [ -f $c ] && dmesg -M $c -N ${c%.core} 2>/dev/null | grep -iE -B2 -A12 'panic' | head -30; done
	dmesg | grep -iE 'panic|ffs_' | head
	;;
old)
	guard
	sh $O/og2-rd.sh; sh $O/og2-umnt.sh
	sed "s/10\.0\.2\.15/$(awk '/ obself$/ {print $1}' /etc/hosts)/" $O/og2-sm.sh >/root/og2-sm.sh; sh /root/og2-sm.sh
	say "SYMLINK3 target lengths (0006)"
	for n in 1 1023 1024 1025; do /root/t/nfst symlink 127.0.0.1 /export s$n $n 2>&1; done
	;;
esac
