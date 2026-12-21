#!/bin/sh
#
# In a NetBSD 11.0 VM: setfacl, getfacl and nfsv4d from the NFS tree,
# linked statically, so that the same binaries run on 11.0 (the tarball)
# and on the tree's own userland (the ISO).  setfacl and getfacl take
# the tree's acl(3) text routines and <sys/acl.h> in place of libc's,
# which is what makes them know owner_rights@.
#
#   build-tools.sh <sparse NFS tree> <output dir>

set -eu
S=$(cd "$1" && pwd)
mkdir -p "$2"; OUT=$(cd "$2" && pwd)
W=$OUT/.inc
mkdir -p "$W"
: >"$W/namespace.h"	# libc's own header; these files need nothing of it
P=$S/lib/libc/posix1e
PCX=$(awk '$1 == "#define" && $2 == "_PC_ACL_NFS4X" { print $3 }' "$S/sys/sys/unistd.h")
[ -n "$PCX" ] || { echo "no _PC_ACL_NFS4X in the tree" >&2; exit 1; }
CF="-O2 -static -D_ACL_PRIVATE -D_PC_ACL_NFS4X=$PCX -I$S/sys -I$W -I$P"
L=$(ls "$P"/*.c | grep -v /acl_compat.c)
cc $CF -o "$OUT/setfacl" "$S"/bin/setfacl/*.c $L
cc $CF -o "$OUT/getfacl" "$S"/bin/getfacl/*.c $L
cc -O2 -static -o "$OUT/nfsv4d" "$S/ci/nfsv4/nfsv4d.c"
rm -rf "$W"
strip "$OUT/setfacl" "$OUT/getfacl" "$OUT/nfsv4d"
file "$OUT"/*
"$OUT/getfacl" -q /etc/motd
