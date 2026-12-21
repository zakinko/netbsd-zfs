#!/bin/sh
#
# The install CD's own system is extracted from DESTDIR by the base and
# modules set lists, not from the sets openzfs-sets.sh rewrote, so
# sysinst there ran osnet's zpool and zfs.kmod, and the rpool it made
# had only the features osnet knows: everything from large_dnode on,
# acl_owner_rights among them, was disabled.  Put OpenZFS's commands,
# linked statically since the CD carries only osnet's libzfs, and its
# zfs.kmod into DESTDIR under the names osnet's had, before iso-image.
#
#   cd-runtime.sh <userland output dir> <zfs.kmod>

set -eu

TOP=$(cd "$(dirname "$0")/../.." && pwd)
DEST=${DEST:-$TOP/nbsrc/dest}
S=${1:?userland output dir}/static
for c in zpool zfs mount_zfs; do
	install -m 555 "$S/$c" "$DEST/sbin/$c"
done
k=$(ls -d "$DEST"/stand/amd64/*/modules/zfs)
[ "$(echo "$k" | wc -l)" -eq 1 ] || { echo "not one zfs module dir: $k" >&2; exit 1; }
install -m 444 "${2:?zfs.kmod}" "$k/zfs.kmod"
ls -l "$DEST/sbin/zpool" "$DEST/sbin/zfs" "$DEST/sbin/mount_zfs" "$k/zfs.kmod"
