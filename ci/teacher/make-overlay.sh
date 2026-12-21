#!/bin/sh
#
# The second form: a tar.gz to lay over an installed NetBSD 11.0/amd64.
# Made from the same build as the ISO, after openzfs-sets.sh and
# extra-sets.sh: the GENERIC kernel of the NFS tree, its whole modules
# directory (zfs.kmod is OpenZFS's), the OpenZFS userland built on 11.0,
# and setfacl, getfacl and nfsv4d linked statically.
#
#   make-overlay.sh <openzfs userland dir> <tools dir> <output .tar.gz>

set -eu
TOP=$(cd "$(dirname "$0")/../.." && pwd)
WORK=${WORK:-$TOP/nbsrc}
REL=${REL:-$WORK/rel/amd64}
SETS=$REL/binary/sets
ROOT=$(cd "${1:?userland dir}/root" && pwd)
TOOLS=$(cd "${2:?tools dir}" && pwd)
OUTF=${3:?output}
NAME=$(basename "$OUTF" .tar.gz)
T=$WORK/overlay
rm -rf "$T" && mkdir -p "$T/$NAME/files"
F=$T/$NAME/files

# The kernel, as /netbsd.
gzip -dc "$REL/binary/kernel/netbsd-GENERIC.gz" >"$F/netbsd"
# The whole modules set: the kernel looks for them under its own version.
xz -dc "$SETS/modules.tar.xz" | tar -C "$F" -xpf -
VER=$(ls "$F/stand/amd64")
# OpenZFS's files, as openzfs-sets.sh put them into base and man.
O=$WORK/openzfs-sets
(cd "$ROOT" && tar -cf - -T "$O/base.add" -T "$O/man.add") | tar -C "$F" -xpf -
(cd "$O/compat" && tar -cf - -T "$O/compat.add") | tar -C "$F" -xpf -
mkdir -p "$F/bin" "$F/usr/sbin" "$F/etc/rc.d"
install -m 555 "$TOOLS/setfacl" "$TOOLS/getfacl" "$F/bin/"
install -m 555 "$TOOLS/nfsv4d" "$F/usr/sbin/"
install -m 555 "$TOP/ci/teacher/nfsv4d.rc" "$F/etc/rc.d/nfsv4d"
install -m 555 "$TOP/ci/teacher/overlay-install.sh" "$T/$NAME/install.sh"
cp "$TOP/ci/teacher/scene-server.sh" "$TOP/ci/teacher/scene-local.sh" "$T/$NAME/"
echo "$VER" >"$T/$NAME/KERNEL_VERSION"
(cd "$F" && find . \( -type f -o -type l \) | sort) >"$T/$NAME/FILES"
echo "kernel version $VER, $(wc -l <"$T/$NAME/FILES") files"
tar -C "$T" --owner=0 --group=0 --numeric-owner -czf "$OUTF" "$NAME"
ls -l "$OUTF"
