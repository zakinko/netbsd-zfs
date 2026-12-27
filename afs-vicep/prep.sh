#!/bin/sh
# Make a configured-for-nothing tree of each ref, so that the other
# systems do not need the autotools.
set -ex
sudo apt-get -qq update >/dev/null
sudo apt-get -qq install -y autoconf automake libtool bison flex perl >/dev/null
for r in vice-long-path-base:base vice-long-path:fix vicep-both:both; do
	d=${r#*:}
	git clone -q --depth 1 -b ${r%:*} https://github.com/zakinko/openafs.git $d
	(cd $d && patch -f -p0 -s < ../afs-vicep/nbsd.patch && ./regen.sh -q >/dev/null 2>&1 &&
	    git log -1 --format='%h %s' > REF && cat REF && rm -rf .git)
	mkdir -p afs-vicep/fit.$d
	awk '/^static int$/ { h = 1; next }
	    h && /^VIs(Always|Never)Attach\(/ { p = 1; print "static int" }
	    { h = 0 } p { print } p && /^}/ { p = 0 }' \
	    $d/src/vol/partition.c > afs-vicep/fit.$d/funcs.h
	[ "$(grep -c '^VIs' afs-vicep/fit.$d/funcs.h)" = 2 ]
	tar --format=ustar --owner=0 --group=0 -czf afs-vicep/$d.tar.gz $d
done
