#!/bin/sh
#
# Lay the files of this directory over an installed NetBSD 11.0/amd64,
# as root.  Every file it replaces is kept first under
# /var/backups/netbsd-zfs-acl, the kernel among them (a copy is also
# left as /netbsd.old to boot by hand), so
#
#   for t in /var/backups/netbsd-zfs-acl/replaced*.tar; do tar -C / -xpf "$t"; done
#
# and a reboot put the system back (the files that replaced nothing stay:
# the modules directory of the new kernel, the OpenZFS commands and
# libraries that base does not have, nfsv4d and its rc.d script, and the
# nfsv4d=NO line it adds to /etc/defaults/rc.conf).
#
# It can be run again, for this or a later release: the backups keep
# the files as they were before the first run.  replaced.list names the
# files kept, added.list the ones that did not exist.  The kernel goes
# in last, under another name first, so that an interrupted run leaves
# the old kernel in place.

set -eu
umask 022
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
case "$(uname -m) $(uname -r)" in
"amd64 11."*) ;;
*) echo "this is for NetBSD 11.x/amd64, not $(uname -sr) $(uname -m)" >&2; exit 1 ;;
esac
# A root on ZFS boots its kernel and zfs module from a boot partition
# that this does not update.
if mount | grep -q ' on / type zfs'; then
	echo "the root file system is on ZFS; this is only for a root on FFS" >&2
	exit 1
fi
# The files go in with the owner and mode they have here, so they have
# to be root's: unpack the tar.gz as root.
if [ -n "$(find . ! -user 0 | head -1)" ]; then
	echo "this directory is not all root's; unpack the tar.gz as root" >&2
	exit 1
fi
need=$(du -sk files | awk '{ print $1 * 2 }')
have=$(df -k / | awk 'NR == 2 { print $4 }')
[ "$have" -gt "$need" ] ||
    { echo "/ has ${have}K free, ${need}K wanted" >&2; exit 1; }

B=/var/backups/netbsd-zfs-acl
mkdir -p "$B"
touch "$B/replaced.list" "$B/added.list"
# Files not seen by an earlier run: kept if they exist, noted if not.
: >"$B/new.replaced"
# grep -f with an empty list matches nothing, so the first run sees
# every file as new.  (awk's FNR == NR idiom does not: with an empty
# first input it takes FILES itself for the list and passes nothing.)
cat "$B/replaced.list" "$B/added.list" >"$B/seen"
{ grep -vxF -f "$B/seen" FILES || :; } |
    while read -r p; do
	if [ -e "/${p#./}" ] || [ -h "/${p#./}" ]; then
		echo "$p" >>"$B/new.replaced"
	else
		echo "$p" >>"$B/added.list"
	fi
done
if [ -s "$B/new.replaced" ]; then
	n=$(ls "$B"/replaced*.tar 2>/dev/null | wc -l | tr -d ' ')
	if [ "$n" = 0 ]; then t=$B/replaced.tar; else t=$B/replaced.$((n + 1)).tar; fi
	tar -C / -cf "$t.tmp" -T "$B/new.replaced"
	mv "$t.tmp" "$t"
	cat "$B/new.replaced" >>"$B/replaced.list"
	echo "kept $(wc -l <"$B/new.replaced" | tr -d ' ') files in $t"
fi
rm -f "$B/new.replaced" "$B/seen"
[ -s "$B/replaced.list" ] || { echo "nothing was backed up" >&2; exit 1; }
if [ ! -f /netbsd.old ]; then
	cp -p /netbsd /netbsd.old.tmp
	mv /netbsd.old.tmp /netbsd.old
fi

# Modules and userland first, then the kernel.
grep -vxF './netbsd' FILES >"$B/files.now"
(cd files && tar -cf - -T "$B/files.now") | tar -C / -xpf -
rm -f "$B/files.now"
cp files/netbsd /netbsd.new
sync
mv /netbsd.new /netbsd
sync
grep -q '^nfsv4d=' /etc/defaults/rc.conf ||
    echo 'nfsv4d=NO		# the NFSv4 server of the work (nfsv4d(8) and the nfsv4 module)' \
    >>/etc/defaults/rc.conf
echo "installed; the kernel is $(cat KERNEL_VERSION).  Reboot to run it."
