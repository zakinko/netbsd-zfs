# Group-shared directories on ZFS that members cannot take away from the group

This guide goes with the release teacher-2026-12-22.2 of zakinko/netbsd-zfs.
It shows how to install it, how to build a group-shared directory with it
step by step, how to use and check it day to day, and how to build the
whole thing from source.

Every command below was run, in the order given, on a system installed
from this release; what is shown under each command is what it printed.
The NetBSD system is called `netbsd` in the prompts and the Linux NFS
client `client`.

## 1. What it does, and the two ways

The problem: a directory belongs to a group, and the group's access to the
files in it is given by an ACL entry for the group.  A member who creates a
file owns it, and on ZFS today the owner of a file may always change its
mode and its ACL.  So a member can run `chmod 600 file` or `setfacl -b
file`, and the rest of the group can no longer read the file, even though
the directory's ACL says they should.

This release has two ways to stop that.  Both work the same on the server
itself and over NFSv4.1.

**OWNER_RIGHTS@** (draft-ietf-nfsv4-acls-update-06, 8.4.3).  An ACL entry
`owner_rights@` says what the owner of a file may do, replacing the
owner's implicit right to change the ACL and the mode.  The directory gets
an inherited `owner_rights@` entry that allows only `read_acl`, so every
new file in it carries that entry too.  The owner's `chmod` and `setfacl`
are then refused with "Operation not permitted", and the file keeps the
group's entry.  Use this when the files should behave as ordinary ZFS
files with their own ACLs, and only the owner's power over them should be
limited.

**aclscope=directory**, a ZFS property.  On a file system with this
property only directories carry ACLs, as in AFS.  Access to a file is
decided by the ACL of the directory it is in; the file's own ACL is not
consulted, so there is nothing on the file for its owner to remove.  The
owner may still run `chmod`, but the mode only limits as AFS limits:
the owner's rwx bits apply to everyone.  `chmod 600` and `chmod 777` change
nothing for the group, while `chmod 000` takes reading and writing away
from the whole group as well, until the owner (or root) gives the bits
back.  The ACL is not changed by it.  Use this when all files in a
directory should be treated alike and managed in one place.

In short: with OWNER_RIGHTS@ a member cannot change anything; with
aclscope=directory a member can only make the file unreadable for
everyone, themselves included, by `chmod 000`.

## 2. Installing

There are two forms:

- `NetBSD-11.99.10-amd64.iso`: an install CD.  It installs NetBSD with its
  root file system in a ZFS pool.
- `netbsd-zfs-acl-11.99.10-for-11.0-amd64.tar.gz`: the kernel, modules and
  ZFS to lay over an installed NetBSD 11.0/amd64.

Both carry the same kernel, NetBSD-current 11.99.10 with the NFSv4.1
server, and the same ZFS (OpenZFS with OWNER_RIGHTS@ and aclscope).  This
is work in progress: please use a machine or VM you can reinstall.

Check the files you downloaded against `SHA256` first.  On Linux:

<!-- run: client -->
```sh
cd /var/tmp/dl && sha256sum -c --ignore-missing SHA256
```

On NetBSD, compare by eye:

<!-- run: tgz -->
```sh
cd /root/dl && sha256 netbsd-zfs-acl-11.99.10-for-11.0-amd64.tar.gz
cd /root/dl && grep tar.gz SHA256
```

### 2.1 The ISO

Any amd64 machine or VM will do.  With qemu, for example, a 16 GB disk for
the system and a second 4 GB disk for the data pool of section 3:

<!-- run: client -->
```sh
cd /var/tmp/vm && qemu-img create -f raw netbsd.img 16G
cd /var/tmp/vm && qemu-img create -f raw data.img 4G
cd /var/tmp/vm && qemu-system-x86_64 -accel kvm -m 2048 -smp 2 -drive file=netbsd.img,format=raw -drive file=data.img,format=raw -cdrom /var/tmp/dl/NetBSD-11.99.10-amd64.iso -boot d -display none -vnc 127.0.0.1:1 -daemonize
```

