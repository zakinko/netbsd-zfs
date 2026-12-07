#!/bin/sh
# Where OpenSSH stops when the owner of a file may not chmod it.
# Stock FreeBSD, stock ZFS: a group area under aclmode=restricted
# (chmod of a file with a non-trivial ACL is EPERM for everyone),
# the same area under aclmode=passthrough, and a plain directory.
set -u
export PATH=/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin
uname -a; ssh -V 2>&1; zfs version 2>&1 | head -2

truncate -s 512m /var/tmp/q.img
zpool create -f -m /tank tank /var/tmp/q.img; echo "zpool create rc=$?"
zfs create -o aclmode=restricted  -o aclinherit=passthrough tank/r
zfs create -o aclmode=passthrough -o aclinherit=passthrough tank/p
zfs get -H -o name,property,value aclmode,aclinherit tank/r tank/p

pw groupadd proj
pw useradd -n m1 -m -G proj -s /bin/sh
for u in hr hp hn; do pw useradd -n $u -G proj -s /bin/sh -d /nonexistent; done

GRP='g:proj:rwxpDdaARWcs:fd:allow'
for d in /tank/r/a /tank/p/a /var/tmp/plain; do
	mkdir -p $d; chown root:proj $d; chmod 770 $d
done
setfacl -m "$GRP" /tank/r/a; echo "setfacl r rc=$?"
setfacl -m "$GRP" /tank/p/a; echo "setfacl p rc=$?"
chmod 2775 /var/tmp/plain
getfacl -q /tank/r/a | sed 's/^/    /'

mkdir -p /home/m1/.ssh
ssh-keygen -q -t ed25519 -N '' -f /home/m1/.ssh/id_ed25519
cp /home/m1/.ssh/id_ed25519.pub /home/m1/.ssh/authorized_keys
: > /home/m1/.profile	# no fortune in the output
chown -R m1 /home/m1/.ssh; chmod 700 /home/m1/.ssh; chmod 600 /home/m1/.ssh/authorized_keys
printf 'xx\n' > /var/tmp/src; chmod 644 /var/tmp/src

O='-o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR'
as() {
	u=$1; shift
	o=$(su - "$u" -c "$*" 2>&1 </dev/null); r=$?
	echo "  rc=$r [$u] $*" | cut -c1-170
	[ -z "$o" ] || echo "$o" | grep -v '^$' | head -8 | sed 's/^/    | /' | cut -c1-170
}
show() { ls -ld "$@" 2>&1 | sed 's/^/    /'; }

echo; echo "### sanity"
as m1 "ssh $O localhost id"
as m1 "sh -c 'umask 022; echo a > /tank/r/a/t && chmod 600 /tank/r/a/t'"
show /tank/r/a/t; getfacl -q /tank/r/a/t | sed 's/^/    /'
echo "  root: chmod 600 /tank/r/a/t -> $(chmod 600 /tank/r/a/t 2>&1; echo rc=$?)"
rm -f /tank/r/a/t

n=0
for d in /tank/r/a /tank/p/a /var/tmp/plain; do
	n=$((n + 1))
	echo; echo "##### copying into $d over ssh, as a member"
	as m1 "scp $O /var/tmp/src localhost:$d/s1"
	as m1 "scp $O /var/tmp/src localhost:$d/s1"
	as m1 "scp -p $O /var/tmp/src localhost:$d/s2"
	as m1 "scp -O $O /var/tmp/src localhost:$d/s3"
	as m1 "scp -O $O /var/tmp/src localhost:$d/s3"
	as m1 "scp -O -p $O /var/tmp/src localhost:$d/s4"
	printf -- '-put /var/tmp/src %s/f1\n-put -p /var/tmp/src %s/f2\n-chmod 600 %s/f1\n' $d $d $d > /var/tmp/b$n
	chmod 644 /var/tmp/b$n
	as m1 "sftp $O -b /var/tmp/b$n localhost"
	as m1 "ssh $O localhost 'cat > $d/c1' < /var/tmp/src"
	as m1 "rsync -a -e 'ssh $O' /var/tmp/src localhost:$d/r1"
	as m1 "rsync -rlt -e 'ssh $O' /var/tmp/src localhost:$d/r2"
	as m1 "rsync -rlt -e 'ssh $O' /var/tmp/src localhost:$d/r2"
	as m1 "rsync -rlt --inplace -e 'ssh $O' /var/tmp/src localhost:$d/r3"
	as m1 "rsync -rlt --inplace -e 'ssh $O' /var/tmp/src localhost:$d/s1"
	echo "--- a key pair kept in the area"
	as m1 "ssh-keygen -q -t ed25519 -N '' -f $d/k1"
	show $d/k1 $d/k1.pub
	[ -f $d/k1.pub ] && cat $d/k1.pub >> /home/m1/.ssh/authorized_keys
	as m1 "ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o IdentitiesOnly=yes -i $d/k1 localhost echo logged-in"
	echo "--- what is there now"
	ls -l $d | sed 's/^/    /'
done

echo; echo "##### a home directory inside the area"
set -- hr /tank/r/a hp /tank/p/a hn /var/tmp/plain
while [ $# -gt 0 ]; do
	u=$1; h=$2/$1; shift 2
	echo; echo "--- $u, home $h"
	mkdir $h; chown $u:proj $h; pw usermod -n $u -d $h
	echo "  root: chmod 700 $h -> $(chmod 700 $h 2>&1; echo rc=$?)"
	show $h
	as $u "ssh-keygen -q -t ed25519 -N '' -f $h/.ssh/id_ed25519"
	show $h/.ssh $h/.ssh/id_ed25519
	[ -f $h/.ssh/id_ed25519.pub ] && cat $h/.ssh/id_ed25519.pub >> /home/m1/.ssh/authorized_keys
	as $u "ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new m1@localhost echo logged-in"
	show $h/.ssh/known_hosts
	as $u "ssh-keygen -R localhost"
	echo "  incoming: m1's key in $u's authorized_keys"
	mkdir -p $h/.ssh; cp /home/m1/.ssh/id_ed25519.pub $h/.ssh/authorized_keys
	chown $u $h/.ssh $h/.ssh/authorized_keys
	echo "  root: chmod 600 authorized_keys -> $(chmod 600 $h/.ssh/authorized_keys 2>&1; echo rc=$?)"
	show $h/.ssh/authorized_keys
	: > /var/tmp/mark; sleep 1
	as m1 "ssh $O $u@localhost echo logged-in"
	grep -E "sshd.*(refused|bad ownership|modes)" /var/log/auth.log 2>/dev/null | tail -2 | sed 's/^/    log: /' | cut -c1-200
done
zpool export -f tank; echo "export rc=$?"
