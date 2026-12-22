/* Connect to 127.0.0.1:2049 and reset at once, N times. */
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int
main(int argc, char **argv)
{
	int i, n = argc > 1 ? atoi(argv[1]) : 100;
	struct sockaddr_in sin = { .sin_family = AF_INET, .sin_port = htons(2049) };
	struct linger lg = { 1, 0 };

	sin.sin_addr.s_addr = inet_addr("127.0.0.1");
	for (i = 0; i < n; i++) {
		int s = socket(AF_INET, SOCK_STREAM, 0);
		setsockopt(s, SOL_SOCKET, SO_LINGER, &lg, sizeof(lg));
		connect(s, (struct sockaddr *)&sin, sizeof(sin));
		close(s);
	}
	printf("%d resets\n", n);
	return 0;
}