and connect a VNC viewer to display 1.  The CD boots into sysinst as
usual.  Answer its questions as for any installation, except at
partitioning:

1. "On which disk do you want to install NetBSD?": the first disk (`wd0`
   here).
2. "Please select a partitioning scheme": "Guid Partition Table (GPT)".
3. "What would you like to do?": choose
   **"c: Use default partition sizes, root on ZFS"**.  sysinst then shows

        Flags: (I)nstall, (N)ewfs, (B)ootable.  Total size: 8192M, free: 31K
             Start (MB)     End (MB)    Size (MB)  FS type Flag Filesystem
           ------------ ------------ ------------ -------- ---- ----------------
        a:            0          255          256 Boot par N    /altroot
        b:          256         6142         5887      ZFS IN   /
        c:         6143         8190         2048     swap

   (this was an 8 GB disk).  The small FFS partition holds the kernel, the
   zfs module and a root ramdisk, from which the boot loader starts the
   system; the boot loader itself does not read ZFS.  Choose "Partition
   sizes ok".
4. After "Shall we continue?", sysinst runs

        /sbin/zpool create -f -m none -o cachefile=none rpool /dev/dk0
        /sbin/zfs create -o mountpoint=legacy rpool/ROOT
        /sbin/zpool set bootfs=rpool/ROOT rpool

   and newfs for the boot partition.  The rest (bootblocks, sets, root
   password, network) is as usual; take the full installation.

After the reboot the root is `rpool/ROOT`:

<!-- run: server -->
```sh
uname -r
mount | grep ' on / '
zpool list rpool
zpool get feature@acl_owner_rights rpool
```

### 2.2 The tar.gz over NetBSD 11.0

On an installed NetBSD 11.0/amd64, as root, in the directory with the
downloaded files (`/root/dl` here; a directory only root can write to,
so that nobody can change the files between unpacking and installing):

<!-- run: tgz -->
```sh
uname -r
cd /root/dl && tar -xzf netbsd-zfs-acl-11.99.10-for-11.0-amd64.tar.gz
sh /root/dl/netbsd-zfs-acl-11.99.10-for-11.0-amd64/install.sh
shutdown -r now
uname -r
ls -l /netbsd /netbsd.old
```

install.sh puts in /netbsd, the modules under
/stand/amd64/11.99.10/modules, the OpenZFS commands and libraries in place
of the base ones of the same names, setfacl and getfacl that know
`owner_rights@`, and nfsv4d with its rc.d script.  Before that it keeps
every file it replaces, the kernel among them, in
/var/backups/netbsd-zfs-acl/replaced.tar (replaced.2.tar and so on if it
is run again; a second run keeps the first backup), with the lists of
replaced and added files beside it.  It refuses to run if / is on ZFS,
if the files were unpacked by a user other than root, or if / has less
than twice their size free.  It also leaves the old kernel as
/netbsd.old, to boot by hand (`boot netbsd.old` at the boot prompt) if
the new one does not come up.  If install.sh is stopped half way, the
old kernel stays but the ZFS commands may already be the new ones, which
the old zfs module does not understand; run it again to finish.

To go back to plain 11.0:

<!-- run: tgz -->
```sh
for t in /var/backups/netbsd-zfs-acl/replaced*.tar; do tar -C / -xpf "$t"; done
shutdown -r now
uname -r
```

The files that replaced nothing stay; they are listed in
/var/backups/netbsd-zfs-acl/added.list and can be removed with
`cd / && xargs rm -f < /var/backups/netbsd-zfs-acl/added.list`.  The line
`nfsv4d=NO` in /etc/defaults/rc.conf stays too and does nothing on 11.0.
A pool created or upgraded with features of the new ZFS (zpool create
enables them all) cannot be imported by the 11.0 ZFS; create pools you
want to keep with `-d` and only the features you need, or keep them on
this release.

## 3. Building a group-shared directory

From here on everything runs on the system installed from the ISO; on the
tar.gz system it is the same.  The example group is `proj` with members
alice and bob; carol is not in it.

### 3.1 A pool for the data

The second disk is `wd1`.  A pool on it, named `tank`:

