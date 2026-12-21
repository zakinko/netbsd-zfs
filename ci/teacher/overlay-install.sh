#!/bin/sh
#
# Lay the files of this directory over an installed NetBSD 11.0/amd64,
# as root.  Everything it replaces is kept first under
# /var/backups/netbsd-zfs-acl, with the old /netbsd as /netbsd.old, so
#
#   cp -p /netbsd.old /netbsd
#   tar -C / -xpf /var/backups/netbsd-zfs-acl/replaced.tar
#
# and a reboot puts the system back (the new files that replaced
# nothing, such as the modules directory of the new kernel, stay).

set -eu
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
case "$(uname -m) $(uname -r)" in
"amd64 11."*) ;;
*) echo "this is for NetBSD 11.x/amd64, not $(uname -sr) $(uname -m)" >&2; exit 1 ;;
esac
B=/var/backups/netbsd-zfs-acl
mkdir -p "$B"
# What exists now and will be replaced.
sed 's|^\./||' FILES | while read -r p; do
	if [ -e "/$p" ] || [ -h "/$p" ]; then echo "./$p"; fi
done >"$B/replaced.list"
tar -C / -cf "$B/replaced.tar" -T "$B/replaced.list"
echo "kept $(wc -l <"$B/replaced.list") files in $B/replaced.tar"
[ -f /netbsd.old ] || cp -p /netbsd /netbsd.old
(cd files && tar -cf - .) | tar -C / -xpf -
echo "installed; the kernel is $(cat KERNEL_VERSION).  Reboot to run it."
