/*
 * nfst - send single, well-formed RPCs to check that a patched server
 * answers them as intended.  Not a crash reproducer: every request here
 * is one the fixed code is expected to answer or refuse.
 */
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <rpc/rpc.h>
#include <rpc/pmap_clnt.h>
#include <err.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <netconfig.h>

#define MOUNTPROG_	100005
#define NFSPROG_	100003
#define NLMPROG_	100021
#define SMPROG_		100024

static struct timeval tmo = { 10, 0 };

struct fh { u_int len; char data[64]; };

static bool_t
xdr_fh(XDR *x, struct fh *f)
{
	char *p = f->data;
	return (xdr_bytes(x, &p, &f->len, 64));
}

/* mount v3 MNT result: status, fh */
struct mntres { u_int status; struct fh fh; };
static bool_t
xdr_mntres(XDR *x, struct mntres *r)
{
	if (!xdr_u_int(x, &r->status))
		return (FALSE);
	if (r->status != 0)
		return (TRUE);
	return (xdr_fh(x, &r->fh));
}
static bool_t
xdr_path(XDR *x, char **p)
{
	return (xdr_string(x, p, 1024));
}

struct dirop { struct fh dir; char *name; };
static bool_t
xdr_dirop(XDR *x, struct dirop *a)
{
	return (xdr_fh(x, &a->dir) && xdr_string(x, &a->name, 255));
}
/* LOOKUP3 result: status, then fh on success (rest ignored) */
static bool_t
xdr_lookres(XDR *x, struct mntres *r)
{
	return (xdr_mntres(x, r));
}

struct rdargs { struct fh dir; int plus; u_int count; };
static bool_t
xdr_rdargs(XDR *x, struct rdargs *a)
{
	u_int64_t cookie = 0;
	char verf[8] = { 0 };
	u_int dircount = a->count;

	if (!xdr_fh(x, &a->dir) || !xdr_u_int64_t(x, &cookie) ||
	    !xdr_opaque(x, verf, 8))
		return (FALSE);
	if (a->plus && !xdr_u_int(x, &dircount))
		return (FALSE);
	return (xdr_u_int(x, &a->count));
}
static bool_t
xdr_status(XDR *x, u_int *st)
{
	return (xdr_u_int(x, st));
}

struct slargs { struct fh dir; char *name; char *target; };
static bool_t
xdr_slargs(XDR *x, struct slargs *a)
{
	u_int t = 1, f = 0, mode = 0777;

	if (!xdr_fh(x, &a->dir) || !xdr_string(x, &a->name, 255))
		return (FALSE);
	/* sattr3: mode set, nothing else */
	if (!xdr_u_int(x, &t) || !xdr_u_int(x, &mode) || !xdr_u_int(x, &f) ||
	    !xdr_u_int(x, &f) || !xdr_u_int(x, &f) || !xdr_u_int(x, &f) ||
	    !xdr_u_int(x, &f))
		return (FALSE);
	return (xdr_string(x, &a->target, 4096));
}

/* nlm_sm_status: string mon_name<1024>; int state; opaque priv[16] */
struct smst { char *name; int state; char priv[16]; };
static bool_t
xdr_smst(XDR *x, struct smst *a)
{
	return (xdr_string(x, &a->name, 1024) && xdr_int(x, &a->state) &&
	    xdr_opaque(x, a->priv, 16));
}