<!-- run: server -->
```sh
zpool create tank wd1
zpool status tank
zpool get feature@acl_owner_rights tank
```

`acl_owner_rights` has to be `enabled` (or `active`, once used) for
`owner_rights@` entries to be accepted.  A pool made by this release has
it; an older pool gets it with `zpool set feature@acl_owner_rights=enabled
POOL`.

### 3.2 The group and the users

NFSv4 here carries users and groups as numbers (AUTH_SYS), so give them
the same numbers on the server and on every client.

<!-- run: server -->
```sh
groupadd -g 3000 proj
useradd -u 2001 -g users -G proj -s /bin/sh -m alice
useradd -u 2002 -g users -G proj -s /bin/sh -m bob
useradd -u 2003 -g users -s /bin/sh -m carol
id alice
id carol
```

### 3.3 With OWNER_RIGHTS@

A file system for it.  `aclmode=passthrough` keeps a chmod from rewriting
the ACL, and `aclinherit=passthrough` lets new files take the directory's
inheritable entries as they are.

<!-- run: server -->
```sh
zfs create -o aclmode=passthrough -o aclinherit=passthrough tank/shared
zfs get aclmode,aclinherit,aclscope tank/shared
mkdir /tank/shared/proj
chown root:proj /tank/shared/proj
chmod 770 /tank/shared/proj
setfacl -m owner_rights@:c:fd:allow,g:proj:rwxpDdaARWcs:fd:allow /tank/shared/proj
getfacl /tank/shared/proj
```

An entry is `who:permissions:flags:type`.  The permission letters are

    r read_data      w write_data     x execute        p append_data
    D delete_child   d delete         a read_attributes
    A write_attributes                R read_xattr     W write_xattr
    c read_acl       C write_acl      o write_owner    s synchronize

and the flags `f` file_inherit, `d` dir_inherit, `i` inherit_only, `n`
no_propagate, `I` inherited (set by the system on entries a file took
from its directory).  So

- `owner_rights@:c:fd:allow`: the owner of any file or directory made in
  here may read the ACL (`c`) and nothing more by virtue of being the
  owner; inherited by files (`f`) and directories (`d`).
- `g:proj:rwxpDdaARWcs:fd:allow`: the group may read, write, run, append,
  delete, and read and write attributes and extended attributes.  It does
  not have `C` (write_acl) or `o` (write_owner), so no member can change
  the ACL or give the file away.

The other three lines are the ones every ZFS file has from its mode.

Now alice makes a file, and tries to keep it from the group:

<!-- run: server -->
```sh
su alice -c 'echo hello > /tank/shared/proj/report.txt'
getfacl /tank/shared/proj/report.txt
su alice -c 'chmod 600 /tank/shared/proj/report.txt'
su alice -c 'setfacl -b /tank/shared/proj/report.txt'
su alice -c 'setfacl -a 0 g:proj:r::deny /tank/shared/proj/report.txt'
su bob -c 'cat /tank/shared/proj/report.txt'
su bob -c 'echo from bob >> /tank/shared/proj/report.txt'
su carol -c 'cat /tank/shared/proj/report.txt'
```

The file took both entries from the directory (flag `I`).  Each attempt
by alice is refused; bob can still read and write; carol cannot read.

### 3.4 With aclscope=directory

<!-- run: server -->
```sh
zfs create -o aclinherit=passthrough -o aclscope=directory tank/afs
zfs get aclscope tank/afs
mkdir /tank/afs/proj
chown root:proj /tank/afs/proj
chmod 0700 /tank/afs/proj
setfacl -b /tank/afs/proj
setfacl -a 0 g:proj:rwpdaARWcs:fdi:allow /tank/afs/proj
setfacl -a 0 g:proj:rwxpDaRcs:d:allow /tank/afs/proj
getfacl /tank/afs/proj
```

Only the directory's ACL counts here, so it says both what the group may
do to the files in it and to the directory itself:

- `g:proj:rwpdaARWcs:fdi:allow`: for the files (inherit only, `i`, so it
  does not apply to the directory): read, write, append, delete, and the
  attributes.
