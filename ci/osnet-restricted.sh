#!/bin/sh
# A group area under aclmode=restricted on the ZFS that ships in NetBSD,
# next to aclmode=passthrough.  Run as root; everything is stock.
set -u
export TERM=vt100
export PATH=/bin:/sbin:/usr/bin:/usr/sbin:/usr/pkg/bin:/usr/pkg/sbin
uname -a
modload zfs; echo "modload rc=$?"
modstat | grep -E '^(zfs|solaris) '
dd if=/dev/zero of=/var/tmp/q.img bs=1m count=512 2>/dev/null
zpool create -f -m /tank tank /var/tmp/q.img; echo "zpool create rc=$?"
zfs create -o aclmode=restricted  -o aclinherit=passthrough tank/r
zfs create -o aclmode=passthrough -o aclinherit=passthrough tank/p
zfs create -o aclmode=restricted  -o aclinherit=restricted  tank/ri
zfs get -H -o name,property,value aclmode,aclinherit tank/r tank/p tank/ri
which setfacl getfacl vim rsync

groupadd proj; groupadd solo
useradd -m -s /bin/sh -G proj,solo m1; useradd -m -s /bin/sh -G proj m2
useradd -m -s /bin/sh out

GRP='g:proj:rwxpDdaARWcs:fd:allow'	# members: everything but write_acl, write_owner
GRPFULL='g:proj:full_set:fd:allow'

area() { mkdir -p $1; chown root:proj $1; chmod 770 $1
	setfacl -m "$2" $1; echo "  setfacl on $1 rc=$?"; getfacl -q $1 | sed 's/^/    /'; }
nproj() { getfacl -q $1 2>/dev/null | grep -c 'group:proj:'; }
as() { o=$(su -m "$1" -c "$2" 2>&1 </dev/null); r=$?; echo "  rc=$r $1: $2" | cut -c1-120
	[ -z "$o" ] || echo "$o" | head -4 | sed 's/^/    out: /' | cut -c1-150; }
state() {
	stat -f '  mode %Sp owner %Su:%Sg' $1 2>&1
	for v in m1 m2 out; do
		su -m $v -c "cat $1" >/dev/null 2>&1 && r=r || r=-
		su -m $v -c "sh -c ': >> $1'" >/dev/null 2>&1 && w=w || w=-
		printf '  %s:%s%s' $v $r $w
	done
	echo "   named-proj=$(nproj $1) aces=$(getfacl -q $1 2>/dev/null | grep -c :)"
	echo "  content: $(tr '\n' '|' < $1 2>/dev/null | cut -c1-40)"
}
fresh() { rm -f $1; su -m m1 -c "umask 022; echo a > $1"; }
try() { d=$1; tu=$2; shift 2; f=$d/f; fresh $f; as $tu "$*"; state $f; }
tools() {
	d=$1; f=$d/f; echo; echo "##### $2 ($d)"
	printf 'xx\n' > /var/tmp/src; chmod 644 /var/tmp/src; touch -t 202601010000 /var/tmp/src
	(cd /var/tmp; rm -rf tt; mkdir tt; cp -p src tt/f; tar cf t.tar -C tt f)
	echo "--- f as created by m1"; fresh $f; getfacl -q $f | sed 's/^/    /'; state $f
	cur=$(stat -f %Lp $f)
	try $d m1 "chmod 600 $f"
	try $d m1 "chmod 666 $f"
	try $d m1 "chmod 777 $f"
	try $d m1 "chmod $cur $f"
	try $d m2 "chmod 666 $f"
	try $d m1 "setfacl -m u:out:rw::allow $f"
	try $d m1 "setfacl -b $f"
	try $d m2 "setfacl -b $f"
	try $d m1 "chgrp solo $f"
	try $d m1 "sh -c 'echo 1 >> $f'"
	try $d m1 "cp /var/tmp/src $f"
	try $d m1 "cp -p /var/tmp/src $f"
	try $d m1 "install -m 640 /var/tmp/src $f"
	try $d m1 "install -r -m 640 /var/tmp/src $f"
	try $d m1 "tar -xpf /var/tmp/t.tar -C $d"
	try $d m1 "tar -xf /var/tmp/t.tar -C $d"
	try $d m1 "rsync -a /var/tmp/src $f"
	try $d m1 "rsync -rlt /var/tmp/src $f"
	try $d m1 "vim -u NONE -es -c 'normal Ax' -c wq $f"
	try $d m1 "vim -u NONE --cmd 'set backupcopy=no' -es -c 'normal Ay' -c wq $f"
	try $d m1 "vim -u NONE --cmd 'set backupcopy=yes' -es -c 'normal Ay' -c wq $f"
	try $d m1 "sed -i s/a/b/ $f"
	try $d m1 "sh -c 'echo new > $d/t && mv $d/t $f'"
	try $d m2 "sh -c 'echo new > $d/t && mv $d/t $f'"
	echo "--- inheritance and directories"
	rm -rf $d/n $d/sub
	as m1 "sh -c 'umask 077; echo n > $d/n; mkdir $d/sub'"
	as m2 "sh -c 'umask 022; echo s > $d/sub/s'"
	for x in $d/n $d/sub $d/sub/s; do echo "  $x"; getfacl -q $x | sed 's/^/    /'; state $x; done
	as m1 "chmod 700 $d/sub"; stat -f '  mode %Sp' $d/sub; as m2 "ls $d/sub"
	echo "--- root: chmod 660 then setfacl"
	fresh $f
	as root "chmod 660 $f"; getfacl -q $f | sed 's/^/    /'; state $f
	as root "setfacl -m u:out:r::allow $f"; state $f
}
echo; echo "### areas"
area /tank/r/a  "$GRP"
area /tank/p/a  "$GRP"
area /tank/ri/a "$GRPFULL"
tools /tank/r/a  'aclmode=restricted aclinherit=passthrough, members without write_acl'
tools /tank/ri/a 'aclmode=restricted aclinherit=restricted, members full_set on the dir'
tools /tank/p/a  'aclmode=passthrough (today), members without write_acl'
echo; echo "### trivial ACL in a restricted dataset"
su -m m1 -c 'umask 022; echo t > /tank/r/plain' 2>&1 || { mkdir -p /tank/r/h; chown m1 /tank/r/h; su -m m1 -c 'echo t > /tank/r/h/plain'; }
p=/tank/r/plain; [ -f $p ] || p=/tank/r/h/plain
getfacl -q $p; as m1 "chmod 600 $p"; stat -f '  mode %Sp' $p
zpool export tank; echo "export rc=$?"
