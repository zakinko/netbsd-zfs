#!/bin/sh
# in the guest, on the built kernel: regress/sys/nfs.  Its Makefile starts
# portmap, nfsd and mountd through rcctl and kills them at the end, so the
# ones started by og2-start.sh are stopped first.
PATH=/sbin:/usr/sbin:/bin:/usr/bin; export PATH
T=$(cat /root/tree)
sysctl -n kern.version | grep -q "$T/sys" || { echo "not the built kernel"; exit 1; }
sysctl -n kern.version | head -1
pkill -x rpc.lockd; pkill -x rpc.statd; pkill -x mountd; pkill -x nfsd; pkill -x portmap; sleep 2
cp /etc/exports /root/exports.before
cd $T/regress/sys/nfs && make obj >/dev/null 2>&1
make regress 2>&1
echo "make regress rc=$?"
cp /root/exports.before /etc/exports
dmesg | tail -3
