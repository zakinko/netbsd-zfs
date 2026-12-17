#!/bin/sh
# in the guest, fixed mountd only: 0002.  UMNT with paths around RPCMNT_PATHLEN.
PATH=/sbin:/usr/sbin:/bin:/usr/bin:/root/t; export PATH
say() { echo; echo "== $*"; }
T=$(cat /root/tree); o=$T/sbin/mountd/mountd; [ -f $o ] || o=$T/sbin/mountd/obj/mountd
[ "$(sha256 -q /sbin/mountd)" = "$(sha256 -q $o)" ] || { echo "not the built mountd; nothing sent"; exit 1; }
echo "mountd $(sha256 -q /sbin/mountd | cut -c1-16) (built $(sha256 -q $o | cut -c1-16), snapshot $(sha256 -q /sbin/mountd.snap | cut -c1-16))"
pids() { pgrep -x mountd | tr '\n' ' '; }
tab() { echo "  mountdtab: $(tr '\n' ';' </var/db/mountdtab)"; }
p0=$(pids); echo "mountd pids: $p0"
grep -n 'define.*RPCMNT_PATHLEN' /usr/include/nfs/rpcv2.h; grep -n 'define.*PATH_MAX' /usr/include/sys/syslimits.h
m=$(wc -l </var/log/daemon | tr -d ' ')

say "ordinary mount and umount: the mountdtab entry comes and goes"
tab
mount -t nfs -o tcp 127.0.0.1:/export /mnt/t; echo "  mounted: $(mount | grep -c '/mnt/t ')"; tab; nfst dump 127.0.0.1
umount /mnt/t; sleep 1; echo "  after umount:"; tab; nfst dump 127.0.0.1

say "MNT and UMNT from the tool (as root: reserved port)"
nfst mnt 127.0.0.1 /export; tab
nfst umnt 127.0.0.1 /export; sleep 1; tab
nfst mnt 127.0.0.1 /export; nfst umnt 127.0.0.1 /exporx; sleep 1; echo "  after UMNT of another path (entry must stay):"; tab

say "UMNT with long paths; the entry above must stay and mountd must go on answering"
for pr in tcp udp; do for len in 1023 1024 1025 1026 2048 8000 65536 1000000; do
	NFST_PROTO=$pr nfst umntlen 127.0.0.1 $len 2>&1
	p=$(pids); [ "$p" = "$p0" ] || echo "  mountd pids CHANGED: $p"
	NFST_PROTO=$pr nfst mnt 127.0.0.1 /export 2>&1 | sed 's/^/    then /'
	NFST_PROTO=$pr nfst exports 127.0.0.1 2>&1 | sed 's/^/    then /'
done; done
sleep 1; tab; nfst dump 127.0.0.1
echo "mountd pids: $(pids) (before: $p0)"

say "a 1024 byte UMNT again, 20 times, then the entry removed by its real path"
i=0; while [ $i -lt 20 ]; do nfst umntlen 127.0.0.1 1024 >/dev/null 2>&1 || echo "  failed at $i"; i=$((i + 1)); done
nfst umnt 127.0.0.1 /export; sleep 1; tab; nfst dump 127.0.0.1
mount -t nfs -o tcp 127.0.0.1:/export /mnt/t && ls /mnt/t | wc -l && umount /mnt/t && echo "  mount, ls, umount ok"; tab
echo "mountd pids: $(pids) (before: $p0)"
say "mountd in the log during this"
sed -n "$((m + 1)),\$p" /var/log/daemon | grep -E 'mountd|stack|overflow' | sed 's/^[A-Z][a-z]* *[0-9]* //'
grep -c -E 'stack overflow|smash' /var/log/messages /var/log/daemon
