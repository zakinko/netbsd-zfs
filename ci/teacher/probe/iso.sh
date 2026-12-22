#!/bin/sh
# On the ISO system, as root: nfsv4d and RST, restart, then aio as a user (panics last).
PATH=/sbin:/usr/sbin:/bin:/usr/bin; export PATH
cd /var/tmp
cc -o rst rst.c && cc -o aio-user aio-user.c -lrt || exit 1
printf '%s\n' '/tmp -maproot=root -noresvport' > /etc/exports
/etc/rc.d/rpcbind onestart; /usr/sbin/mountd; /etc/rc.d/nfsv4d onestart; sleep 2
id probeu >/dev/null 2>&1 || useradd -m -s /bin/sh probeu
echo "== nfsv4d before: $(pgrep -x nfsv4d)"
./rst 300; sleep 2
echo "== nfsv4d after resets: $(pgrep -x nfsv4d || echo gone)"
tail -3 /var/log/nfsv4d.log
pkill -x nfsv4d; sleep 1
/etc/rc.d/nfsv4d onestart; sleep 2
echo "== nfsv4d after restart: $(pgrep -x nfsv4d || echo gone)"
tail -3 /var/log/nfsv4d.log
cp aio-user /home/probeu/ && chown probeu /home/probeu/aio-user
echo "== snapshot under aclscope=directory"
zpool list -H -o name | head -1
P=$(zpool list -H -o name | head -1)/snapt
zfs create -o aclscope=directory -o aclinherit=passthrough -o mountpoint=/snapt $P
mkdir /snapt/d; chmod 0700 /snapt/d
setfacl -a 0 u:probeu:x::allow /snapt/d
echo secret >/snapt/d/f; chmod 0644 /snapt/d/f
zfs snapshot $P@s
getfacl -q /snapt/d
su probeu -c "cat /snapt/d/f"; echo "live rc=$?"
su probeu -c "cat /snapt/.zfs/snapshot/s/d/f"; echo "snapshot rc=$?"
echo "== aio as user now"
sync
su probeu -c /home/probeu/aio-user
echo "== still alive"
