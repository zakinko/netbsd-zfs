#!/bin/sh
# On 11.0 with the tar.gz: install twice, then look at the backup; then unpack as a user.
PATH=/sbin:/usr/sbin:/bin:/usr/bin; export PATH
T=$1; N=$(basename "$T" .tar.gz)
cd /var/tmp && tar -xzf "$T"
sh /var/tmp/$N/install.sh
echo "== backup zpool vs base zpool (should differ from the new one)"
tar -xOf /var/backups/netbsd-zfs-acl/replaced.tar ./sbin/zpool | cksum
cksum < /sbin/zpool
sh /var/tmp/$N/install.sh
echo "== after the second install"
tar -xOf /var/backups/netbsd-zfs-acl/replaced.tar ./sbin/zpool | cksum
cksum < /sbin/zpool
echo "== unpack as a user with umask 077, install as root"
id probeu >/dev/null 2>&1 || useradd -m -s /bin/sh probeu
cp "$T" /home/probeu/ && chown probeu /home/probeu/$N.tar.gz
su probeu -c "cd /home/probeu && umask 077 && tar -xzf $N.tar.gz"
ls -ld / /sbin /lib
sh /home/probeu/$N/install.sh
ls -ld / /sbin /lib /netbsd
