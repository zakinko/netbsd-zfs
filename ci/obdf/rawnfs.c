/*
 * rawnfs: send single NFS v2/v3, MOUNT and NLM requests over UDP with
 * hand-built XDR, so that fields a normal client never leaves unset can
 * be left unset.  Run as root on the server itself (127.0.0.1).
 *
 *   rawnfs create3   <export> <name> unchecked|guarded unset|<octal>
 *   rawnfs mknod3    <export> <name> unset|<octal>          (a FIFO)
 *   rawnfs symlink3  <export> <name> <targetlen> unset|<octal>
 *   rawnfs symlink2  <export> <name> <targetlen> <mode, hex>
 *   rawnfs create2   <export> <name> <mode, hex> <size, hex>
 *   rawnfs readdir3  <export> <dir> <cookie, hex>   (uses the verifier of a first READDIR)
 *   rawnfs readdir3list <export> <dir>               (name and cookie of each entry)
 *   rawnfs nlmlock   <export> <name> <caller> <svid>
 *   rawnfs nlmtest0  <caller>                       (NLM4_TEST, zero-length fh)
 */
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <err.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static uint8_t buf[65536], rbuf[65536];
static size_t blen, rlen, rpos;
static int sock;
static uint32_t xid;	/* random: nfsd's request cache keys on xid */

static void
put32(uint32_t v)
{
	v = htonl(v);
	memcpy(buf + blen, &v, 4);
	blen += 4;
}

static void
put64(uint64_t v)
{
	put32((uint32_t)(v >> 32));
	put32((uint32_t)v);
}

static void
putop(const void *p, size_t n)		/* variable opaque */
{
	put32((uint32_t)n);
	if (n)
		memcpy(buf + blen, p, n);
	blen += n;
	while (blen % 4)
		buf[blen++] = 0;
}

static void
putfix(const void *p, size_t n)		/* fixed opaque */
{
	memcpy(buf + blen, p, n);
	blen += n;
	while (blen % 4)
		buf[blen++] = 0;
}

static uint32_t
get32(void)
{
	uint32_t v;

	if (rpos + 4 > rlen)
		errx(2, "short reply");
	memcpy(&v, rbuf + rpos, 4);
	rpos += 4;
	return ntohl(v);
}

static void
getop(uint8_t *p, size_t *n, size_t max)
{
	size_t l = get32();

	if (l > max || rpos + l > rlen)
		errx(2, "bad opaque length %zu", l);
	memcpy(p, rbuf + rpos, l);
	*n = l;
	rpos += (l + 3) & ~3UL;
}

static void
skip(size_t n)
{
	rpos += n;
}

static void
callhdr(uint32_t prog, uint32_t vers, uint32_t proc)
{
	blen = 0;
	put32(++xid);
	put32(0);		/* CALL */
	put32(2);
	put32(prog);
	put32(vers);
	put32(proc);
	put32(1);		/* AUTH_UNIX */
	put32(24);
	put32(0);		/* stamp */
	put32(4);
	putfix("raw", 4);
	put32(0);		/* uid */
	put32(0);		/* gid */
	put32(0);		/* gids */
	put32(0);		/* verf AUTH_NONE */
	put32(0);
}

/* returns 0 and leaves rpos at the results, or -1 on timeout */
static int
rpc(uint16_t port)
{
	struct sockaddr_in sin;
	ssize_t n;
	int tries;

	memset(&sin, 0, sizeof(sin));
	sin.sin_family = AF_INET;
	sin.sin_port = htons(port);
	sin.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	for (tries = 0; tries < 2; tries++) {
		if (sendto(sock, buf, blen, 0, (struct sockaddr *)&sin,
		    sizeof(sin)) < 0)
			err(2, "sendto");
		for (;;) {
			n = recv(sock, rbuf, sizeof(rbuf), 0);
			if (n < 0) {
				if (errno == EAGAIN || errno == EWOULDBLOCK)
					break;
				err(2, "recv");
			}
			rlen = (size_t)n;
			rpos = 0;
			if (get32() != xid)
				continue;
			if (get32() != 1 || get32() != 0)
				errx(2, "rpc denied");
			get32();
			skip(get32());
			if (get32() != 0)
				errx(2, "rpc accept_stat not SUCCESS");
			return 0;
		}
	}
	return -1;
}

static uint16_t
getport(uint32_t prog, uint32_t vers)
{
	callhdr(100000, 2, 3);
	put32(prog);
	put32(vers);
	put32(17);
	put32(0);
	if (rpc(111) < 0)
		errx(2, "portmap timeout");
	return (uint16_t)get32();
}

