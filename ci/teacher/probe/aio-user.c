/* As an ordinary user: aio_read(2) from /dev/zero. */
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
	memset(&cb, 0, sizeof(cb));
	cb.aio_fildes = fd;
	cb.aio_buf = buf;
	cb.aio_nbytes = sizeof(buf);
	if (aio_read(&cb) == -1)
		err(1, "aio_read");
	aio_suspend(l, 1, NULL);
	printf("aio_read returned %zd\n", aio_return(&cb));
	return 0;
}
