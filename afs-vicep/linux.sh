#!/bin/sh
# In a container of some Linux distribution: packages, then guest.sh.
cat /etc/os-release /etc/redhat-release 2>/dev/null | egrep 'PRETTY|release' | head -1
P="gcc make perl bison flex tar gzip findutils gawk"
if command -v apt-get >/dev/null; then
	export DEBIAN_FRONTEND=noninteractive
	apt-get -qq update >/dev/null 2>&1
	apt-get -qq install -y --force-yes gcc libc6-dev make perl bison flex >/dev/null 2>&1 ||
	    apt-get -qq install -y gcc libc6-dev make perl bison flex 2>&1 | tail -5
elif command -v apk >/dev/null; then
	apk add -q gcc musl-dev make perl bison flex linux-headers findutils
elif command -v zypper >/dev/null; then
	zypper -nq install $P >/dev/null
elif command -v pacman >/dev/null; then
	pacman -Sy --noconfirm --needed gcc make perl bison flex >/dev/null 2>&1
else
	if grep 'CentOS.* [67]\.' /etc/redhat-release >/dev/null 2>&1; then
		v=`sed 's/.*release \([0-9.]*\).*/\1/' /etc/redhat-release`
		sed -i -e 's/^mirrorlist/#&/' -e 's,^#*baseurl=http://mirror.centos.org/centos/$releasever,baseurl=http://vault.centos.org/'$v, \
		    /etc/yum.repos.d/CentOS-Base.repo
	fi
	if command -v dnf >/dev/null; then
		dnf -qy install $P libasan 2>&1 | tail -3
	else
		yum -qy install $P 2>&1 | tail -3
	fi
fi
CC=gcc REAL=1 sh /v/guest.sh