static uint8_t fh[64];
static size_t fhlen;

static void
mnt(const char *path, int v3)
{
	uint16_t p = getport(100005, v3 ? 3 : 1);
	uint32_t st;

	callhdr(100005, v3 ? 3 : 1, 1);
	putop(path, strlen(path));
	if (rpc(p) < 0)
		errx(2, "mount timeout");
	if ((st = get32()) != 0)
		errx(2, "MNT %s: %u", path, st);
	if (v3)
		getop(fh, &fhlen, 64);
	else {
		memcpy(fh, rbuf + rpos, 32);
		fhlen = 32;
	}
}

static void
putfh(int v3)
{
	if (v3)
		putop(fh, fhlen);
	else
		putfix(fh, 32);
}

static void
sattr3(const char *mode)
{
	if (strcmp(mode, "unset") == 0)
		put32(0);
	else {
		put32(1);
		put32((uint32_t)strtoul(mode, NULL, 8));
	}
	put32(0);		/* uid */
	put32(0);		/* gid */
	put32(0);		/* size */
	put32(0);		/* atime DONT_CHANGE */
	put32(0);		/* mtime */
}

static void
sattr2(uint32_t mode, uint32_t size)
{
	put32(mode);
	put32(0xffffffff);
	put32(0xffffffff);
	put32(size);
	put32(0xffffffff);
	put32(0xffffffff);
	put32(0xffffffff);
	put32(0xffffffff);
}

static void
target(size_t n)
{
	char *t = malloc(n + 1);

	if (t == NULL)
		err(2, "malloc");
	memset(t, 'a', n);
	putop(t, n);
	free(t);
}

static void
lookup3(const char *name)
{
	uint32_t st;

	callhdr(100003, 3, 3);
	putfh(1);
	putop(name, strlen(name));
	if (rpc(2049) < 0)
		errx(2, "LOOKUP timeout");
	if ((st = get32()) != 0)
		errx(2, "LOOKUP %s: %u", name, st);
	getop(fh, &fhlen, 64);
}

static void
nlmlock(const char *caller, uint32_t svid, int test)
{
	uint16_t p = getport(100021, 4);

	callhdr(100021, 4, test ? 1 : 2);
	putop("ck", 2);			/* cookie */
	if (!test)
		put32(0);		/* block */
	put32(1);			/* exclusive */
	putop(caller, strlen(caller));
	putop(fh, fhlen);
	putop("oh", 2);
	put32(svid);
	put64(0);
	put64(0);
	if (!test) {
		put32(1);		/* reclaim: not refused for the grace period */
		put32(1);		/* state */
	}
	if (rpc(p) < 0) {
		printf("NLM4_%s: no reply\n", test ? "TEST" : "LOCK");
		return;
	}
	{
		uint8_t c[16];
		size_t cl;

		getop(c, &cl, sizeof(c));
	}
	printf("NLM4_%s: %u\n", test ? "TEST" : "LOCK", get32());
}

