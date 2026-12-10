#!/bin/sh
# areas.sh ROOT [SETACL]: the areas win-v3.ps1 acts on, made on the server
# as root.  SETACL is a command run as "SETACL DIR" to give w3or its
# OWNER_RIGHTS@ ACL (nothing for the stock area).  Files are made by m1
# so that they inherit what the directory passes on.
R=$1; S=$2
asu() { su -m "$1" -c "$2"; }
for a in w3or w3stock; do
	d=$R/$a
	rm -rf $d; mkdir -p $d; chown 0:3000 $d; chmod 2770 $d
	[ $a = w3or ] && [ -n "$S" ] && $S $d
	for f in c1 c2 c3 c4 c5 c6 c7 c8 c9 c10 c11 c12 c13 rw; do
		asu m1 "umask 002; echo a > $d/$f"
	done
done
chmod 1777 $R
ls -ln $R/w3or $R/w3stock