- `g:proj:rwxpDaRcs:d:allow`: for the directory: list it (`r`), enter it
  (`x`), create files (`w`) and subdirectories (`p`), and remove entries
  (`D`).

<!-- run: server -->
```sh
su alice -c 'echo hello > /tank/afs/proj/report.txt'
getfacl /tank/afs/proj/report.txt
su alice -c 'chmod 600 /tank/afs/proj/report.txt'
su bob -c 'cat /tank/afs/proj/report.txt'
su alice -c 'setfacl -b /tank/afs/proj/report.txt'
su bob -c 'cat /tank/afs/proj/report.txt'
su carol -c 'cat /tank/afs/proj/report.txt'
su alice -c 'chmod 000 /tank/afs/proj/report.txt'
su bob -c 'cat /tank/afs/proj/report.txt'
su alice -c 'chmod 644 /tank/afs/proj/report.txt'
su bob -c 'cat /tank/afs/proj/report.txt'
```

The file shows the directory's entries for files.  alice's `chmod 600`
goes through and changes nothing for bob; her `setfacl` is refused.  Her
`chmod 000` does shut bob out, as described in section 1, until she sets
the bits again.

### 3.5 The NFSv4 server

The exports, and the services.  nfsv4d is the NFSv4 server of this
release; it loads the `nfsv4` module and takes the connections on port
2049.  Do not turn on the base `nfs_server` as well.

These exports use AUTH_SYS, where the client says which uid it is and
the server believes it.  Anyone who can send to port 2049 can claim to
be alice.  The client in this guide comes in through an ssh tunnel, so
it arrives from 127.0.0.1 from an unprivileged port: the exports take
only 127.0.0.1, and `-noresvport` lets the tunnel in.  That also lets
in every local user of the server, as anyone but root (root is not
mapped).  On a real network leave out `-noresvport`, give `-network`
and `-mask` for the clients' subnet, and keep port 2049 behind a
firewall.  `setuid=off` keeps a set-id file made over NFS from running
on the server.

<!-- run: server -->
```sh
zfs set setuid=off tank
printf '%s\n' '/tank/shared -noresvport -network 127.0.0.1 -mask 255.255.255.255' '/tank/afs -noresvport -network 127.0.0.1 -mask 255.255.255.255' >> /etc/exports
cat /etc/exports
printf '%s\n' rpcbind=YES mountd=YES nfsv4d=YES >> /etc/rc.conf
/etc/rc.d/rpcbind start
/etc/rc.d/mountd start
/etc/rc.d/nfsv4d start
modstat nfsv4
netstat -an -f inet | grep '\.2049 '
```

