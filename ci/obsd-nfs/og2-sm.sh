#!/bin/sh
# in the guest, fixed rpc.statd only: 0003.  Monitors registered under several
# my_ids from the loopback address; SM_UNMON_ALL for one of them must drop
# that one's and leave the others, which SM_NOTIFY then shows.
PATH=/sbin:/usr/sbin:/bin:/usr/bin:/root/t; export PATH
say() { echo; echo "== $*"; }
T=$(cat /root/tree); o=$T/usr.sbin/rpc.statd/rpc.statd; [ -f $o ] || o=$T/usr.sbin/rpc.statd/obj/rpc.statd
[ "$(sha256 -q /usr/sbin/rpc.statd)" = "$(sha256 -q $o)" ] || { echo "not the built rpc.statd; nothing sent"; exit 1; }
echo "rpc.statd $(sha256 -q /usr/sbin/rpc.statd | cut -c1-16) (built $(sha256 -q $o | cut -c1-16), snapshot $(sha256 -q /usr/sbin/rpc.statd.snap | cut -c1-16))"
L=/var/log/lockdbg.log
mark() { wc -l <$L | tr -d ' '; }
since() { sed -n "$(( $1 + 1 )),\$p" $L | sed 's/^[A-Z][a-z]* *[0-9]* //'; }
sp() { pgrep -x rpc.statd | tr '\n' ' '; }
st() { echo "  server file /export/f: $(lk /export/f flocktry)"; }
PA=1073742081; PB=1073742082		# 0x40000101, 0x40000102: transient program numbers
A="localhost $PA 1 1"; A2="localhost $PA 1 2"; B="localhost $PB 1 1"
p0=$(sp); echo "rpc.statd pid: $p0"
t0=$(cat /root/lockd.started); while [ $(( $(date +%s) - t0 )) -lt 40 ]; do sleep 2; done

say "two callback services"
nfst smcb $PA 900 >/root/cbA.log 2>&1 &
nfst smcb $PB 900 >/root/cbB.log 2>&1 &
sleep 2; cat /root/cbA.log /root/cbB.log
nA=1; nB=1
show() {
	sleep ${1:-6}
	echo "  service A ($PA) got:"; sed -n "$((nA + 1)),\$p" /root/cbA.log | sed 's/^/    /'
	echo "  service B ($PB) got:"; sed -n "$((nB + 1)),\$p" /root/cbB.log | sed 's/^/    /'
	nA=$(wc -l </root/cbA.log | tr -d ' '); nB=$(wc -l </root/cbB.log | tr -d ' ')
}
notify() {
	NFST_PROTO=udp nfst statd 127.0.0.1 notify localhost $1
	NFST_PROTO=udp nfst statd 10.0.2.15 notify obself $1
}

say "SM_MON from 127.0.0.1: localhost for A and B; obself for A, A with procedure 2, and B; lockd monitors obself for an NLM lock"
m=$(mark)
nfst statd 127.0.0.1 mon localhost $A
nfst statd 127.0.0.1 mon localhost $B
nfst statd 127.0.0.1 mon obself $A
nfst statd 127.0.0.1 mon obself $A2
nfst statd 127.0.0.1 mon obself $B
nfst nlm 127.0.0.1 /export f lock obself 100 1; st
sleep 1; since $m

say "round 1 (control): SM_NOTIFY for localhost and obself, state 3; every monitor is called"
m=$(mark); notify 3; show; st; since $m | grep -v -E 'portmap'

say "SM_UNMON_ALL with A's my_id ($A)"
nfst nlm 127.0.0.1 /export f lock obself 101 1; st
m=$(mark)
nfst statd 127.0.0.1 unmonall x $A
echo "rpc.statd pid: $(sp) (before: $p0)"; sleep 1; since $m

say "round 2: state 5; A procedure 1 must get nothing, A procedure 2 (obself), B and lockd must still be called"
m=$(mark); notify 5; show; st; since $m | grep -v -E 'portmap'

say "SM_UNMON_ALL with a my_id nobody registered, then round 3: state 7, same as round 2"
nfst nlm 127.0.0.1 /export f lock obself 102 1; st
m=$(mark)
nfst statd 127.0.0.1 unmonall x nosuchhost 1073742099 1 1
notify 7; show; st; since $m | grep -v -E 'portmap'

say "SM_UNMON_ALL for A procedure 2 and for B; round 4: state 9, only lockd is left"
nfst nlm 127.0.0.1 /export f lock obself 103 1; st
m=$(mark)
nfst statd 127.0.0.1 unmonall x $A2
nfst statd 127.0.0.1 unmonall x $B
notify 9; show; st; since $m | grep -v -E 'portmap'

say "SM_UNMON_ALL with lockd's my_id (localhost 100021 0 1); round 5: state 11, nobody is called and the lock stays"
nfst nlm 127.0.0.1 /export f lock obself 104 1; st
m=$(mark)
nfst statd 127.0.0.1 unmonall x localhost 100021 0 1
notify 11; show; st; since $m | grep -v -E 'portmap'
nfst nlm 127.0.0.1 /export f unlock obself 104; st

say "after"
echo "rpc.statd pid: $(sp) (before: $p0)"
nfst statd 127.0.0.1 stat localhost
pkill -TERM -x nfst; sleep 1
rpcinfo -p | grep -c -E "$PA|$PB"
grep -c -E 'refused|ignored' $L
