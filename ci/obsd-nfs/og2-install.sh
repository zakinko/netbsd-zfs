#!/bin/sh
# in the OpenBSD guest: put the built daemons in place, and the kernel once it is built
T=$(cat /root/tree); K=$T/sys/arch/amd64/compile/GENERIC.MP/obj/bsd
if grep -q '^kernel rc=0' /root/build5.out; then
	cp $K /bsd.fix
	grep -q 'set image' /etc/boot.conf 2>/dev/null || echo 'set image /bsd.fix' >>/etc/boot.conf
	echo "kernel: built $(sha256 -q $K | cut -c1-16) /bsd.fix $(sha256 -q /bsd.fix | cut -c1-16) snapshot /bsd $(sha256 -q /bsd | cut -c1-16)"
else
	echo "kernel: not built yet, daemons only"
fi
for d in sbin/mountd usr.sbin/rpc.statd usr.sbin/rpc.lockd usr.sbin/portmap; do
	b=$(basename $d); s=/$(echo $d | sed "s/^usr\./usr\//"); [ -f $s.snap ] || cp -p $s $s.snap
	o=$T/$d/$b; [ -f $o ] || o=$T/$d/obj/$b
	install -m 555 $o $s
	echo "$b: built $(sha256 -q $o | cut -c1-16) installed $(sha256 -q $s | cut -c1-16) snapshot $(sha256 -q $s.snap | cut -c1-16)"
done
grep -q obself /etc/hosts || printf '10.0.2.15 obself\n10.0.2.2 exthost\n' >>/etc/hosts
if ! grep -q lockdbg /etc/syslog.conf; then
	{ printf 'daemon.debug\t\t\t\t\t/var/log/lockdbg.log\n'; cat /etc/syslog.conf; } >/etc/syslog.conf.new && mv /etc/syslog.conf.new /etc/syslog.conf
fi
: >>/var/log/lockdbg.log
cat /etc/boot.conf
sync
