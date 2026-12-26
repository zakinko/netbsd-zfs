#!/bin/sh
#
# Run as root in a FreeBSD VM.  A file system is mounted at /vicepa of a
# jail; print what getmntinfo() returns there for each enforce_statfs.
#
set -ex
J=/var/j
mkdir -p $J/vicepa
mount -t tmpfs tmpfs $J
mkdir -p $J/vicepa
mount -t tmpfs tmpfs $J/vicepa
cat > /var/m.c <<'C'
#include <sys/param.h>
#include <sys/ucred.h>
#include <sys/mount.h>
#include <stdio.h>
int
main(void)
{
	struct statfs *m = NULL;
	int i, n = getmntinfo(&m, MNT_NOWAIT);

	for (i = 0; i < n; i++)
		printf("  %s on %s\n", m[i].f_mntfromname, m[i].f_mntonname);
	return (n <= 0);
}
C
cc -static -Wall -o $J/m /var/m.c
sysctl security.jail.enforce_statfs || true
echo "=== default"; jail -c path=$J command=/m
for e in 2 1 0; do
	echo "=== enforce_statfs=$e"
	jail -c path=$J enforce_statfs=$e command=/m
done
