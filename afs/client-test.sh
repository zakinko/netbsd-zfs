#!/bin/sh
#
# Run as an ordinary user with sudo inside a Debian VM on the runner
# (linux-vm.sh), after server-setup.sh has built the cell inside the
# NetBSD VM ("ssh netbsd" reaches it).  The OpenAFS cache manager from
# Debian (openafs-client, module built by DKMS) mounts the cell at
# /afs; Kerberos tickets come from the NetBSD KDC through the runner's
# forwarded port 10088.  client-kafs.sh is the earlier attempt with
# the kernel's own client (kAFS), kept for the record.
#
set -e

CELL=test.afs
REALM=TEST.AFS
M=/afs/$CELL
K=$RUNNER_TEMP/kt
W=$RUNNER_TEMP/work
: "${AFS_ADDR:?}"

say() { printf '\n### %s\n' "$*"; }

say client setup
uname -a
sudo apt-get update -qq
echo "openafs-client openafs-client/thiscell string $CELL" | sudo debconf-set-selections
echo "openafs-client openafs-client/cachesize string 50000" | sudo debconf-set-selections
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
    linux-headers-$(uname -r) openafs-modules-dkms openafs-client openafs-krb5 \
    krb5-user rsync vim-tiny >/dev/null
dpkg -l openafs-client openafs-modules-dkms | tail -2

sudo tee /etc/krb5.conf >/dev/null <<EOF
[libdefaults]
	default_realm = $REALM
	dns_lookup_kdc = false
	dns_lookup_realm = false
[realms]
	$REALM = {
		kdc = $AFS_ADDR:10088
	}
[domain_realm]
	$CELL = $REALM
EOF
echo $CELL | sudo tee /etc/openafs/ThisCell >/dev/null
printf '>%s\n%s #afs1.%s\n' $CELL $AFS_ADDR $CELL | sudo tee /etc/openafs/CellServDB >/dev/null
sudo systemctl restart openafs-client
sleep 3
systemctl status openafs-client --no-pager | head -5
ls /afs   # root.cell itself is admins-only until (a) sets its ACL

PAGSH=$(command -v pagsh.openafs || command -v pagsh); echo "pagsh: $PAGSH"
mkdir -p $K $W
for u in admin alice bob carol dave; do
	id $u >/dev/null 2>&1 || sudo useradd -m $u
	scp -q netbsd:/root/kt/$u.keytab $K/$u.keytab
	sudo chown $u $K/$u.keytab
	sudo chmod 400 $K/$u.keytab
done
chmod 755 $RUNNER_TEMP $K
mkdir -p $K/cc; chmod 1777 $K/cc

# as USER CMD...: run CMD as USER holding a token for the cell, in a
# PAG of its own so tokens do not leak between users.
as() {
	u=$1; shift
	sudo -u $u env KRB5CCNAME=FILE:$K/cc/$u $PAGSH -c "
		kinit -k -t $K/$u.keytab $u@$REALM && aklog -c $CELL -k $REALM &&
		$*"
}
# try USER CMD: print OK or DENY and the error, never fail the script
try() {
	u=$1; shift
	if out=$(as $u "$@" 2>&1); then r=OK; else r=DENY; fi
	printf '%-6s %-4s %s\n' $u $r "$(echo "$out" | tail -1 | cut -c1-70)"
}
# acl DIR NAME RIGHTS ...: replace the ACL of DIR
acl() { d=$1; shift; as admin "fs setacl -dir $d -acl $* -clear"; }
showacl() { as admin "fs listacl $1"; }

say tokens
as alice 'tokens; fs whoami 2>/dev/null || true'
as admin "ls -la $M"

say "(a) users, groups and directory ACLs"
ssh netbsd 'PATH=$PATH:/usr/pkg/bin:/usr/pkg/sbin; pts membership readers -localauth; pts membership writers -localauth'
acl $M system:administrators all alice all system:anyuser l
showacl $M
as alice "mkdir $M/proj && echo hello > $M/proj/f && echo two > $M/proj/g && ls -ln $M/proj"
acl $M/proj system:administrators all alice all readers rl writers rlidwk
showacl $M/proj
for u in alice bob carol dave; do printf "%-6s " $u; as $u "fs getcalleraccess $M/proj" 2>&1 || true; done

say "(b) owner chmod vs. ACL (read = cat, write = append)"
for mode in 644 600 666 777 000 640; do
	as alice "chmod $mode $M/proj/f; ls -l $M/proj/f"
	for u in alice bob carol dave; do
		printf 'mode %s read  ' $mode; try $u "cat $M/proj/f >/dev/null"
		printf 'mode %s write ' $mode; try $u "echo $u$mode >> $M/proj/f"
	done
done
as alice "chmod 644 $M/proj/f"
showacl $M/proj

say "(c) tools that chmod/chown after writing (as carol, a writer, and alice, the owner)"
mkdir -p $W/src/sub
echo data > $W/src/a; chmod 640 $W/src/a
echo more > $W/src/sub/b; chmod 600 $W/src/sub/b
chmod -R a+rX $W/src; chmod 755 $W
(cd $W && tar -cpf src.tar src) ; chmod 644 $W/src.tar
for u in carol alice; do
	echo "== $u"
	try $u "echo line1 > $M/proj/v.$u; chmod 640 $M/proj/v.$u"
	try $u "vi -E -s -c 'set backupcopy=no writebackup' -c 's/line1/line2/' -c wq $M/proj/v.$u; grep -q line2 $M/proj/v.$u"
	try $u "cp -p $W/src/a $M/proj/cp.$u && ls -l $M/proj/cp.$u"
	try $u "cd $M/proj && mkdir tar.$u && tar -xpf $W/src.tar -C tar.$u && ls -lR tar.$u | head -3"
	try $u "rsync -a $W/src/ $M/proj/rsync.$u/ && ls -l $M/proj/rsync.$u"
done
as alice "ls -lR $M/proj"
showacl $M/proj

say "(d) changing the directory ACL takes effect on existing files at once"
try carol "echo before >> $M/proj/g"
try dave "cat $M/proj/g"
acl $M/proj system:administrators all alice all readers rl dave rl
showacl $M/proj
try carol "echo after >> $M/proj/g"
try dave "cat $M/proj/g"
acl $M/proj system:administrators all alice all readers rl writers rlidwk
try carol "echo restored >> $M/proj/g"
try dave "cat $M/proj/g"

say "(e) ZFS snapshot of /vicepa and rollback"
as alice "cat $M/proj/f; cat $M/proj/g"
ssh netbsd 'PATH=$PATH:/usr/pkg/bin:/usr/pkg/sbin; zfs snapshot afspool/vicepa@s1 && zfs list -t snapshot'
as alice "echo changed > $M/proj/f; rm $M/proj/g; ls $M/proj"
ssh netbsd 'PATH=$PATH:/usr/pkg/bin:/usr/pkg/sbin; bos shutdown localhost fs -wait -localauth &&
    zfs rollback afspool/vicepa@s1 && bos start localhost fs -localauth &&
    sleep 15; bos status localhost fs -long -localauth;
    vos examine root.cell -localauth | head -3;
    bos salvage -server localhost -partition a -volume root.cell -showlog -localauth | tail -15;
    sleep 5;
    vos examine root.cell -localauth | head -3'
as admin "fs flushvolume -path $M; fs checkvolumes"
i=0
until as alice "cat $M/proj/f" >/dev/null 2>&1; do
	i=$((i + 1)); [ $i -lt 30 ] || break; sleep 4
done
as alice "ls $M/proj; cat $M/proj/f; cat $M/proj/g"

say done
