/* lk FILE hold SECS | test | try | flock SECS | flocktry : fcntl/flock lock probes */
#include <sys/file.h>
#include <err.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int
main(int argc, char **argv)
{
	struct flock fl;
	int fd;

	if (argc < 3)
		errx(2, "usage");
	if ((fd = open(argv[1], O_RDWR | O_CREAT, 0644)) == -1)
		err(1, "open");
	memset(&fl, 0, sizeof(fl));
	fl.l_type = F_WRLCK; fl.l_whence = SEEK_SET;
	if (strcmp(argv[2], "hold") == 0) {
		if (fcntl(fd, F_SETLK, &fl) == -1)
			err(1, "F_SETLK");
		printf("pid %d: write lock taken\n", getpid()); fflush(stdout);
		sleep(atoi(argv[3]));
		fl.l_type = F_UNLCK;
		if (fcntl(fd, F_SETLK, &fl) == -1)
			err(1, "F_UNLCK");
		printf("pid %d: unlocked\n", getpid());
	} else if (strcmp(argv[2], "test") == 0) {
		if (fcntl(fd, F_GETLK, &fl) == -1)
			err(1, "F_GETLK");
		if (fl.l_type == F_UNLCK)
			printf("F_GETLK: not locked\n");
		else
			printf("F_GETLK: locked by pid %d\n", (int)fl.l_pid);
	} else if (strcmp(argv[2], "try") == 0) {
		if (fcntl(fd, F_SETLK, &fl) == -1)
			printf("F_SETLK: refused (%s)\n", strerror(errno));
		else
			printf("F_SETLK: got it\n");
	} else if (strcmp(argv[2], "flocktry") == 0) {
		if (flock(fd, LOCK_EX | LOCK_NB) == -1)
			printf("flock: refused (%s)\n", strerror(errno));
		else
			printf("flock: got it\n");
	} else if (strcmp(argv[2], "flock") == 0) {
		if (flock(fd, LOCK_EX | LOCK_NB) == -1)
			err(1, "flock");
		printf("pid %d: flock taken\n", getpid()); fflush(stdout);
		sleep(atoi(argv[3]));
		if (flock(fd, LOCK_UN) == -1)
			err(1, "LOCK_UN");
		printf("pid %d: flock released\n", getpid());
	}
	return (0);
}
