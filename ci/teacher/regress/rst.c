/*
 * Connect to 127.0.0.1:2049 and reset at once, N times.  Each connect is
 * non-blocking and given a second: with the listener stopped and its
 * queue full, a blocking connect would wait for TCP's own timeout.
 */
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int
main(int argc, char **argv)
{
	int i, n = argc > 1 ? atoi(argv[1]) : 100, done = 0;
	struct sockaddr_in sin = { .sin_family = AF_INET, .sin_port = htons(2049) };
	struct linger lg = { 1, 0 };

	sin.sin_addr.s_addr = inet_addr("127.0.0.1");
	for (i = 0; i < n; i++) {
		int s = socket(AF_INET, SOCK_STREAM, 0);
		struct pollfd pfd = { .fd = s, .events = POLLOUT };

		setsockopt(s, SOL_SOCKET, SO_LINGER, &lg, sizeof(lg));
		fcntl(s, F_SETFL, O_NONBLOCK);
		if (connect(s, (struct sockaddr *)&sin, sizeof(sin)) == 0 ||
		    (poll(&pfd, 1, 1000) == 1 && (pfd.revents & POLLOUT)))
			done++;
		close(s);
	}
	printf("%d resets of %d connects\n", done, n);
	return 0;
}
