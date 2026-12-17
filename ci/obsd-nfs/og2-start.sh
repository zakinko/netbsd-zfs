#!/bin/sh
# in the OpenBSD guest after the reboot: what is running, export, daemons.
# Exits 1 unless the running kernel and the four daemons are the built ones;
# "og2-start.sh daemons" asks that of the daemons only (the snapshot kernel
# then gets nothing but ordinary mounts and lookups).
PATH=/sbin:/usr/sbin:/bin:/usr/bin:/root/t; export PATH
say() { echo; echo "== $*"; }
say "what is loaded"
date -u; uname -a; sysctl -n kern.version | head -2
T=$(cat /root/tree); ok=1
if [ "${1:-all}" = daemons ]; then
	echo "kernel: the snapshot's, the daemons only are under test"
else
	sysctl -n kern.version | grep -q "$T/sys" || { echo "NOT the built kernel"; ok=0; }
	echo "/bsd.fix $(sha256 -q /bsd.fix | cut -c1-16), built $(sha256 -q $T/sys/arch/amd64/compile/GENERIC.MP/obj/bsd | cut -c1-16)"
fi
for d in sbin/mountd usr.sbin/rpc.statd usr.sbin/rpc.lockd usr.sbin/portmap; do
	b=$(basename $d); o=$T/$d/$b; [ -f $o ] || o=$T/$d/obj/$b; s=/$(echo $d | sed "s/^usr\./usr\//")
	i=$(sha256 -q $s); u=$(sha256 -q $o)
	echo "$b: installed $(echo $i | cut -c1-16) built $(echo $u | cut -c1-16) snapshot $(sha256 -q $s.snap | cut -c1-16)"
	[ "$i" = "$u" ] || { echo "NOT the built $b"; ok=0; }
done
[ $ok = 1 ] || exit 1
grep -n 'nfsrv_access(vp, V' $T/sys/nfs/nfs_serv.c | sed -n 1,20p
grep -E 'localhost|obself|exthost' /etc/hosts
say "exports and daemons"
cd /root/t && cc -O -o nfst nfst.c 2>cc-nfst.txt; echo "nfst rc=$? $(grep -c warning: cc-nfst.txt) warnings"; grep -E 'error' cc-nfst.txt | head
cc -O -o lk lk.c && echo "lk ok"
pkill -HUP syslogd
mkdir -p /export /mnt/t
printf '/export -maproot=root\n' >/etc/exports
echo hello >/export/f; : >/export/g
rm -f /var/db/statd.status
portmap; sleep 1
mountd; nfsd -tun 4; sleep 1
rpc.statd -d; sleep 2
rpc.lockd -d 1
date +%s >/root/lockd.started
sleep 2
rpcinfo -p | grep -E 'program|100000|100005|100003|100021|100024'
ps -axo pid,user,command | grep -E 'rpc|mountd|nfsd|portmap' | grep -v grep
