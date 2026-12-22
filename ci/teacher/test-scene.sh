#!/bin/sh
#
# With "ssh netbsd" reaching the system under test: build the scene on
# it, run it there and from this Linux runner over NFSv4.1, and judge
# both.  Logs go to OUT.
#
#   test-scene.sh OUT

set -u
TOP=$(cd "$(dirname "$0")/../.." && pwd)
OUT=$1
mkdir -p "$OUT"
T=$TOP/ci/teacher
# Every remote step has a time limit and says so if it runs out, so that a
# stop names itself instead of using up the job.
step() {
	n=$1; shift
	"$@"; rc=$?
	[ $rc = 124 ] && echo "STEP $n TIMED OUT: $*" | cut -c1-200 >&2
	return $rc
}
# sshd gives a command run as root /usr/bin:/bin only; the scene needs
# /sbin and /usr/sbin, so each command sets PATH itself.
scp -q "$T/scene-server.sh" "$T/scene-local.sh" netbsd:/var/tmp/
step scene-server timeout 600 ssh netbsd 'PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/pkg/sbin:/usr/pkg/bin; export PATH; sh /var/tmp/scene-server.sh' 2>&1 | tee "$OUT/scene-server.txt"
grep -q SCENE-SERVER-READY "$OUT/scene-server.txt" || exit 1
step scene-local timeout 600 ssh netbsd 'PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/pkg/sbin:/usr/pkg/bin; export PATH; sh /var/tmp/scene-local.sh' 2>&1 | tee "$OUT/scene-local.txt"
ssh -f -N -o ExitOnForwardFailure=yes -L 2049:127.0.0.1:2049 netbsd
sleep 2
step scene-nfs timeout 1200 sh "$T/scene-nfs.sh" "$OUT/scene-nfs.txt"
step dmesg timeout 60 ssh netbsd 'PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/pkg/sbin:/usr/pkg/bin; export PATH; dmesg | tail -30' >"$OUT/dmesg.txt" 2>&1
scp -q "$T/vnd-race.sh" "$T/vnd-race.c" netbsd:/var/tmp/
step vnd-race timeout 1800 ssh netbsd 'PATH=/sbin:/usr/sbin:/bin:/usr/bin:/usr/pkg/sbin:/usr/pkg/bin; export PATH; sh /var/tmp/vnd-race.sh /var/tmp' 2>&1 | tee "$OUT/vnd-race.txt"
# cp -p from ZFS to a file system without NFSv4 ACLs (tmpfs): libc has
# to take ZFS's ACL from the mode as trivial, or cp fails.
step cp-p timeout 120 ssh netbsd 'PATH=/sbin:/usr/sbin:/bin:/usr/bin; export PATH; mount | grep " on /tmp "; touch /scene/plain/cpf; cp -p /scene/plain/cpf /tmp/cpf; echo "cp -p rc=$?"; ls -l /tmp/cpf' 2>&1 | tee "$OUT/cp-p.txt"
step mkdir timeout 60 ssh netbsd 'mkdir -p /var/tmp/regress'
scp -q "$T/regress/server.sh" "$T/regress/rst.c" "$T/regress/aio-user.c" "$T/regress/aio-dev.c" netbsd:/var/tmp/regress/
step regress timeout 900 ssh netbsd 'sh /var/tmp/regress/server.sh /var/tmp/regress' 2>&1 | tee "$OUT/regress-server.txt"
r=0
echo "=== review regressions"; grep -q REGRESS-SERVER-OK "$OUT/regress-server.txt" && echo "aio, nfsv4d: ok" || { echo "aio, nfsv4d: FAILED"; r=1; }
echo "=== kern/60104"; grep -q VND-RACE-OK "$OUT/vnd-race.txt" && echo "vnd: no panic" || { echo "vnd: FAILED"; r=1; }
# The tar.gz keeps 11.0's libc, whose cp -p fails here (a known limit):
# test-overlay sets CP_P_RC=1.
echo "=== cp -p"; grep -q "cp -p rc=${CP_P_RC:-0}" "$OUT/cp-p.txt" && echo "cp -p: ok" || { echo "cp -p: FAILED"; r=1; }
echo "=== local"; sh "$T/verdict.sh" "$OUT/scene-local.txt" 8 || r=1
echo "=== NFSv4.1 from Linux"; sh "$T/verdict.sh" "$OUT/scene-nfs.txt" 8 || r=1
exit $r
