#!/bin/sh
# In the OpenBSD guest, as root.  guest.sh build | test
# Only the patched tree is built and only the patched kernel and daemons
# are sent requests; nothing is sent to the stock system.
PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/local/bin; export PATH
H=$(cd $(dirname $0) && pwd); T=$H/src
case $1 in
build)
	echo "start $(date -u)"; sysctl -n kern.version | head -1
	echo $T >/root/tree
	mkdir -p /root/t; cp $H/nfst.c $H/lk.c /root/t/
	for d in sbin/mountd usr.sbin/rpc.statd usr.sbin/rpc.lockd usr.sbin/portmap; do
		l=/root/log-build-$(echo $d | tr / _).txt
		(cd $T/$d && make 2>&1) >$l; echo "$d rc=$? warnings $(grep -c 'warning:' $l)"
	done
	cd $T/sys/arch/amd64/conf && config GENERIC.MP && cd ../compile/GENERIC.MP && make obj >/dev/null 2>&1
	a=$(date +%s); make -j$(sysctl -n hw.ncpuonline) >/root/log-kernel.txt 2>&1
	echo "kernel rc=$? in $(( $(date +%s) - a ))s warnings $(grep -c 'warning:' /root/log-kernel.txt)" | tee /root/build5.out
	tail -3 /root/log-kernel.txt
	sh $H/og2-install.sh
	ip=$(ifconfig | awk '/inet / && $2 != "127.0.0.1" {print $2; exit}')
	sed -i "s/^10\.0\.2\.15 obself/$ip obself/" /etc/hosts
	echo "obself is $ip"; grep obself /etc/hosts
	;;
test)
	ip=$(awk '/ obself$/ {print $1}' /etc/hosts)
	sed "s/10\.0\.2\.15/$ip/" $H/og2-sm.sh >/root/og2-sm.sh
	sh $H/og2-start.sh || exit 1
	sh $H/og2-rd.sh
	sh $H/og2-umnt.sh
	sh /root/og2-sm.sh
	echo; echo "== SYMLINK3 target lengths (0006), FFS export, patched kernel only"
	for n in 1 1023 1024 1025; do /root/t/nfst symlink 127.0.0.1 /export s$n $n 2>&1; done
	echo "/export symlinks: $(ls -l /export | grep -c '^l')"
	echo; echo "== can tmpfs be exported at all (sys/tmpfs/tmpfs_vfsops.c vfs_checkexp)"
	grep -n 'vfs_checkexp' $T/sys/tmpfs/tmpfs_vfsops.c
	grep -n -A3 '^tmpfs_mount_update' $T/sys/tmpfs/tmpfs_vfsops.c | sed -n 1,8p
	grep -n 'VFS_CHECKEXP' $T/sys/nfs/nfs_srvsubs.c
	m=$(wc -l </var/log/daemon | tr -d ' ')
	mkdir -p /tmpx && mount -t tmpfs tmpfs /tmpx && chmod 777 /tmpx
	echo "/tmpx -maproot=root" >>/etc/exports; pkill -HUP -x mountd; sleep 3
	echo "mount line: $(mount | grep ' /tmpx ')"
	echo "mountd said:"; sed -n "$((m + 1)),\$p" /var/log/daemon | grep -i -E 'mountd|tmpx' | sed 's/^/  /'
	/root/t/nfst exports 127.0.0.1 2>&1
	for n in 1 1023 1024; do /root/t/nfst symlink 127.0.0.1 /tmpx t$n $n 2>&1; done
	echo "/tmpx entries: $(ls -A /tmpx | wc -l | tr -d ' ')"
	sed -i '/^\/tmpx /d' /etc/exports; pkill -HUP -x mountd; sleep 1; umount /tmpx
	;;
ext-prep)
	rpcinfo -p | grep -E '100024|100021|100000'
	exit 0
	;;
regress)
	echo; echo "== regress/sys/nfs with the test programs built against -current sys headers"
	T=$(cat /root/tree)
	sysctl -n kern.version | grep -q "$T/sys" || { echo "not the built kernel"; exit 1; }
	pkill -x rpc.lockd; pkill -x rpc.statd; pkill -x mountd; pkill -x nfsd; pkill -x portmap; sleep 2
	cp /etc/exports /root/exports.before
	cd $T/regress/sys/nfs && make obj >/dev/null 2>&1; make clean >/dev/null 2>&1
	make CPPFLAGS="-I$T/sys" regress 2>&1
	echo "make regress rc=$?"
	cp /root/exports.before /etc/exports
	echo; echo "== kernel messages"; dmesg | tail -5
	;;
esac
