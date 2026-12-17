#!/bin/sh
# in the guest, fixed kernel only: 0001.  READDIR and READDIRPLUS sent straight
# to nfsd as AUTH_UNIX uids, then the same directories through ordinary mounts.
PATH=/sbin:/usr/sbin:/bin:/usr/bin:/root/t; export PATH
say() { echo; echo "== $*"; }
sysctl -n kern.version | grep -q "$(cat /root/tree)/sys" || { echo "not the built kernel; nothing sent"; exit 1; }
sysctl -n kern.version | head -1
cd /export
for m in 711 755 700 744; do
	mkdir -p d$m; : >d$m/name-a; : >d$m/name-b; chown -R 1000:1000 d$m; chmod 644 d$m/name-*; chmod $m d$m
done
mkdir -p big; (cd big && i=0; while [ $i -lt 400 ]; do : >file-with-a-longish-name-$i; i=$((i + 1)); done); chmod 755 big
ls -ldn d711 d755 d700 d744 big
id nobody
say "what the local system lets nobody (uid 32767) do"
for m in 711 755 700 744; do
	echo "d$m: ls: $(su -s /bin/sh nobody -c "ls /export/d$m 2>&1" | tr '\n' ' ')"
done
say "straight to nfsd: nfsstat 0 = OK, 13 = NFS3ERR_ACCES / NFSERR_ACCES"
for m in 711 755 700 744; do for u in 65534 32767 1000 0; do for k in plain plus v2; do
	nfst readdir 127.0.0.1 /export d$m $u $k 2>&1
done; done; done
say "over udp as well (d711 and d755, uid 65534)"
for m in 711 755; do for k in plain plus v2; do NFST_PROTO=udp nfst readdir 127.0.0.1 /export d$m 65534 $k 2>&1; done; done
say "ordinary mounts: v3 tcp, v3 tcp READDIRPLUS (-l), v2, v3 udp"
mkdir -p /mnt/m3 /mnt/m3l /mnt/m2 /mnt/m3u
mount -t nfs -o tcp 127.0.0.1:/export /mnt/m3
mount -t nfs -o tcp,rdirplus 127.0.0.1:/export /mnt/m3l
mount -t nfs -o nfsv2,tcp 127.0.0.1:/export /mnt/m2
mount -t nfs 127.0.0.1:/export /mnt/m3u
mount | grep nfs
for d in m3 m3l m2 m3u; do
	echo "-- /mnt/$d"
	echo "  root: ls /mnt/$d: $(ls /mnt/$d | tr '\n' ' ')"
	echo "  root: ls -l d711: $(ls -l /mnt/$d/d711 | wc -l | tr -d ' ') lines; big: $(ls /mnt/$d/big | wc -l | tr -d ' ') names (server has $(ls /export/big | wc -l | tr -d ' '))"
	for m in 711 755 700 744; do
		echo "  nobody: ls d$m: $(su -s /bin/sh nobody -c "ls /mnt/$d/d$m 2>&1" | tr '\n' ' ')"
	done
	echo "  nobody: cat d711/name-a (lookup in a 0711 directory still works): $(su -s /bin/sh nobody -c "cat /mnt/$d/d711/name-a 2>&1 && echo ok")"
	echo "  nobody: ls big: $(su -s /bin/sh nobody -c "ls /mnt/$d/big 2>&1" | wc -l | tr -d ' ') names"
done
say "create and remove through the mount, then list"
mkdir /mnt/m3/newdir && : >/mnt/m3/newdir/x && ls -la /mnt/m3/newdir | wc -l && rm -r /mnt/m3/newdir && echo "ok"
for d in m3 m3l m2 m3u; do umount /mnt/$d; done
mount | grep -c nfs
nfsstat -s | sed -n 1,14p
dmesg | tail -2
