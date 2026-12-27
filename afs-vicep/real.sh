#!/bin/sh
# real.sh TREE...: build volinfo of each tree and let it look at the
# vice partitions, one of which has something mounted deep below it.
# /vicepa and /vicepc (AlwaysAttach) must be found, /vicepb
# (NeverAttach) and the deep ones not.
here=`cd "\`dirname $0\`" && pwd`
W=${W-/var/oafs-real}
mkdir -p $W && cd $W || exit 1
os="`uname -s` `uname -r` `uname -m`"
MAKE=make; (gmake --version) >/dev/null 2>&1 && MAKE=gmake
J=${J-4}
fail=0
N=`awk 'BEGIN { for (i = 0; i < 120; i++) printf "0"; exit }' </dev/null`
L=`awk 'BEGIN { for (i = 0; i < 245; i++) printf "0"; exit }' </dev/null`

# How to give this system a file system at $1.
case `uname -s` in
SunOS)
	if command -v zpool >/dev/null; then
	mkfile 200m $W/zp.img && zpool create -m none vp $W/zp.img || exit 1
	z=0
	mnt() { z=`expr $z + 1`; zfs create -o mountpoint=$1 vp/d$z; }
	else
	# Before ZFS: UFS on lofi.
	z=0
	mnt() {
		z=`expr $z + 1`
		mkfile 8m $W/u$z && d=`lofiadm -a $W/u$z` && mkdir -p $1 &&
		echo y | newfs `echo $d | sed 's,/lofi/,/rlofi/,'` >/dev/null 2>&1 &&
		mount -F ufs $d $1
	}
	fi ;;
*)
	mnt() { mkdir -p $1 && mount -t tmpfs tmpfs $1; } ;;
esac
note() { echo "NOTE | $os | $*"; }
fst() { case `uname -s` in *BSD|DragonFly) echo "/dev/null $1 ffs rw 0 0" >> /etc/fstab ;; esac; }
mkdir -p /vicepa /vicepb /vicepc
for d in /vicepa /vicepb; do mnt $d || note "cannot mount $d"; fst $d; done
touch /vicepb/NeverAttach /vicepc/AlwaysAttach

for t in "$@"; do
	gzip -dc $here/$t.tar.gz | tar xf - || exit 1
	(cd $t && ${CONFIG_SHELL-sh} ./configure $CONFARGS --disable-kernel-module --disable-gtx \
	    --enable-warnings --enable-namei-fileserver) > $t.conf 2>&1 || {
		tail -15 $t.conf; echo "REAL $t | $os | configure failed"; fail=1; continue; }
	eval `grep '^AFS_SYSNAME=' $t/config.log | head -1`; note "sysname $AFS_SYSNAME"
	# FreeBSD newer than the ones master knows: use the nearest.
	if [ ! -f $t/src/config/param.$AFS_SYSNAME.h ]; then
		case $AFS_SYSNAME in
		*_11?) p=113 ;; *_12?) p=123 ;; *_13?) p=131 ;; *_1[4-9]?) p=141 ;; *) p= ;;
		esac
		[ -z "$p" ] || (cd $t/src/config && cp param.amd64_fbsd_$p.h param.$AFS_SYSNAME.h) &&
		    note "param.h of FreeBSD $p"
	fi
	(cd $t && $MAKE -j$J -k vol) > $t.build 2>&1
	[ -f $t/src/vol/volinfo ] || (cd $t && $MAKE -k vol) >> $t.build 2>&1
	grep 'partition\.c[:"]' $t.build | egrep -i 'warning|error'
	V=$W/$t/src/vol/volinfo
	[ -f $V ] || {
		egrep -n 'Error [0-9]|error:' $t.build | head -8; tail -15 $t.build
		echo "REAL $t | $os | volinfo did not build"; fail=1; continue; }
done
OLDLP=$LD_LIBRARY_PATH
run() {
	for t in "$@"; do
		[ -f $W/$t/src/vol/volinfo ] || continue
		LD_LIBRARY_PATH=`find $W/$t -name 'lib*.so*' | while read f; do dirname $f; done | sort -u | tr '\n' ':'`$OLDLP
		export LD_LIBRARY_PATH
		$W/$t/src/vol/volinfo > $t.out 2>&1; s=$?
		LD_LIBRARY_PATH=$OLDLP
		got=`sed -n 's/^Processing Partition \(.*\):$/\1/p' $t.out | sort | tr '\n' ' '`
		echo "REAL $t | $os | $what | exit $s | $got"
		if [ $t != base ]; then
			[ "$s $got" = "0 /vicepa /vicepc " ] || { fail=1; head -20 $t.out; }
		fi
	done
}
what="short paths"; run "$@"
for D in $N $L; do
	n=`expr $D : '.*'`
	mnt /vicepa/$D || note "cannot mount below /vicepa at $n bytes"
	fst /vicepa/$D
	what="and one below /vicepa, $n bytes"; run "$@"
done
exit $fail