/* sm_inter: sm_name { string mon_name<1024> }; my_id { string my_name; int prog, vers, proc } */
struct myid { char *name; int prog, vers, proc; };
static bool_t
xdr_myid(XDR *x, struct myid *a)
{
	return (xdr_string(x, &a->name, 1024) && xdr_int(x, &a->prog) &&
	    xdr_int(x, &a->vers) && xdr_int(x, &a->proc));
}
struct monarg { char *mon_name; struct myid id; char priv[16]; };
static bool_t
xdr_monid(XDR *x, struct monarg *a)
{
	return (xdr_string(x, &a->mon_name, 1024) && xdr_myid(x, &a->id));
}
static bool_t
xdr_mon(XDR *x, struct monarg *a)
{
	return (xdr_monid(x, a) && xdr_opaque(x, a->priv, 16));
}
struct smres { int res; int state; };
static bool_t
xdr_smres(XDR *x, struct smres *r)
{
	return (xdr_int(x, &r->res) && xdr_int(x, &r->state));
}
struct chge { char *name; int state; };
static bool_t
xdr_chge(XDR *x, struct chge *a)
{
	return (xdr_string(x, &a->name, 1024) && xdr_int(x, &a->state));
}
static bool_t
xdr_smstat(XDR *x, struct smres *r)
{
	return (xdr_int(x, &r->state));
}

struct rpcbq_ { u_int prog, vers; char *netid, *addr, *owner; };
static bool_t
xdr_rpcbq(XDR *x, void *v)
{
	struct rpcbq_ *a = v;
	return (xdr_u_int(x, &a->prog) && xdr_u_int(x, &a->vers) &&
	    xdr_string(x, &a->netid, 64) && xdr_string(x, &a->addr, 256) &&
	    xdr_string(x, &a->owner, 64));
}


/* NFSv2 SYMLINK: diropargs (fhandle[32], name), path, sattr (mode uid gid size atime mtime) */
struct sl2 { char fh[32]; char *name; char *target; u_int mode; };
static bool_t
xdr_sl2(XDR *x, struct sl2 *a)
{
	u_int m1 = 0xffffffff;
	return (xdr_opaque(x, a->fh, 32) && xdr_string(x, &a->name, 255) &&
	    xdr_string(x, &a->target, 1024) && xdr_u_int(x, &a->mode) &&
	    xdr_u_int(x, &m1) && xdr_u_int(x, &m1) && xdr_u_int(x, &m1) &&
	    xdr_u_int(x, &m1) && xdr_u_int(x, &m1) && xdr_u_int(x, &m1) &&
	    xdr_u_int(x, &m1));
}
/* MOUNT v1 MNT result: status, fhandle[32] */
struct mnt1 { u_int status; char fh[32]; };
static bool_t
xdr_mnt1(XDR *x, struct mnt1 *r)
{
	if (!xdr_u_int(x, &r->status))
		return (FALSE);
	return (r->status != 0 || xdr_opaque(x, r->fh, 32));
}
/* NFSv4 COMPOUND: PUTROOTFH, LOOKUP each component, READDIR; result: overall status and op count */
struct v4rd { int ncomp; char **comp; };
struct v4res { u_int status; };
static bool_t
xdr_v4rd(XDR *x, struct v4rd *a)
{
	char *tag = "";
	u_int minor = 0, n = a->ncomp + 2, op, z = 0, cnt = 8192, maxc = 32768;
	u_int64_t cookie = 0;
	char verf[8] = { 0 };
	int i;

	if (!xdr_string(x, &tag, 64) || !xdr_u_int(x, &minor) || !xdr_u_int(x, &n))
		return (FALSE);
	op = 24;				/* PUTROOTFH */
	if (!xdr_u_int(x, &op))
		return (FALSE);
	for (i = 0; i < a->ncomp; i++) {
		op = 15;			/* LOOKUP */
		if (!xdr_u_int(x, &op) || !xdr_string(x, &a->comp[i], 255))
			return (FALSE);
	}
	op = 26;				/* READDIR, empty attr bitmap */
	return (xdr_u_int(x, &op) && xdr_u_int64_t(x, &cookie) &&
	    xdr_opaque(x, verf, 8) && xdr_u_int(x, &cnt) && xdr_u_int(x, &maxc) &&
	    xdr_u_int(x, &z));
}
static bool_t
xdr_v4res(XDR *x, struct v4res *r)
{
	return (xdr_u_int(x, &r->status));	/* rest of the reply ignored */
}

