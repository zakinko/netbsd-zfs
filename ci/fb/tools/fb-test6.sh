#!/bin/sh
# fb-test6.sh (2026-12-18): as fb-test5, counting in dmesg (syslogd folds repeats).
# fb-test4 set debug.nlm_debug before restarting rpc.lockd, which resets it
# (nlm_syscall takes the level from lockd), so nothing was logged there.
T=/root/t
mount -t nfs -o nfsv3,tcp 127.0.0.1:/export/tmpfs /mnt/t
sysctl debug.nlm_debug=1
LL=$(ifconfig vtnet0 | awk '/inet6 fe80/{print $2}')
for h in fe80::1%lo0 $LL ::1; do
	$T/lk /mnt/t/ll5 hold 30 & sleep 3
	k0=$(dmesg | grep -c "ignored SM_NOTIFY")
	for s in 1 2 3 4 5 6 7 8; do NFST_PROTO=tcp6 $T/nfst smnotify "$h" $s >/dev/null 2>&1; done
	sleep 2; echo "from $h: $($T/lk /mnt/t/ll5 test); 'ignored SM_NOTIFY not from this host' in dmesg: $(( $(dmesg | grep -c "ignored SM_NOTIFY") - k0 ))"
	kill %1 2>/dev/null; wait
done
grep 'ignored SM_NOTIFY' /var/log/debug.log | tail -2; dmesg | grep 'ignored SM_NOTIFY' | tail -2
sysctl debug.nlm_debug=0; umount /mnt/t
echo TEST5-DONE
