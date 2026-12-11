#!/bin/sh
#
# Run as root inside the NetBSD VM.  Builds a one-machine AFS cell
# "test.afs" whose /vicepa is a ZFS dataset, with a Heimdal KDC from
# base for realm TEST.AFS.  AFS_ADDR is the address the Linux client
# reaches the forwarded AFS ports on; the fileserver registers it in
# the VLDB so the client is told an address it can use.
#
set -ex

CELL=test.afs
REALM=TEST.AFS
S=/usr/pkg/etc/openafs/server
L=/var/openafs
KT=/root/kt
USERS="admin alice bob carol dave"

: "${AFS_ADDR:?}"
uname -a

# --- ZFS: a file-backed pool, /vicepa a dataset of its own -----------------
modload zfs || true
modstat | grep -E '^(solaris|zfs) '
dd if=/dev/zero of=/var/afspool.img bs=1m count=1024
zpool create afspool /var/afspool.img
zfs create -o mountpoint=/vicepa afspool/vicepa
# On the BSDs the fileserver finds /vicepX by walking /etc/fstab
# (getfsent in src/vol/partition.c), not the mount table, so a dataset
# ZFS mounts by itself is passed over as "not a separate partition".
touch /vicepa/AlwaysAttach
zpool status afspool
zfs list -o name,mountpoint,mounted
mount | grep vicepa

# --- OpenAFS from the pkgsrc binary package ---------------------------------
export PKG_PATH="https://cdn.netbsd.org/pub/pkgsrc/packages/NetBSD/$(uname -m)/$(uname -r | sed 's/_.*//')/All"
pkg_add -v openafs
pkg_info openafs | head -5
pkg_info -Q PKG_OPTIONS openafs

# --- Heimdal KDC ---------------------------------------------------------------
KDC=/usr/sbin/kdc	# moved from /usr/libexec (distrib/sets/lists/base/mi)
which kadmin kstash kinit
echo "kdc: $KDC"
mkdir -p /var/heimdal $KT
chmod 700 /var/heimdal $KT
cat > /etc/krb5.conf <<EOF
[libdefaults]
	default_realm = $REALM
	dns_lookup_kdc = false
[realms]
	$REALM = {
		kdc = 127.0.0.1
	}
[kdc]
	database = {
		dbname = /var/heimdal/heimdal
		realm = $REALM
		mkey_file = /var/heimdal/m-key
	}
EOF
kstash --random-key --key-file=/var/heimdal/m-key
kadmin -l init --realm-max-ticket-life=unlimited \
    --realm-max-renewable-life=unlimited $REALM
for u in $USERS; do
	kadmin -l add --random-key --use-defaults $u
	kadmin -l ext_keytab -k $KT/$u.keytab $u
done
kadmin -l add --random-key --use-defaults afs/$CELL
mkdir -p $S $L/logs $L/db
kadmin -l ext_keytab -k $S/rxkad.keytab afs/$CELL
ktutil -k $S/rxkad.keytab list
$KDC --detach
sleep 2
kinit -k -t $KT/alice.keytab alice@$REALM
klist
kdestroy

# --- the cell -----------------------------------------------------------------
GUEST_IP=$(ifconfig -a | awk '$1 == "inet" && $2 != "127.0.0.1" { sub("/.*", "", $2); print $2; exit }')
echo "guest $GUEST_IP client side $AFS_ADDR"
ifconfig -a; netstat -rn -f inet
echo "$GUEST_IP afs1.$CELL afs1" >> /etc/hosts
hostname afs1.$CELL
echo $CELL > $S/ThisCell
printf '>%s\n%s #afs1.%s\n' $CELL $GUEST_IP $CELL > $S/CellServDB
cp $S/ThisCell $S/CellServDB /usr/pkg/etc/openafs/
echo admin > $S/UserList
# OpenAFS 1.8 reads only KeyFileExt; bring the keytab's keys over;
# it needs ThisCell and CellServDB in place first.
akeyconvert -all
asetkey list | sed "s/key is: .*/key is: (elided)/"
# Register the client's view of the server too.  The forwarded ports
# answer from 127.0.0.1 whatever address they were reached on, and Rx
# drops a reply that comes from another address than it called, so
# the client has to call the runner's loopback (10.0.2.2 from inside
# its own slirp network), and be told that address by the VLDB.
printf '%s\nf %s\n' $GUEST_IP $AFS_ADDR > $L/NetInfo

/usr/pkg/sbin/bosserver
sleep 3
bos create localhost ptserver simple /usr/pkg/libexec/openafs/ptserver -localauth
bos create localhost vlserver simple /usr/pkg/libexec/openafs/vlserver -localauth

# "Recovery state 1f" is the sync site with a usable database; being
# sync site alone is not enough for writes yet.
set +x
i=0
until udebug localhost 7003 | grep -q 'Recovery state 1f'; do
	i=$((i + 1)); [ $i -lt 60 ] || exit 1; sleep 2
done
until udebug localhost 7002 | grep -q 'Recovery state 1f'; do
	i=$((i + 1)); [ $i -lt 90 ] || exit 1; sleep 2
done
# Start the fileserver only once the databases have quorum: its first
# VL_RegisterAddrs otherwise fails with UNOQUORUM and is retried late.
bos create localhost fs fs -cmd /usr/pkg/libexec/openafs/fileserver \
    -cmd /usr/pkg/libexec/openafs/volserver \
    -cmd /usr/pkg/libexec/openafs/salvager -localauth
until vos listaddrs -localauth 2>/dev/null | grep -q .; do
	i=$((i + 1)); [ $i -lt 120 ] || exit 1; sleep 2
done
set -x
udebug localhost 7003 | head -8
bos status localhost -long -localauth
vos listaddrs -printuuid -localauth
vos listpart localhost -localauth

for u in $USERS; do pts createuser $u -localauth; done
pts adduser admin system:administrators -localauth
pts creategroup readers -owner admin -localauth
pts creategroup writers -owner admin -localauth
pts adduser bob readers -localauth
pts adduser carol writers -localauth
pts membership readers -localauth
pts membership writers -localauth
pts listentries -users -groups -localauth

vos create localhost a root.cell -localauth
vos listvldb -localauth
vos examine root.cell -localauth
ls -la /vicepa
tail -20 $L/logs/FileLog || ls -la $L $L/logs
