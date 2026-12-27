#!/bin/sh
# Run fit.c with the two functions of each tree, for each kind of code
# that $CC makes here.  Fails unless the patched ones ran and were right.
cd "`dirname $0`" || exit 1
CC=${CC-cc}
os="`uname -s` `uname -r` `uname -m`"
bad=0 ran=0
echo 'int main(int c, char **v) { volatile char b[8]; b[c] = 1; return b[c] - 1; }' > one.c
# NetBSD's AddressSanitizer does not start with ASLR on.
[ `uname -s` != NetBSD ] || sysctl -w security.pax.aslr.enabled=0 >/dev/null 2>&1
$CC --version 2>/dev/null | head -1
for m in "" -m32 -m64; do
for o in "-O0" "-O2" "-O1 -fsanitize=address -fno-omit-frame-pointer" "-O2 -D_FORTIFY_SOURCE=2"; do
	[ -z "$m" ] || [ "$o" = -O2 ] || continue
	case $o in *sanitize*)
		if $CC $m $o -o one one.c >/dev/null 2>&1 && (ulimit -t 30; ASAN_OPTIONS=detect_leaks=0 ./one) >/dev/null 2>&1; then :; else
			echo "FIT none | $os | $CC $m $o | not usable here"
			continue
		fi ;;
	esac
	for t in base fix; do
		x=fit.$t/fit
		if $CC $m $o -Ifit.$t -o $x fit.c > fit.$t/cc.out 2>&1; then :; else
			echo "FIT $t | $os | $CC $m $o | cannot build"
			continue
		fi
		# A crash leaves its files behind.
		rm -rf ${VP-/vicep}a
		# The unpatched one may go round for ever.
		(ulimit -t 120; ASAN_OPTIONS=detect_leaks=0 ./$x) > fit.$t/out 2>&1
		s=$?
		echo "FIT $t | $os | $CC $m $o | exit $s | `egrep 'lengths checked|ERROR: Addr|overflow|smashing' fit.$t/out | head -1 | cut -c1-80` | first: `grep '^len [0-9]' fit.$t/out | head -1`"
		if [ $t = fix ]; then
			ran=`expr $ran + 1`
			[ $s = 0 ] && grep 'lengths checked, 0 wrong' fit.$t/out >/dev/null || { bad=1; head -20 fit.$t/out; }
		fi
	done
done
done
[ $ran -gt 0 ] || { echo "FIT nothing ran"; cat fit.fix/cc.out; exit 1; }
exit $bad
