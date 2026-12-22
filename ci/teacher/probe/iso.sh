#!/bin/sh
# On the ISO system, as root: nfsv4d and RST, restart, then aio as a user (panics last).
PATH=/sbin:/usr/sbin:/bin:/usr/bin; export PATH
cd /var/tmp
cc -o rst rst.c && cc -o aio-user aio-user.c -lrt || exit 1
printf '%s\n' '/tmp -maproot=root -noresvport' > /etc/exports
/etc/rc.d/rpcbind onestart; /usr/sbin/mountd; /etc/rc.d/nfsv4d onestart; sleep 2
echo "== nfsv4d before: $(pgrep -x nfsv4d)"
./rst 300; sleep 2
echo "== nfsv4d after resets: $(pgrep -x nfsv4d || echo gone)"
tail -3 /var/log/nfsv4d.log
pkill -x nfsv4d; sleep 1
/etc/rc.d/nfsv4d onestart; sleep 2
echo "== nfsv4d after restart: $(pgrep -x nfsv4d || echo gone)"
tail -3 /var/log/nfsv4d.log
id probeu >/dev/null 2>&1 || useradd -m -s /bin/sh probeu
cp aio-user /home/probeu/ && chown probeu /home/probeu/aio-user
echo "== aio as user now"
sync
su probeu -c /home/probeu/aio-user
echo "== still alive"
