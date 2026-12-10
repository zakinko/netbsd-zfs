#!/bin/sh
# relay.sh ADDR: give the runner a further address, ADDR, and relay its
# rpcbind, NFS and mountd ports (TCP and UDP) to the VM's mappings on
# 127.0.0.1.  Windows reached the mappings anyvm makes on the docker
# bridge for rpcbind and showmount, but its mounts failed there
# (Network Error 53), while a VM whose mappings were on 0.0.0.0 served it.
A=$1
sudo apt-get install -y -q socat >/dev/null 2>&1
sudo ip addr add $A/32 dev lo
for p in 111 2049 4046; do
	sudo nohup socat TCP4-LISTEN:$p,bind=$A,fork,reuseaddr TCP4:127.0.0.1:$p >/dev/null 2>&1 &
	sudo nohup socat UDP4-RECVFROM:$p,bind=$A,fork UDP4-SENDTO:127.0.0.1:$p >/dev/null 2>&1 &
done
sleep 1
sudo ss -lntup | grep "$A"
echo "--- from the runner, through the relay and straight"
for a in $A 127.0.0.1 172.17.0.1; do
	for t in -t -u; do echo "$a $t: $(timeout 10 rpcinfo $t $a 100005 3 2>&1 | head -1)"; done
done