With these lines in /etc/rc.conf the three start at boot.  On the
tar.gz system add `zfs=YES` as well, or the pool is not imported and
mounted at boot (the ISO's installer sets it).

### 3.6 A Linux client

On the client (Ubuntu 24.04 here, with `nfs-common` and `nfs4-acl-tools`
installed), the same users and numbers, and numeric ids over NFSv4:

<!-- run: client -->
```sh
groupadd -g 3000 proj
useradd -u 2001 -g 100 -G proj -m alice
useradd -u 2002 -g 100 -G proj -m bob
useradd -u 2003 -g 100 -m carol
modprobe nfsv4
echo Y > /sys/module/nfs/parameters/nfs4_disable_idmapping
mkdir -p /mnt/shared /mnt/afs
mount -t nfs -o vers=4.1,proto=tcp,port=2049,addr=127.0.0.1,clientaddr=127.0.0.1,sec=sys 127.0.0.1:/tank/shared /mnt/shared
mount -t nfs -o vers=4.1,proto=tcp,port=2049,addr=127.0.0.1,clientaddr=127.0.0.1,sec=sys 127.0.0.1:/tank/afs /mnt/afs
mount -t nfs4
```

Here the server's port 2049 is forwarded to the client's 127.0.0.1;
on a network, mount `SERVER:/tank/shared` and leave out `addr` and
`clientaddr`.

The same attempts from the client.  The exports do not map root, so the
client's root is nobody on the server and cannot enter the group's
directories; look at ACLs as a member:

<!-- run: client -->
```sh
sudo -u alice sh -c 'echo from the client > /mnt/shared/proj/client.txt'
sudo -u alice nfs4_getfacl /mnt/shared/proj/client.txt
sudo -u alice chmod 600 /mnt/shared/proj/client.txt
sudo -u alice nfs4_setfacl -s A::OWNER@:rwatTnNcCy /mnt/shared/proj/client.txt
sudo -u bob cat /mnt/shared/proj/client.txt
sudo -u carol cat /mnt/shared/proj/client.txt
sudo -u alice sh -c 'echo from the client > /mnt/afs/proj/client.txt'
sudo -u alice chmod 600 /mnt/afs/proj/client.txt
sudo -u bob cat /mnt/afs/proj/client.txt
```

## 4. Day to day

### 4.1 Members

A new member is a user with `proj` among their groups:

<!-- run: server -->
```sh
useradd -u 2004 -g users -G proj -s /bin/sh -m dave
su dave -c 'cat /tank/shared/proj/report.txt'
```

To take someone out of the group, take their name out of the group's line
in /etc/group (`usermod -G` on NetBSD adds groups, it does not replace
them).  With vigr, or:

<!-- run: server -->
```sh
grep '^proj:' /etc/group
awk -F: -v OFS=: '$1 == "proj" { n = split($4, m, ","); $4 = ""; for (i = 1; i <= n; i++) if (m[i] != "dave") $4 = $4 ($4 == "" ? "" : ",") m[i] } 1' /etc/group > /etc/group.new && mv /etc/group.new /etc/group
grep '^proj:' /etc/group
id dave
su dave -c 'cat /tank/shared/proj/report.txt'
```

(An NFS client keeps its own idea of the user's groups; change them
there as well.)

### 4.2 Looking at the ACLs

<!-- run: server -->
```sh
getfacl /tank/shared/proj
getfacl -q /tank/shared/proj/report.txt
ls -l /tank/shared/proj
```

A `+` after the mode in `ls -l` means the file has an ACL beyond its mode.

### 4.3 Another shared directory

Each directory is set up as in 3.3 or 3.4, with its own group:

<!-- run: server -->
```sh
groupadd -g 3001 sales
mkdir /tank/shared/sales
chown root:sales /tank/shared/sales
chmod 770 /tank/shared/sales
setfacl -m owner_rights@:c:fd:allow,g:sales:rwxpDdaARWcs:fd:allow /tank/shared/sales
getfacl -q /tank/shared/sales
```

### 4.4 Snapshots

Snapshots keep the ACLs with the files:

<!-- run: server -->
```sh
zfs snapshot tank/shared@monday
zfs list -t snapshot
ls /tank/shared/.zfs/snapshot/monday/proj
getfacl -q /tank/shared/.zfs/snapshot/monday/proj/report.txt
```

### 4.5 Trying it all at once

`scene-server.sh` and `scene-local.sh` are in the tar.gz directory and in
ci/teacher of the repository; the ISO does not carry them.  Copy them to
/var/tmp on the server first.  They make a dataset `scene` in rpool (or
the first pool) mounted on /scene, with three areas: one with
OWNER_RIGHTS@, one with aclscope=directory, and a plain one for
comparison.  They add the users m1, m2 and out (uids 2901-2903) and the
group scnproj (gid 3900), add /scene/* lines to /etc/exports if missing,
and start mountd and nfsv4d.  With no pool at all, scene-server.sh makes
one named `scene` on a 1 GB file, /var/db/scene-pool.img.  They then try eight ways for a member to shut the group out of a file:

<!-- run: server -->
```sh
sh /var/tmp/scene-server.sh > /var/tmp/scene-server.log 2>&1; tail -1 /var/tmp/scene-server.log
sh /var/tmp/scene-local.sh | grep -E '^(PASS|BROKEN)'
```

PASS means the group could still read and write the file and the
outsider could not read it.  For the plain area, without either way,
`setfacl -b` and a deny entry break it, which is the problem this release
addresses.

### 4.6 When something does not work

<!-- run: server -->
```sh
modstat zfs
modstat nfsv4
zfs get aclmode,aclinherit,aclscope tank/shared tank/afs
tail -3 /var/log/nfsv4d.log
rpcinfo -p | grep -E 'mountd|nfs'
```

- `setfacl: ... Invalid argument` on an `owner_rights@` entry: the pool's
  `feature@acl_owner_rights` is not enabled (3.1).
- A member can still change the mode: the directory's `owner_rights@`
  entry is missing or lacks the `fd` flags, or the file was made before it
  was set (only new files inherit it; set it on old files with `setfacl
  -m`).
- On the client everything belongs to `nobody`: `nfs4_disable_idmapping`
  is not `Y`, or the numbers differ between server and client.
- The mount hangs: nfsv4d is not listening (`netstat` above), or the
  `nfsv4` module is not loaded (`modstat nfsv4`).

## 5. Building it from source

Two machines are used: a NetBSD 11.0/amd64 one builds the OpenZFS
commands and libraries, and a Linux one (Ubuntu 24.04 here) cross-builds
NetBSD with build.sh, the ZFS kernel module, the sets, the ISO and the
tar.gz.  The scripts are in this repository (zakinko/netbsd-zfs, branch
teacher-media).  The sources are

- NetBSD: zakinko/NetBSD-src, commit c5d16eed399a36db3fd40760fae11f171ad755f9 (branch
  nfsv41-aclscope-v1), with the patches in ci/teacher/patches applied in
  name order: the root-on-ZFS installer (03-05), nfsv4 in the modules set
  list (06), the kern/60104 fixes for vnd and cgd (07, 08), libc taking
  ZFS's ACL from the mode as trivial (09), aio on devices through a kernel
  buffer (10), and nfsv4d surviving failed accepts (11).
- ZFS: zakinko/zfs, commit e832f511a02b016c7c1c097bc0e087eb751e169a (branch bsd-aclscope-v5), with
  ci/teacher/zfs-patches applied: a Makefile fix for the tests (01), and
  the ACL properties read when a snapshot is mounted (02).

### 5.1 On NetBSD 11.0

<!-- run: build-netbsd -->
```sh
pkg_add autoconf automake libtool-base gmake gettext-tools git-base
git clone -b teacher-media https://github.com/zakinko/netbsd-zfs.git
cd netbsd-zfs && git init -q openzfs && git -C openzfs fetch -q --depth 1 https://github.com/zakinko/zfs.git "$(cat ci/teacher/OPENZFS_REV)" && git -C openzfs checkout -q FETCH_HEAD
cd netbsd-zfs && for p in ci/teacher/zfs-patches/*.patch; do git -C openzfs apply "$PWD/$p"; done
cd netbsd-zfs && NO_AIO=1 sh ci/build-openzfs-user.sh openzfs openzfs-user
cd netbsd-zfs && git init -q nbs && git -C nbs fetch -q --depth 1 https://github.com/zakinko/NetBSD-src.git "$(cat ci/teacher/NBSRC_REV)" && git -C nbs checkout -q FETCH_HEAD
cd netbsd-zfs && sh ci/teacher/build-tools.sh nbs tools
cd netbsd-zfs && tar -cf user.tar openzfs-user/root openzfs-user/static tools
```

`NO_AIO=1` makes zpool read disk labels with pread rather than
lio_listio; see section 6.  Copy `netbsd-zfs/user.tar` to the Linux
machine.

### 5.2 On Linux

<!-- run: build-linux -->
```sh
sudo apt-get update -q
sudo apt-get install -y -q build-essential zlib1g-dev libarchive-tools
git clone -b teacher-media https://github.com/zakinko/netbsd-zfs.git
cd netbsd-zfs && mkdir -p nbsrc && git init -q nbsrc/src && git -C nbsrc/src fetch -q --depth 1 https://github.com/zakinko/NetBSD-src.git "$(cat ci/teacher/NBSRC_REV)" && git -C nbsrc/src checkout -q FETCH_HEAD
cd netbsd-zfs && tar -xf ../user.tar
cd netbsd-zfs && mkdir -p nbsrc/src/distrib/common/openzfs && cp openzfs-user/static/zpool openzfs-user/static/mount_zfs nbsrc/src/distrib/common/openzfs/
cd netbsd-zfs && PATCHES=$PWD/ci/teacher/patches sh ci/build-iso.sh release
cd netbsd-zfs && git init -q openzfs && git -C openzfs fetch -q --depth 1 https://github.com/zakinko/zfs.git "$(cat ci/teacher/OPENZFS_REV)" && git -C openzfs checkout -q FETCH_HEAD
cd netbsd-zfs && for p in ci/teacher/zfs-patches/*.patch; do git -C openzfs apply "$PWD/$p"; done
cd netbsd-zfs && sh ci/teacher/kmod-trunk.sh openzfs && sh ci/build-openzfs-kmod.sh openzfs
cd netbsd-zfs && sh ci/openzfs-sets.sh openzfs-user nbsrc/openzfs-kmod/zfs.kmod && sh ci/teacher/extra-sets.sh tools
cd netbsd-zfs && sh ci/teacher/cd-runtime.sh openzfs-user nbsrc/openzfs-kmod/zfs.kmod
cd netbsd-zfs && PATCHES=$PWD/ci/teacher/patches sh ci/build-iso.sh iso-image
cd netbsd-zfs && mkdir -p dist && cp nbsrc/rel/images/NetBSD-11.99.10-amd64.iso dist/ && sh ci/teacher/make-overlay.sh openzfs-user tools "$PWD/dist/netbsd-zfs-acl-11.99.10-for-11.0-amd64.tar.gz"
cd netbsd-zfs/dist && sha256sum *
```

The ISO and the tar.gz are then in `netbsd-zfs/dist`.  On the machines
used here, the NetBSD part (a VM with 4 CPUs and 8 GB) took about 6 minutes and the Linux part (4 CPUs, 16 GB) about 1 hour 45 minutes,
most of it in the first build.sh.

## 6. Known limits

- The kernel is NetBSD-current, not a release.  The tar.gz runs this
  kernel under the 11.0 userland.
- With the tar.gz, `cp -p` of a file from ZFS to a file system without
  NFSv4 ACLs (FFS, tmpfs) fails with "failed to set acl entries ...
  Operation not supported": the 11.0 libc does not take the ACL ZFS makes
  from the mode as trivial.  The ISO's libc has the fix (patch 09).
- The OpenZFS commands are built not to use aio (NO_AIO=1).  The kernel
  has the fix for aio on devices (patch 10), so this is only a second
  guard.
- A snapshot that is already mounted under .zfs/snapshot keeps the
  aclscope its dataset had when it was mounted.  After changing aclscope,
  unmount the dataset and mount it again, which unmounts its snapshots.
- NFSv4 here uses AUTH_SYS and numeric ids only.
- The boot loader does not read ZFS; the kernel and the zfs module are
  read from the FFS boot partition.

Changes since teacher-2026-12-22.1:

- The installer now runs OpenZFS itself, so the pool it makes has every
  feature, `acl_owner_rights` among them (in .1 it had to be enabled by
  hand).
- `zpool create` and `zpool import` on disks no longer panic the kernel.
  In .1 they did: NetBSD-current's aio(4) hands a device read the
  caller's memory from a kernel thread, which a DIAGNOSTIC kernel stops
  on.  Any user could reach it with aio_read(2) on /dev/zero.  The kernel
  now copies through its own buffer (patch 10).
- nfsv4d no longer exits when a client resets its connection before it
  is accepted, and can be restarted (patch 11).
- A snapshot of an aclscope=directory dataset is judged by the
  directory's ACL, as the live dataset is.  In .1 each file's own ACL
  decided inside .zfs/snapshot.
- install.sh keeps the first backup when run twice, refuses files not
  owned by root, and checks free space; the revert loop reads every
  backup.
- `cp -p` from ZFS to other file systems works on the ISO system.
- The test reboots the installed system from its pool after the pool's
  `acl_owner_rights` has been used.
