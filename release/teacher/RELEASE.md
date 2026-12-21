NetBSD/amd64 to try group-shared directories on ZFS whose members cannot
undo the group's access to a file they own, by chmod or by changing its
ACL, on the server and over NFSv4.  Two ways are in it, OWNER_RIGHTS@
(draft-ietf-nfsv4-acls-update-06, 8.4.3) and aclscope=directory, a ZFS
property under which only directories carry ACLs, as in AFS.

This is work in progress, not NetBSD as released.  Please try it on a
machine or VM you can reinstall.

## What is here

- `NetBSD-11.99.10-amd64.iso`: an install CD.  sysinst offers "Use default
  partition sizes, root on ZFS"; the installed system boots with its root
  in the pool `rpool`.
- `netbsd-zfs-acl-11.99.10-for-11.0-amd64.tar.gz`: the same kernel, modules
  and ZFS, to lay over an installed NetBSD 11.0/amd64.
- `SHA256`, and `test-logs.tar.gz` with the logs of the tests below.

Both come from one build of:

- NetBSD: zakinko/NetBSD-src, branch nfsv41-aclscope-v1, commit
  c5d16eed399a36db3fd40760fae11f171ad755f9.  This is NetBSD-current with the NFSv4.0/4.1 server
  (sys/fs/nfsv4, sys/oncrpc), so the kernel calls itself 11.99.10.  On top
  of it, from this repository's ci/teacher/patches: the root-on-ZFS
  installer and kernel changes (03-05), nfsv4 in the modules set list
  (06), and the fixes for kern/60104, the use-after-free of vnd(4) and
  cgd(4) units opened while being destroyed, as sent to the PR (07, 08).
  The zpool import scan runs into that one.
- ZFS: zakinko/zfs, branch bsd-aclscope-v5, commit e832f511a02b016c7c1c097bc0e087eb751e169a
  (OpenZFS with a NetBSD port, OWNER_RIGHTS@ and aclscope=directory),
  in place of NetBSD's own ZFS, with one fix to a test Makefile
  (ci/teacher/zfs-patches).
- `/usr/sbin/nfsv4d` and `/etc/rc.d/nfsv4d`, which start the NFSv4
  server.  Base nfsd(8) is not used for it.

## Installing

The ISO: boot it, install as usual, and choose the root-on-ZFS layout
at the partitioning question.

The pool the installer makes has the newer pool features disabled
(large_dnode and everything after it), acl_owner_rights among them, so
before trying OWNER_RIGHTS@ in rpool:

    zpool set feature@acl_owner_rights=enabled rpool

scene-server.sh does this itself.  A pool made after installing, by
zpool create, has it enabled already.

The tar.gz, on NetBSD 11.0/amd64, as root:

    tar -xzf netbsd-zfs-acl-11.99.10-for-11.0-amd64.tar.gz
    sh netbsd-zfs-acl-11.99.10-for-11.0-amd64/install.sh
    shutdown -r now

install.sh puts in /netbsd, /stand/amd64/11.99.10/modules, the OpenZFS
commands and libraries (replacing the base ones of the same names),
and setfacl/getfacl that know owner_rights@.  It first keeps the old
kernel as /netbsd.old and every file it replaces in
/var/backups/netbsd-zfs-acl/replaced.tar; `cp -p /netbsd.old /netbsd`,
`tar -C / -xpf /var/backups/netbsd-zfs-acl/replaced.tar` and a reboot
put things back.

## Trying the scene

`scene-server.sh` (in the tar.gz directory, and ci/teacher here) makes
it on a fresh system, as root: group proj with members m1 and m2, a user
out who is in neither, and three areas, each a directory root:proj 770:

    /tank/or/area     aclmode=passthrough, with
                        owner_rights@:c:fd:allow
                        g:proj:rwxpDdaARWcs:fd:allow
    /tank/as/area     aclscope=directory, with only
                        g:proj:rwpdaARWcs:fdi:allow
                        g:proj:rwxpDaRcs:d:allow
    /tank/plain/area  for comparison, g:proj:rwxpDdaARWcs:fd:allow alone

The group's entries leave out write_acl (C) and write_owner (o).
owner_rights@ with read_acl only takes away the owner's implicit right
to change the ACL and, with it, the mode.  It then exports the three
over NFSv4 and starts the server (`/etc/rc.d/nfsv4d onestart`).

`scene-local.sh` then has m1 create a file in each area and try to
shut m2 out of it (chmod 600, 000, 777, setfacl -b, setfacl -m adding
out, setfacl adding a deny for proj, cp -p), checking each time that
m2 can still read and write it and that out cannot read it.

## What was tested

Each form was installed under qemu (KVM) and the scene run on it, on
the server and from a Linux client (Ubuntu 24.04, NFSv4.1, nfs4-acl-tools)
doing the same with chmod and nfs4_setfacl:

    ISO (installed with root on ZFS, scene in rpool/tank)
                       on the server    over NFSv4.1
      or               8 of 8 held      8 of 8 held
      as               7 of 8 held      7 of 8 held (chmod 000, below)
      plain            broken 2 times   broken 2 times, as expected
    tar.gz over 11.0   the same figures, in a pool on a file

aclscope=directory follows AFS for modes: the owner's rwx bits limit
everyone, so m1's chmod 000 leaves the ACL alone but takes reading and
writing from the group too, until m1 or root gives the bits back.
chmod 600 and 777 do not.  OWNER_RIGHTS@ refuses the chmod itself.

kern/60104: on both, vnd0 was configured and unconfigured over and over
while the race program of the PR opened and closed its nodes from 48
threads (4000000 opens, 112 and 15 cycles), with no panic.