static CLIENT *
cl(const char *host, u_long prog, u_long vers, const char *proto)
{
	CLIENT *c;
	struct netconfig *nc;
	const char *e = getenv("NFST_PROTO");

	/* NFST_PROTO=udp|tcp|udp6|tcp6 overrides the transport (netconfig netid) */
	if (e != NULL && strcmp(proto, "tcp") == 0)
		proto = e;
	if ((nc = getnetconfigent(proto)) == NULL)
		errx(1, "netconfig %s", proto);
	c = clnt_tp_create(host, prog, vers, nc);

	if (c == NULL)
		errx(1, "%s", clnt_spcreateerror("clnt_create"));
	return (c);
}

static void
call(CLIENT *c, u_long proc, xdrproc_t xa, void *a, xdrproc_t xr, void *r)
{
	enum clnt_stat st = clnt_call(c, proc, xa, a, xr, r, tmo);

	if (st != RPC_SUCCESS)
		errx(1, "%s", clnt_sperror(c, "clnt_call"));
}

static void
getroot(const char *host, char *export, struct fh *fh)
{
	CLIENT *c = cl(host, MOUNTPROG_, 3, "tcp");
	struct mntres r;

	memset(&r, 0, sizeof(r));
	c->cl_auth = authunix_create("localhost", 0, 0, 0, NULL);
	call(c, 1, (xdrproc_t)xdr_path, &export, (xdrproc_t)xdr_mntres, &r);
	if (r.status != 0)
		errx(1, "MNT %s: status %u", export, r.status);
	*fh = r.fh;
	clnt_destroy(c);
}

