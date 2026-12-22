#!/bin/sh
#
# Judge a log of scene-local.sh or scene-nfs.sh.
#
#   or     every action PASS
#   as     every action PASS but "chmod 000": under aclscope=directory
#          the owner's mode bits limit everyone, as in AFS, so a mode
#          without r and w takes the file from the group too, with the
#          ACL left as it is.  It must come out BROKEN, and nothing else.
#   plain  the control: at least one BROKEN, or the test cannot see a
#          broken area
#
#   verdict.sh LOG ACTIONS
set -u
LOG=$1; N=$2
bad=0
p=$(grep -c '^PASS or ' "$LOG"); b=$(grep -c '^BROKEN or ' "$LOG")
echo "or: PASS $p BROKEN $b of $N"
[ "$p" -eq "$N" ] && [ "$b" -eq 0 ] || bad=1
p=$(grep -c '^PASS as ' "$LOG"); b=$(grep -c '^BROKEN as ' "$LOG")
k=$(grep -c '^BROKEN as chmod 000 .*: m2 cannot read$' "$LOG")
echo "as: PASS $p BROKEN $b of $N (chmod 000, the AFS rule: $k)"
[ "$p" -eq $((N - 1)) ] && [ "$b" -eq 1 ] && [ "$k" -eq 1 ] || bad=1
b=$(grep -c '^BROKEN plain ' "$LOG"); p=$(grep -c '^PASS plain ' "$LOG")
echo "plain (control): BROKEN $b PASS $p of $N"
# A failed mount breaks every action; the control has to pass some.
[ "$p" -gt 0 ] && [ $((p + b)) -eq "$N" ] || bad=1
[ "$b" -gt 0 ] || { echo "the control broke nothing: the test cannot see a broken area"; bad=1; }
exit $bad
