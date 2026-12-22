#!/bin/sh
#
# With "ssh netbsd" reaching a stock NetBSD 11.0/amd64: lay the tar.gz
# over it with its own install.sh, reboot, and check that the new kernel
# came up and the old one is kept.
#
#   test-overlay.sh <tar.gz>

set -eu
TGZ=$1
NAME=$(basename "$TGZ" .tar.gz)
ssh netbsd 'uname -a'
old=$(ssh netbsd 'sysctl -n kern.boottime')
scp -q "$TGZ" netbsd:/var/tmp/
ssh netbsd "cd /var/tmp && tar -xzf $NAME.tar.gz && sh $NAME/install.sh"
ssh netbsd '(sleep 2; shutdown -r now) >/dev/null 2>&1 &' || :
i=0; new=
while [ $i -lt 60 ]; do
	sleep 5; i=$((i + 1))
	new=$(ssh -o ConnectTimeout=5 netbsd 'sysctl -n kern.boottime' 2>/dev/null) || new=
	[ -n "$new" ] && [ "$new" != "$old" ] && break
	new=
done
[ -n "$new" ] || { echo "did not come back"; exit 1; }
ssh netbsd "uname -a; ls -l /netbsd /netbsd.old; cat /var/tmp/$NAME/KERNEL_VERSION"
[ "$(ssh netbsd 'uname -r')" = "$(ssh netbsd "cat /var/tmp/$NAME/KERNEL_VERSION")" ] ||
    { echo "the new kernel is not running"; exit 1; }
scp -q "$(dirname "$0")/regress/install.sh" netbsd:/var/tmp/regress-install.sh
ssh netbsd "sh /var/tmp/regress-install.sh /var/tmp $NAME" || exit 1
echo OVERLAY-OK
