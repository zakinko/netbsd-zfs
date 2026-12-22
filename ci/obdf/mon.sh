#!/bin/sh
# On the runner: send one command to the qemu monitor of the vmactions guest
# (found as ext.sh finds it).  mon.sh '<command>'
MON=$(ps -eo args | grep '[q]emu-system' | tr ' ' '\n' | grep -A1 '^-monitor$' | tail -1)
case $MON in
unix:*) a=${MON#unix:}; a=${a%%,*}; printf '%s\n' "$1" | sudo socat - UNIX-CONNECT:$a ;;
tcp:*) a=${MON#tcp:}; a=${a%%,*}; printf '%s\n' "$1" | nc -q 2 ${a%:*} ${a##*:} ;;
*) echo "no monitor ($MON)"; exit 1 ;;
esac
