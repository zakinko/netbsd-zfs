/*
 * As an ordinary user: aio_read(2) from /dev/zero.  Before the bounce in
 * sys_aio.c this panicked a DIAGNOSTIC kernel (spec_read's vmspace
 * assertion); it has to return 4096 zeros.
 */
#include <aio.h>
#include <err.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

int
main(void)
{
	static char buf[4096];
	struct aiocb cb;
	const struct aiocb *l[1] = { &cb };
	int fd = open("/dev/zero", O_RDONLY);

	if (fd == -1)
		err(1, "open");
	memset(buf, 0xa5, sizeof(buf));
	memset(&cb, 0, sizeof(cb));
	cb.aio_fildes = fd;
	cb.aio_buf = buf;
	cb.aio_nbytes = sizeof(buf);
	if (aio_read(&cb) == -1)
		err(1, "aio_read");
	aio_suspend(l, 1, NULL);
	ssize_t n = aio_return(&cb);
	size_t i;

	for (i = 0; i < sizeof(buf); i++)
		if (buf[i] != 0)
			break;
	printf("aio_read returned %zd, %s\n", n,
	    n == sizeof(buf) && i == sizeof(buf) ? "zeros" : "WRONG DATA");
	return n == sizeof(buf) && i == sizeof(buf) ? 0 : 1;
}
