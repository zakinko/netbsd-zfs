/*
 * As root: aio_write(2) a pattern that changes with the position to a
 * disk device, in more than one MAXPHYS piece and a remainder, then
 * aio_read(2) it back from a different offset and compare.
 *
 *	aio-dev /dev/rvnd0d
 */
#include <sys/param.h>
#include <aio.h>
#include <err.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define LEN	(3 * MAXPHYS + 512)
#define OFF	(7 * 512)

static ssize_t
go(int fd, char *buf, int write)
{
	struct aiocb cb;
	const struct aiocb *l[1] = { &cb };

	memset(&cb, 0, sizeof(cb));
	cb.aio_fildes = fd;
	cb.aio_buf = buf;
	cb.aio_nbytes = LEN;
	cb.aio_offset = OFF;
	if ((write ? aio_write(&cb) : aio_read(&cb)) == -1)
		err(1, "aio");
	while (aio_error(&cb) == EINPROGRESS)
		aio_suspend(l, 1, NULL);
	if (aio_error(&cb) != 0)
		warnc(aio_error(&cb), "%s", write ? "aio_write" : "aio_read");
	return aio_return(&cb);
}

int
main(int argc, char **argv)
{
	char *w = malloc(LEN), *r = malloc(LEN);
	ssize_t n;
	size_t i;
	int fd;

	if (argc != 2 || w == NULL || r == NULL)
		errx(1, "usage: aio-dev device");
	if ((fd = open(argv[1], O_RDWR)) == -1)
		err(1, "%s", argv[1]);
	for (i = 0; i < LEN; i++)
		w[i] = (char)(i * 7 + i / 512);
	memset(r, 0, LEN);
	if ((n = go(fd, w, 1)) != LEN)
		errx(1, "aio_write returned %zd", n);
	if ((n = go(fd, r, 0)) != LEN)
		errx(1, "aio_read returned %zd", n);
	if (memcmp(w, r, LEN) != 0)
		errx(1, "the data read back differ");
	if (pread(fd, r, 512, OFF + LEN - 512) != 512 ||
	    memcmp(r, w + LEN - 512, 512) != 0)
		errx(1, "pread sees other data at the end");
	printf("aio on %s: %d bytes written and read back\n", argv[1], LEN);
	return 0;
}
