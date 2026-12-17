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
	echo; echo "== SYMLINK3 target lengths (0006), FFS export and tmpfs export, patched kernel only"
	mkdir -p /tmpx && mount -t tmpfs tmpfs /tmpx && chmod 777 /tmpx
	echo "/tmpx -maproot=root" >>/etc/exports; pkill -HUP -x mountd; sleep 2
	for e in /export /tmpx; do
		for n in 1 1023 1024 1025; do /root/t/nfst symlink 127.0.0.1 $e s$n $n 2>&1; done
		echo "$e symlinks: $(ls -l $e | grep -c '^l')"
	done
	echo "readlink /tmpx/s1023: $(readlink /tmpx/s1023 | tr -d '\n' | wc -c) bytes"
	sh $H/og2-regress.sh
	echo; echo "== kernel messages"; dmesg | tail -5
	;;
esac
