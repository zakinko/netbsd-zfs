#!/bin/sh
# On the runner: the other-host side for the OpenBSD guest, as in the
# 2026-12-03 ob-ext.sh.  Calls go in through qemu's user network, so the
# guest sees them come from the slirp host address.  Patched daemons only.
set -u
H=$(cd $(dirname $0) && pwd); T=$H/nfst-linux
cc -O -Wall -Wno-error=incompatible-pointer-types -I/usr/include/tirpc -o $T $H/nfst.c -ltirpc || exit 1
g() { ssh openbsd "PATH=/sbin:/usr/sbin:/bin:/usr/bin:/root/t; $*"; }
say() { echo; echo "== $*"; }
L=/var/log/lockdbg.log
mark() { g "wc -l <$L" | tr -d ' '; }
since() { g "sed -n '$(( $1 + 1 )),\$p' $L" | sed 's/^[A-Z][a-z]* *[0-9]* //'; }
pt() { g "rpcinfo -p" | awk -v p=$1 -v t=$2 '$1==p && $3==t {print $4; exit}'; }
MON=$(ps -eo args | grep '[q]emu-system' | tr ' ' '\n' | grep -A1 '^-monitor$' | tail -1)
echo "qemu monitor: $MON"
mon() {
	case $MON in
	unix:*) a=${MON#unix:}; a=${a%%,*}; printf '%s\n' "$1" | socat - UNIX-CONNECT:$a ;;
	tcp:*) a=${MON#tcp:}; a=${a%%,*}; printf '%s\n' "$1" | nc -q 2 ${a%:*} ${a##*:} ;;
	*) echo "no monitor"; return 1 ;;
	esac
}
fwd() { mon "hostfwd_add $1:127.0.0.1:$2-:$3" >/dev/null; }
g 'sysctl -n kern.version | head -1; sha256 /usr/sbin/rpc.statd /usr/sbin/rpc.lockd /usr/sbin/portmap'
g "sh $H/guest.sh ext-prep"
fwd tcp 47201 $(pt 100024 tcp); fwd udp 47201 $(pt 100024 udp)
fwd udp 47202 $(pt 100021 udp)
fwd udp 47111 111; fwd tcp 47111 111
mon "info usernet" | grep -E '47[0-9]{3}' | head

say "statd from the other host: the four local procedures, over tcp and udp"
m=$(mark)
g 'nfst statd 127.0.0.1 stat obself'
for pr in tcp udp; do for w in simu mon unmon unmonall; do
	NFST_PORT=47201 NFST_PROTO=$pr $T statd 127.0.0.1 $w obself 2>&1 | sed "s/^/  [$pr] /"
done; done
g 'nfst statd 127.0.0.1 stat obself'
sleep 1; since $m

say "lockd from the other host: NLM_SM_NOTIFY (udp) naming a client that holds a lock"
m=$(mark)
g 'nfst nlm 127.0.0.1 /export f lock obself 100 1; echo "  server file: $(lk /export/f flocktry)"'
NFST_PORT=47202 NFST_PROTO=udp $T smnotify 127.0.0.1 obself 3 2>&1 | sed "s/^/  [udp] /"
sleep 2
g 'echo "  after (want: still locked) server file: $(lk /export/f flocktry)"'
g 'nfst nlm 127.0.0.1 /export f unlock obself 100; echo "  server file: $(lk /export/f flocktry)"'
sleep 1; since $m

say "portmap CALLIT from the other host (refused ones get no answer: Timed out)"
m=$(mark)
NFST_PORT=47111 $T callit 127.0.0.1 100005 3 0 2>&1 | sed 's/^/  mountd NULL (control): /'
NFST_PORT=47111 $T callit 127.0.0.1 100024 1 0 2>&1 | sed 's/^/  statd NULL (control): /'
NFST_PORT=47111 $T callit 127.0.0.1 100024 1 1 2>&1 | sed 's/^/  SM_STAT: /'
NFST_PORT=47111 $T callit 127.0.0.1 100021 0 1 2>&1 | sed 's/^/  NLM_SM_NOTIFY: /'
sleep 1; since $m

say "still up"
g 'sysctl -n kern.version | head -1; ps -axo pid,command | grep -E "rpc\.|portmap" | grep -v grep; dmesg | tail -3'
