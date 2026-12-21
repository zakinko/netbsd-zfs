#!/bin/sh
#
# Judge a log of scene-local.sh or scene-nfs.sh: no BROKEN in or and as,
# at least one in plain, and every action of or and as seen.
#   verdict.sh LOG ACTIONS
set -u
LOG=$1; N=$2
bad=0
for a in or as; do
	p=$(grep -c "^PASS $a " "$LOG")
	b=$(grep -c "^BROKEN $a " "$LOG")
	echo "$a: PASS $p BROKEN $b of $N"
	[ "$p" -eq "$N" ] && [ "$b" -eq 0 ] || bad=1
done
b=$(grep -c '^BROKEN plain ' "$LOG")
echo "plain (control): BROKEN $b of $N"
[ "$b" -gt 0 ] || { echo "the control broke nothing: the test cannot see a broken area"; bad=1; }
exit $bad
