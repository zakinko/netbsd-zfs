#!/bin/sh
#
# On 11.0 after the tar.gz has been installed once, as root: the
# regressions found in review in install.sh.
#
#   a second run must keep the first backup (the base zpool, not the
#   new one) and add no new backup;
#   files unpacked by an ordinary user must be refused, and / must keep
#   its owner and mode.
#
#   install.sh DIR NAME    (DIR holds NAME.tar.gz and NAME/)

PATH=/sbin:/usr/sbin:/bin:/usr/bin; export PATH
D=$1; N=$2; B=/var/backups/netbsd-zfs-acl
r=0
[ -s $B/replaced.list ] && [ -f $B/replaced.tar ] &&
    tar -tf $B/replaced.tar | grep -qx './sbin/zpool' &&
    tar -tf $B/replaced.tar | grep -qx './netbsd' ||
    { echo "the first run made no usable backup"; exit 1; }
old=$(tar -xOf $B/replaced.tar ./sbin/zpool | cksum)
[ "$old" != "$(cksum </sbin/zpool)" ] || { echo "the backup holds the new zpool"; r=1; }
sh "$D/$N/install.sh" >/dev/null || { echo "second install failed"; r=1; }
[ "$(tar -xOf $B/replaced.tar ./sbin/zpool | cksum)" = "$old" ] &&
    echo "backup kept on a second run" || { echo "backup CHANGED"; r=1; }
ls $B/replaced.*.tar >/dev/null 2>&1 && { echo "a second backup was made"; r=1; }
id regru >/dev/null 2>&1 || useradd -m -s /bin/sh regru
cp "$D/$N.tar.gz" ~regru/ && chown regru ~regru/$N.tar.gz
su regru -c "cd ~ && umask 077 && tar -xzf $N.tar.gz"
before=$(ls -ld / | awk '{print $1, $3, $4}')
if sh ~regru/$N/install.sh >/dev/null 2>&1; then
	echo "files unpacked by a user were NOT refused"; r=1
else
	echo "files unpacked by a user refused"
fi
[ "$(ls -ld / | awk '{print $1, $3, $4}')" = "$before" ] || { echo "/ changed"; r=1; }
userdel -r regru
[ $r = 0 ] && echo REGRESS-INSTALL-OK
exit $r
