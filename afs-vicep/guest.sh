#!/bin/sh
# Install what is needed in this guest, then run fit.sh and, with
# REAL=1, real.sh.
here=`cd "\`dirname $0\`" && pwd`
cd $here
uname -a
rc=0
trees="base fix"
case `uname -s` in
FreeBSD)
	[ -z "$REAL" ] || pkg install -y gmake perl5 bison flex >/dev/null 2>&1 || echo "NOTE pkg failed"
	trees="base fix both" ;;
NetBSD)
	[ -z "$REAL" ] || PKG_PATH="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/`uname -m`/`uname -r | sed 's/_.*//'`/All" \
	    pkg_add gmake perl bison flex >/dev/null 2>&1 || echo "NOTE pkg_add failed"
	PATH=$PATH:/usr/pkg/bin; export PATH
	trees="base fix both" ;;
SunOS)
	PATH=/usr/xpg4/bin:/usr/pkg/gcc6/bin:/usr/pkg/bin:/usr/gcc/14/bin:/opt/gcc-14/bin:/usr/bin:/usr/sbin:/sbin:/usr/ccs/bin:/usr/sfw/bin:/opt/csw/bin:/opt/ooce/bin; export PATH
	if gcc --version >/dev/null 2>&1; then :; else
		pkg install -q developer/gcc-14 developer/build/gnu-make 2>&1 | tail -3
	fi
	CC=gcc; export CC
	SOLARISCC=$here/suncc; export SOLARISCC
	chmod +x $here/suncc ;;
esac
for p in ${CC-cc} gmake make perl bison flex yacc lex; do command -v $p; done
sh $here/fit.sh || rc=1
if [ -n "$REAL" ]; then unset CC; sh $here/real.sh $trees || rc=1; fi
echo "GUEST done rc=$rc"
exit $rc