int
main(int argc, char **argv)
{
	CLIENT *c;
	struct fh root;
	u_int st = 0;

	if (argc < 3)
		errx(2, "usage");
	if (strcmp(argv[1], "readdir") == 0 && argc >= 7) {
		/* readdir HOST EXPORT DIR UID plus|plain COUNT */
		struct dirop d;
		struct mntres lr;
		struct rdargs ra;
		uid_t uid = atoi(argv[5]);

		getroot(argv[2], argv[3], &root);
		c = cl(argv[2], NFSPROG_, 3, "tcp");
		c->cl_auth = authunix_create("localhost", 0, 0, 0, NULL);
		d.dir = root; d.name = argv[4];
		memset(&lr, 0, sizeof(lr));
		call(c, 3, (xdrproc_t)xdr_dirop, &d, (xdrproc_t)xdr_lookres, &lr);
		if (lr.status != 0)
			errx(1, "LOOKUP %s: status %u", argv[4], lr.status);
		c->cl_auth = authunix_create("localhost", uid, uid, 0, NULL);
		ra.dir = lr.fh; ra.plus = strcmp(argv[6], "plus") == 0;
		ra.count = argc > 7 ? atoi(argv[7]) : 4096;
		call(c, ra.plus ? 17 : 16, (xdrproc_t)xdr_rdargs, &ra,
		    (xdrproc_t)xdr_status, &st);
		printf("%s %s uid %u: nfsstat3 %u\n",
		    ra.plus ? "READDIRPLUS" : "READDIR", argv[4], uid, st);
	} else if (strcmp(argv[1], "symlink2") == 0 && argc == 7) {
		/* symlink2 HOST EXPORT NAME TARGET MODE(octal) : NFSv2 SYMLINK as root */
		struct mnt1 m;
		struct sl2 a;
		char *ex = argv[3];

		c = cl(argv[2], MOUNTPROG_, 1, "tcp");
		c->cl_auth = authunix_create("localhost", 0, 0, 0, NULL);
		memset(&m, 0, sizeof(m));
		call(c, 1, (xdrproc_t)xdr_path, &ex, (xdrproc_t)xdr_mnt1, &m);
		if (m.status != 0)
			errx(1, "MNT v1 %s: status %u", ex, m.status);
		c = cl(argv[2], NFSPROG_, 2, "tcp");
		c->cl_auth = authunix_create("localhost", 0, 0, 0, NULL);
		memcpy(a.fh, m.fh, 32); a.name = argv[4]; a.target = argv[5];
		a.mode = strtoul(argv[6], NULL, 8);
		call(c, 13, (xdrproc_t)xdr_sl2, &a, (xdrproc_t)xdr_status, &st);
		printf("NFSv2 SYMLINK %s mode 0%o: nfsstat %u\n", argv[4], a.mode, st);
	} else if (strcmp(argv[1], "readdir4") == 0 && argc >= 5) {
		/* readdir4 HOST UID comp... : PUTROOTFH, LOOKUP comp..., READDIR as UID */
		struct v4rd a;
		struct v4res r;
		uid_t uid = atoi(argv[3]);

		c = cl(argv[2], NFSPROG_, 4, "tcp");
		c->cl_auth = authunix_create("localhost", uid, uid, 0, NULL);
		a.ncomp = argc - 4; a.comp = argv + 4;
		r.status = 99999;
		call(c, 1, (xdrproc_t)xdr_v4rd, &a, (xdrproc_t)xdr_v4res, &r);
		printf("NFSv4 READDIR %s uid %u: nfsstat4 %u\n", argv[argc - 1], uid, r.status);
	} else if (strcmp(argv[1], "symlink") == 0 && argc == 6) {
		/* symlink HOST EXPORT NAME TARGETLEN */
		struct slargs sa;
		size_t len = atoi(argv[5]);

		getroot(argv[2], argv[3], &root);
		c = cl(argv[2], NFSPROG_, 3, "tcp");
		c->cl_auth = authunix_create("localhost", 0, 0, 0, NULL);
		sa.dir = root; sa.name = argv[4];
		sa.target = malloc(len + 1);
		memset(sa.target, 'a', len); sa.target[len] = '\0';
		call(c, 10, (xdrproc_t)xdr_slargs, &sa, (xdrproc_t)xdr_status, &st);
		printf("SYMLINK %s target %zu bytes: nfsstat3 %u\n", argv[4], len, st);
	} else if (strcmp(argv[1], "smnotify") == 0 && argc == 4) {
		/* smnotify HOST SYSID : NLM_SM (vers 0) NLM_SM_NOTIFY */
		struct smst a;
		uint32_t sysid = atoi(argv[3]);

		memset(&a, 0, sizeof(a));
		a.name = "localhost"; a.state = 1;
		memcpy(a.priv, &sysid, sizeof(sysid));
		c = cl(argv[2], NLMPROG_, 0, "tcp");
		call(c, 1, (xdrproc_t)xdr_smst, &a, (xdrproc_t)xdr_void, NULL);
		printf("NLM_SM_NOTIFY to %s sysid %u: sent, replied\n", argv[2], sysid);
	} else if (strcmp(argv[1], "statd") == 0 && argc >= 4) {
		/* statd HOST stat|mon|unmon|unmonall|simu|notify [name] */
		struct smres r = { -1, -1 };
		struct monarg m;
		char *name = argc > 4 ? argv[4] : "localhost";

		memset(&m, 0, sizeof(m));
		m.mon_name = name; m.id.name = "localhost";
		m.id.prog = NLMPROG_; m.id.vers = 0; m.id.proc = 1;
		c = cl(argv[2], SMPROG_, 1, "tcp");
		if (strcmp(argv[3], "stat") == 0) {
			call(c, 1, (xdrproc_t)xdr_path, &name, (xdrproc_t)xdr_smres, &r);
			printf("SM_STAT via %s: res %d state %d\n", argv[2], r.res, r.state);
		} else if (strcmp(argv[3], "mon") == 0) {
			call(c, 2, (xdrproc_t)xdr_mon, &m, (xdrproc_t)xdr_smres, &r);
			printf("SM_MON via %s: res %d (0=succ 1=fail) state %d\n", argv[2], r.res, r.state);
		} else if (strcmp(argv[3], "unmon") == 0) {
			call(c, 3, (xdrproc_t)xdr_monid, &m, (xdrproc_t)xdr_smstat, &r);
			printf("SM_UNMON via %s: state %d\n", argv[2], r.state);
		} else if (strcmp(argv[3], "unmonall") == 0) {
			call(c, 4, (xdrproc_t)xdr_myid, &m.id, (xdrproc_t)xdr_smstat, &r);
			printf("SM_UNMON_ALL via %s: state %d\n", argv[2], r.state);
		} else if (strcmp(argv[3], "simu") == 0) {
			call(c, 5, (xdrproc_t)xdr_void, NULL, (xdrproc_t)xdr_void, NULL);
			printf("SM_SIMU_CRASH via %s: replied\n", argv[2]);
		} else if (strcmp(argv[3], "notify") == 0) {
			/* stat_chge { string mon_name; int state } */
			struct chge a;
			a.name = name; a.state = 3;
			call(c, 6, (xdrproc_t)xdr_chge, &a, (xdrproc_t)xdr_void, NULL);
			printf("SM_NOTIFY via %s naming %s: replied\n", argv[2], name);
		} else
			errx(2, "statd what?");
	} else if (strcmp(argv[1], "getaddr") == 0 && argc == 6) {
		/* getaddr HOST NETID PROG VERS : what rpcbind (v4 GETADDR) tells this caller */
		struct myid q;	/* reuse: xdr below */
		char *ua = NULL, *empty = "";
		u_int prog = atol(argv[4]), vers = atol(argv[5]);
		XDR *dummy = NULL; (void)dummy; (void)q;

		c = cl(argv[2], 100000, 4, argv[3]);
		struct rpcbq { u_int prog, vers; char *netid, *addr, *owner; } rq =
		    { prog, vers, argv[3], empty, empty };
		call(c, 3, (xdrproc_t)xdr_rpcbq, &rq, (xdrproc_t)xdr_wrapstring, &ua);
		printf("GETADDR asked at %s over %s for %u: \"%s\"\n", argv[2], argv[3], prog, ua);
	} else if (strcmp(argv[1], "callit") == 0 && argc >= 5) {
		/* callit HOST PROG VERS : NULL procedure through rpcbind */
		struct sockaddr_in sin;
		u_long port = 0;
		struct timeval t = { 6, 0 };
		enum clnt_stat cs;

		memset(&sin, 0, sizeof(sin));
		sin.sin_family = AF_INET;
		sin.sin_len = sizeof(sin);
		sin.sin_addr.s_addr = inet_addr(argv[2]);
		sin.sin_port = htons(111);
		u_long proc = argc > 5 ? atol(argv[5]) : 0;
		char *name = "localhost";
		struct smres r = { -1, -1 };

		/* SM_STAT (prog 100024 proc 1) takes a name; the others here take nothing */
		if (atol(argv[3]) == SMPROG_ && proc == 1)
			cs = pmap_rmtcall(&sin, SMPROG_, atol(argv[4]), proc,
			    (xdrproc_t)xdr_path, (char *)&name, (xdrproc_t)xdr_smres, (char *)&r, t, &port);
		else if (atol(argv[3]) == NLMPROG_ && proc == 1) {
			/* NLM_SM_NOTIFY naming a sysid nobody has */
			struct smst a;
			uint32_t sysid = 0xfffffff0;

			memset(&a, 0, sizeof(a));
			a.name = name; a.state = 1;
			memcpy(a.priv, &sysid, sizeof(sysid));
			cs = pmap_rmtcall(&sin, NLMPROG_, atol(argv[4]), proc,
			    (xdrproc_t)xdr_smst, (char *)&a, (xdrproc_t)xdr_void, NULL, t, &port);
		} else
			cs = pmap_rmtcall(&sin, atol(argv[3]), atol(argv[4]), proc,
			    (xdrproc_t)xdr_void, NULL, (xdrproc_t)xdr_void, NULL, t, &port);
		printf("CALLIT via %s prog %s vers %s proc %lu: %s (port %lu)\n", argv[2],
		    argv[3], argv[4], proc, clnt_sperrno(cs), port);
	} else
		errx(2, "usage");
	return (0);
}