int
main(int argc, char **argv)
{
	struct sockaddr_in sin;
	struct timeval tv = { 4, 0 };
	int port;

	if (argc < 3)
		errx(2, "usage");
	xid = arc4random();
	if ((sock = socket(AF_INET, SOCK_DGRAM, 0)) < 0)
		err(2, "socket");
	memset(&sin, 0, sizeof(sin));
	sin.sin_family = AF_INET;
	for (port = 1023; port >= 600; port--) {
		sin.sin_port = htons((uint16_t)port);
		if (bind(sock, (struct sockaddr *)&sin, sizeof(sin)) == 0)
			break;
	}
	if (port < 600)
		err(2, "no reserved port");
	setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

	if (strcmp(argv[1], "create3") == 0 && argc == 6) {
		mnt(argv[2], 1);
		callhdr(100003, 3, 8);
		putfh(1);
		putop(argv[3], strlen(argv[3]));
		put32(strcmp(argv[4], "guarded") == 0 ? 1 : 0);
		sattr3(argv[5]);
		if (rpc(2049) < 0)
			errx(1, "CREATE3 %s: no reply", argv[3]);
		printf("CREATE3 %s %s mode %s: %u\n", argv[3], argv[4],
		    argv[5], get32());
	} else if (strcmp(argv[1], "mknod3") == 0 && argc == 5) {
		mnt(argv[2], 1);
		callhdr(100003, 3, 11);
		putfh(1);
		putop(argv[3], strlen(argv[3]));
		put32(7);		/* NF3FIFO */
		sattr3(argv[4]);
		if (rpc(2049) < 0)
			errx(1, "MKNOD3 %s: no reply", argv[3]);
		printf("MKNOD3 fifo %s mode %s: %u\n", argv[3], argv[4],
		    get32());
	} else if (strcmp(argv[1], "symlink3") == 0 && argc == 6) {
		mnt(argv[2], 1);
		callhdr(100003, 3, 10);
		putfh(1);
		putop(argv[3], strlen(argv[3]));
		sattr3(argv[5]);
		target(strtoul(argv[4], NULL, 10));
		if (rpc(2049) < 0)
			errx(1, "SYMLINK3 %s: no reply", argv[3]);
		printf("SYMLINK3 %s len %s mode %s: %u\n", argv[3], argv[4],
		    argv[5], get32());
	} else if (strcmp(argv[1], "symlink2") == 0 && argc == 6) {
		mnt(argv[2], 0);
		callhdr(100003, 2, 13);
		putfh(0);
		putop(argv[3], strlen(argv[3]));
		target(strtoul(argv[4], NULL, 10));
		sattr2((uint32_t)strtoul(argv[5], NULL, 16), 0xffffffff);
		if (rpc(2049) < 0)
			errx(1, "SYMLINK2 %s: no reply", argv[3]);
		printf("SYMLINK2 %s mode 0x%s: %u\n", argv[3], argv[5], get32());
	} else if (strcmp(argv[1], "create2") == 0 && argc == 6) {
		mnt(argv[2], 0);
		callhdr(100003, 2, 9);
		putfh(0);
		putop(argv[3], strlen(argv[3]));
		sattr2((uint32_t)strtoul(argv[4], NULL, 16),
		    (uint32_t)strtoul(argv[5], NULL, 16));
		if (rpc(2049) < 0)
			errx(1, "CREATE2 %s: no reply", argv[3]);
		printf("CREATE2 %s mode 0x%s size 0x%s: %u\n", argv[3], argv[4],
		    argv[5], get32());
	} else if (strcmp(argv[1], "readdir3") == 0 && argc == 5) {
		uint8_t verf[8];
		uint32_t st;

		mnt(argv[2], 1);
		lookup3(argv[3]);
		callhdr(100003, 3, 16);
		putfh(1);
		put64(0);
		put64(0);
		put32(8192);
		if (rpc(2049) < 0)
			errx(1, "READDIR3 cookie 0: no reply");
		if ((st = get32()) != 0)
			errx(1, "READDIR3 cookie 0: %u", st);
		if (get32())
			skip(84);
		memcpy(verf, rbuf + rpos, 8);
		callhdr(100003, 3, 16);
		putfh(1);
		put64(strtoull(argv[4], NULL, 16));
		putfix(verf, 8);
		put32(8192);
		if (rpc(2049) < 0)
			errx(1, "READDIR3 %s cookie 0x%s: no reply", argv[3],
			    argv[4]);
		printf("READDIR3 %s cookie 0x%s: %u\n", argv[3], argv[4],
		    get32());
	} else if (strcmp(argv[1], "readdir3list") == 0 && argc == 4) {
		uint32_t st;
		uint8_t name[256];
		size_t nl;
		uint64_t ck;

		mnt(argv[2], 1);
		lookup3(argv[3]);
		callhdr(100003, 3, 16);
		putfh(1);
		put64(0);
		put64(0);
		put32(8192);
		if (rpc(2049) < 0)
			errx(1, "READDIR3: no reply");
		if ((st = get32()) != 0)
			errx(1, "READDIR3: %u", st);
		if (get32())
			skip(84);
		skip(8);
		while (get32()) {
			skip(8);
			getop(name, &nl, sizeof(name) - 1);
			name[nl] = 0;
			ck = (uint64_t)get32() << 32;
			ck |= get32();
			printf("%s %llx\n", name, (unsigned long long)ck);
		}
	} else if (strcmp(argv[1], "nlmlock") == 0 && argc == 6) {
		mnt(argv[2], 1);
		lookup3(argv[3]);
		nlmlock(argv[4], (uint32_t)atoi(argv[5]), 0);
	} else if (strcmp(argv[1], "nlmtest0") == 0 && argc == 3) {
		fhlen = 0;
		nlmlock(argv[2], 7, 1);
	} else
		errx(2, "usage");
	return 0;
}
