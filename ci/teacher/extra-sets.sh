#!/bin/sh
#
# Put the NFSv4 server's daemon and its rc.d script into the release
# sets: nfsv4d into base, /etc/rc.d/nfsv4d into etc.  The tree has the
# kernel side and the modules, but its daemon lives in ci/nfsv4 and is
# not built with the release.
#
#   extra-sets.sh <dir with nfsv4d>
#
# Members are appended with GNU tar, owned by root:wheel, and the
# checksum files are brought up to date as openzfs-sets.sh does.

set -eu
TOP=$(cd "$(dirname "$0")/../.." && pwd)
WORK=${WORK:-$TOP/nbsrc}
SETS=${REL:-$WORK/rel/amd64}/binary/sets
TOOLS=$(cd "${1:?dir with nfsv4d}" && pwd)
T=$WORK/extra-sets
rm -rf "$T" && mkdir -p "$T/base/usr/sbin" "$T/etc/etc/rc.d"
install -m 555 "$TOOLS/nfsv4d" "$T/base/usr/sbin/nfsv4d"
install -m 555 "$TOP/ci/teacher/nfsv4d.rc" "$T/etc/etc/rc.d/nfsv4d"

setfile() {
	for f in "$SETS/$1.tar.xz" "$SETS/$1.tgz"; do
		[ -f "$f" ] && { echo "$f"; return; }
	done
	echo "no $1 set in $SETS" >&2
	exit 1
}

add() {		# set member
	f=$(setfile "$1")
	case $f in
	*.tar.xz) xz -dc "$f" >"$T/$1.tar" ;;
	*) gzip -dc "$f" >"$T/$1.tar" ;;
	esac
	if tar -tf "$T/$1.tar" | grep -qx "$2"; then
		tar --delete -f "$T/$1.tar" "$2"
	fi
	(cd "$T/$1" && tar --append -f "$T/$1.tar" --owner=0 --group=0 \
	    --numeric-owner --no-recursion "$2")
	case $f in
	*.tar.xz) xz -9 -T0 -c "$T/$1.tar" >"$f" ;;
	*) gzip -9 -n -c "$T/$1.tar" >"$f" ;;
	esac
	rm -f "$T/$1.tar"
	for sum in MD5 SHA512; do
		[ -f "$SETS/$sum" ] || continue
		case $sum in
		MD5) h=$(md5sum "$f" | cut -d' ' -f1) ;;
		SHA512) h=$(sha512sum "$f" | cut -d' ' -f1) ;;
		esac
		b=$(basename "$f")
		sed -i "s|^$sum ($b) = .*|$sum ($b) = $h|" "$SETS/$sum"
		grep -q "^$sum ($b) = $h\$" "$SETS/$sum" ||
		    { echo "$sum: no line for $b" >&2; exit 1; }
	done
	echo "$1: $2"
}
add base ./usr/sbin/nfsv4d
add etc ./etc/rc.d/nfsv4d
# Its default, so that rc does not warn at every boot that it is unset.
f=$(setfile etc)
mkdir -p "$T/etc/etc/defaults"
xz -dc "$f" | tar -C "$T/etc" -xf - ./etc/defaults/rc.conf
chmod u+w "$T/etc/etc/defaults/rc.conf"	# 444 in the set
grep -q '^nfsv4d=' "$T/etc/etc/defaults/rc.conf" ||
    printf '%s\n' 'nfsv4d=NO		# the NFSv4 server of the work (nfsv4d(8) and the nfsv4 module)' \
    >>"$T/etc/etc/defaults/rc.conf"
chmod 444 "$T/etc/etc/defaults/rc.conf"
add etc ./etc/defaults/rc.conf
