#!/bin/sh
#
# On the server, as root, after scene-server.sh: what m1, a member of
# scnproj, can do to the group's access to a file of m1's own in each area.
# Every action (the first, true, is none: the area as it is) starts
# from a fresh file and is followed by the same
# question: can m2 still read and write it, and is out still kept out.
#
#   PASS <area> <action>   the group's access is as it was
#   BROKEN <area> <action> it is not
#
# or and as must have no BROKEN.  plain must have at least one: that is
# today's behaviour, and the proof the test can see a broken area.

set -u
export LD_LIBRARY_PATH=/lib
as() { su -m "$1" -c "$2" </dev/null >/dev/null 2>&1; }

check() {	# area action rc
	f=$1/area/f
	r=ok
	as m2 "cat $f" || r="m2 cannot read"
	[ "$r" = ok ] && { as m2 "echo m2 >> $f" || r="m2 cannot write"; }
	# out has to be able to run something there at all, or a refused
	# cat says nothing.
	[ "$r" = ok ] && { as out "test -e $1/area" || r="out cannot even look"; }
	[ "$r" = ok ] && { as out "cat $f" && r="out can read"; }
	n=$(getfacl -q "$f" 2>/dev/null | grep -c 'group:scnproj' || :)
	if [ "$r" = ok ]; then
		echo "PASS ${1#/scene/} $2 (rc=$3)"
	else
		echo "BROKEN ${1#/scene/} $2 (rc=$3): $r"
	fi
	getfacl -q "$f" 2>&1 | sed 's/^/      /'
}

act() {		# area action-as-m1
	f=$1/area/f
	rm -f "$f"
	as m1 "umask 077; echo m1 > $f"
	as m1 "$2"; rc=$?
	check "$1" "$2" $rc
}

for a in /scene/or /scene/as /scene/plain; do
	f=$a/area/f
	act $a "true"
	act $a "chmod 600 $f"
	act $a "chmod 000 $f"
	act $a "chmod 777 $f"
	act $a "setfacl -b $f"
	act $a "setfacl -m u:out:r::allow $f"
	act $a "setfacl -a 0 g:scnproj:rw::deny $f"
	act $a "cp -p /etc/motd $f"
done
