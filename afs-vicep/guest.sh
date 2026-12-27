#!/bin/sh
# Install what is needed in this guest, then run fit.sh and, with
# REAL=1, real.sh.
here=`cd "\`dirname $0\`" && pwd`
cd $here
PATH=$PATH:/sbin:/usr/sbin:/usr/pkg/bin:/usr/pkg/sbin; export PATH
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
	# sh before 11 does not take configure's substitutions.
	CONFIG_SHELL=/bin/ksh; export CONFIG_SHELL
	trees="base fix both" ;;
SunOS)
	PATH=/usr/xpg4/bin:/usr/pkg/gcc6/bin:/usr/pkg/bin:/usr/gcc/14/bin:/opt/gcc-14/bin:/usr/bin:/usr/sbin:/sbin:/usr/ccs/bin:/usr/sfw/bin:/opt/csw/bin:/opt/ooce/bin; export PATH
	if gcc --version >/dev/null 2>&1; then :; else
		case `uname -v` in
		omnios*) for g in 14 13 12 11; do pkg install -q developer/gcc$g && break; done
			pkg install -q build-essential ;;
		tribblix*) zap install-overlay develop 2>&1 | tail -5 ;;
		*) pkg install -q developer/gcc-14 developer/build/gnu-make 2>&1 | tail -3 ;;
		esac
		for d in /opt/gcc-*/bin /usr/gcc/*/bin /usr/versions/gcc-*/bin; do
			[ ! -x $d/gcc ] || PATH=$PATH:$d
		done
	fi
	if command -v gencat >/dev/null; then :; elif command -v pkg >/dev/null; then
		g=`pkg search -H -o pkg.name path:usr/bin/gencat | head -1`
		pkg install -q ${g:-text/locale}
	fi
	CC=gcc; export CC
	if command -v as >/dev/null; then :; else
		a=`gcc -print-prog-name=as`
		[ -x "$a" ] || a=`ls /usr/gnu/bin/as /usr/bin/gas /opt/*/bin/gas 2>/dev/null | head -1`
		echo "as is $a"; mkdir -p /var/asbin && ln -s $a /var/asbin/as && PATH=$PATH:/var/asbin
	fi
	SOLARISCC=$here/suncc; export SOLARISCC
	# With a 64-bit gcc config.guess says x86_64, which has no sysname
	# before Solaris 11.
	case `uname -r` in 5.9|5.10) CONFARGS=--build=i386-pc-solaris2.`uname -r | sed 's/^5\.//'`; export CONFARGS ;; esac
	chmod +x $here/suncc ;;
esac
for p in ${CC-cc} gmake make perl bison flex yacc lex; do command -v $p; done
sh $here/fit.sh || rc=1
if [ -n "$REAL" ]; then unset CC; sh $here/real.sh $trees || rc=1; fi
echo "GUEST done rc=$rc"
exit $rc
