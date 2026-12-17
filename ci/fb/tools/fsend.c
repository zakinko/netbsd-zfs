/*
 * fsend SRC DST PORT mon|simu NAME : one UDP SM_MON (or SM_SIMU_CRASH) to
 * statd with a chosen IPv4 source, sent on a raw socket.  Used only
 * against the patched statd, to see what source address validation does
 * to a forged local source.  The reply, if any, goes to SRC.
 */
#include <sys/types.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <netinet/in_systm.h>
#include <netinet/ip.h>
#include <netinet/udp.h>
#include <arpa/inet.h>
#include <rpc/rpc.h>
#include <err.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int
main(int argc, char **argv)
{
	char pkt[1500], *body;
	struct ip *ip = (struct ip *)pkt;
	struct udphdr *uh = (struct udphdr *)(ip + 1);
	struct rpc_msg m;
	struct sockaddr_in sin;
	XDR x;
	char *mon, *my = "localhost";
	int s, on = 1, prog = 100021, vers = 0, proc = 1, simu;
	u_int len;
	char priv[16] = { 0 };

	if (argc != 6)
		errx(2, "usage: fsend SRC DST PORT mon|simu NAME");
	simu = strcmp(argv[4], "simu") == 0;
	mon = argv[5];
	body = (char *)(uh + 1);
	memset(pkt, 0, sizeof(pkt));
	memset(&m, 0, sizeof(m));
	m.rm_xid = getpid();
	m.rm_direction = CALL;
	m.rm_call.cb_rpcvers = 2;
	m.rm_call.cb_prog = 100024;
	m.rm_call.cb_vers = 1;
	m.rm_call.cb_proc = simu ? 5 : 2;
	m.rm_call.cb_cred.oa_flavor = AUTH_NONE;
	m.rm_call.cb_verf.oa_flavor = AUTH_NONE;
	xdrmem_create(&x, body, sizeof(pkt) - 28, XDR_ENCODE);
	if (!xdr_callmsg(&x, &m))
		errx(1, "callmsg");
	if (!simu && !(xdr_string(&x, &mon, 1024) && xdr_string(&x, &my, 1024) &&
	    xdr_int(&x, &prog) && xdr_int(&x, &vers) && xdr_int(&x, &proc) &&
	    xdr_opaque(&x, priv, 16)))
		errx(1, "args");
	len = xdr_getpos(&x);
	ip->ip_v = 4; ip->ip_hl = 5; ip->ip_ttl = 64; ip->ip_p = IPPROTO_UDP;
	ip->ip_len = htons(28 + len);
	ip->ip_src.s_addr = inet_addr(argv[1]);
	ip->ip_dst.s_addr = inet_addr(argv[2]);
	uh->uh_sport = htons(700); uh->uh_dport = htons(atoi(argv[3]));
	uh->uh_ulen = htons(8 + len); uh->uh_sum = 0;
	if ((s = socket(AF_INET, SOCK_RAW, IPPROTO_RAW)) < 0)
		err(1, "socket");
	setsockopt(s, IPPROTO_IP, IP_HDRINCL, &on, sizeof(on));
	memset(&sin, 0, sizeof(sin));
	sin.sin_family = AF_INET; sin.sin_len = sizeof(sin);
	sin.sin_addr = ip->ip_dst;
	if (sendto(s, pkt, 28 + len, 0, (struct sockaddr *)&sin, sizeof(sin)) < 0)
		err(1, "sendto");
	printf("sent %s from %s to %s:%s\n", simu ? "SM_SIMU_CRASH" : "SM_MON", argv[1], argv[2], argv[3]);
	return (0);
}
