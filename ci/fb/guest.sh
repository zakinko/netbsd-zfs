#!/bin/sh
# guest.sh build|test -- FreeBSD amd64: main + 0001-0007, patched kernel only.
# No request is sent to an unpatched kernel or daemon: "test" refuses to run
# unless the booted kernel is kernel.sec and the daemons are the ones built here.
H=$(cd "$(dirname "$0")" && pwd)
case "$1" in
build)
	set -e
	freebsd-version -ku; cc --version | head -1; df -h /
	cd $H/src
	SV=$(awk -F'"' '/define LLVM_VERSION_STRING/{print $2}' lib/clang/include/llvm/Config/llvm-config.h)
	HV=$(cc --version | sed -n 's/.*clang version \([0-9.]*\).*/\1/p')
	echo "tree llvm $SV, host clang $HV"
	O=""; [ "$SV" = "$HV" ] && O="WITHOUT_CLANG_BOOTSTRAP=yes WITHOUT_LLD_BOOTSTRAP=yes"
	echo "make flags: $O"
	make -j$(sysctl -n hw.ncpu) kernel-toolchain $O > /root/kt.log 2>&1 || { tail -40 /root/kt.log; exit 1; }
	make -j$(sysctl -n hw.ncpu) buildkernel KERNCONF=GENERIC $O > /root/bk.log 2>&1 || { tail -60 /root/bk.log; exit 1; }
	echo "kernel warnings: $(grep -c 'warning:' /root/bk.log)"; grep 'warning:' /root/bk.log | sort -u | head -20
	make installkernel KERNCONF=GENERIC INSTKERNNAME=kernel.sec WITHOUT_KERNEL_SYMBOLS=yes $O > /root/ik.log 2>&1
	mkdir -p /root/built
	for d in rpc.statd rpc.lockd rpcbind; do
		(cd usr.sbin/$d && make clean >/dev/null && make && make install) > /root/d-$d.log 2>&1 || { tail -30 /root/d-$d.log; exit 1; }
		echo "$d warnings: $(grep -c 'warning:' /root/d-$d.log)"
		sha256 -q /usr/sbin/$d > /root/built/$d.sha256
	done
	nextboot -k kernel.sec
	echo BUILD-DONE ;;
test)
	b=$(sysctl -n kern.bootfile); echo "bootfile $b"; uname -v
	[ "$b" = /boot/kernel.sec/kernel ] || { echo "NOT the patched kernel, stop"; exit 1; }
	for d in rpc.statd rpc.lockd rpcbind; do
		[ "$(sha256 -q /usr/sbin/$d)" = "$(cat /root/built/$d.sha256)" ] || { echo "$d is not the patched build, stop"; exit 1; }
	done
	IF=$(ifconfig -l | tr ' ' '\n' | grep -v -E '^(lo|pflog|enc)' | head -1)
	IP=$(ifconfig $IF | awk '/inet /{print $2; exit}')
	echo "interface $IF address $IP"
	hostname freebsd; grep -q " freebsd\$" /etc/hosts || echo "$IP freebsd" >> /etc/hosts
	mkdir -p /root/t; cd /root/t
	for c in nfst lk fsend; do cc -O -o $c $H/tools/$c.c || exit 1; done
	for s in fb-test fb-test2 fb-test6; do
		sed -e "s/10\.0\.2\.15/$IP/g" -e "s/vtnet0/$IF/g" $H/tools/$s.sh > /root/t/$s.sh
		echo; echo "######## $s"; sh /root/t/$s.sh 2>&1
	done
	echo; echo "######## lock order reversals / panics"
	dmesg | grep -A6 -i -E 'lock order reversal|panic' | head -60
	echo ALL-DONE ;;
esac
