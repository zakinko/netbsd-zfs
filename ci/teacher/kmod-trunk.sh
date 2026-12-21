#!/bin/sh
#
# The OpenZFS port follows netbsd-11, where the page daemon's lwp is
# uvm.pagedaemon_lwp; the NFS tree is on current, which has no struct
# uvm to look into and asks uvm_lwp_is_pagedaemon() instead.  Rewrite
# the comparisons before building zfs.kmod against it.
#
#   kmod-trunk.sh <openzfs source>

set -eu
cd "$1"
for f in $(grep -rl pagedaemon_lwp module/os/bsd); do
	sed -e 's/curlwp[[:space:]]*==[[:space:]]*uvm\.pagedaemon_lwp/uvm_lwp_is_pagedaemon(curlwp)/g' \
	    -e 's/curlwp[[:space:]]*!=[[:space:]]*uvm\.pagedaemon_lwp/!uvm_lwp_is_pagedaemon(curlwp)/g' \
	    "$f" >"$f.new"
	cmp -s "$f" "$f.new" && { echo "$f: nothing rewritten" >&2; exit 1; }
	mv "$f.new" "$f"
done
! grep -rn 'uvm\.pagedaemon_lwp' module/os/bsd
