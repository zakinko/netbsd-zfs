#!/bin/sh
# Why cp -p from the ZFS root to a file system without ACLs fails.
PATH=/sbin:/usr/sbin:/bin:/usr/bin; export PATH
cd /root
ls -l /netbsd
getfacl /netbsd
cp -p /netbsd /tmp/k1; echo "cp -p /netbsd: $?"
touch f444; chmod 444 f444; getfacl f444
cp -p f444 /tmp/f1; echo "cp -p f444: $?"
touch f644; getfacl f644
cp -p f644 /tmp/f2; echo "cp -p f644: $?"
getfacl /
mkdir d; getfacl d
zfs get -H aclmode,aclinherit,acltype,aclscope rpool/ROOT 2>&1
mount | grep ' /tmp '
cc -o /var/tmp/probe-acl /var/tmp/probe-acl.c && /var/tmp/probe-acl /netbsd f444 f644 d
