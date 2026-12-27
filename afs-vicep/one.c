/*
 * No OpenAFS code and nothing out of bounds: the same shape as fit.c, to
 * see whether AddressSanitizer can be believed on this system.
 */
#include <sys/types.h>
#include <sys/stat.h>
#include <stdio.h>
#include <string.h>

static int __attribute__((noinline))
look(char *part, int *w)
{
    struct stat st;
    char file[256];
    int r;

    *w = 1;
    r = snprintf(file, sizeof(file), "%s/%s", part, "x");
    if (r < 0 || r >= (int)sizeof(file))
	return 0;
    return stat(file, &st) == 0;
}

static void __attribute__((noinline))
fill(void)
{
    volatile char b[8192];
    size_t i;

    for (i = 0; i < sizeof(b); i++)
	b[i] = (char)0xfe;
}

int
main(void)
{
    static char part[1200];
    int i, w, n = 0;

    for (i = 1; i < 1100; i++) {
	memset(part, 'y', i);
	part[i] = '\0';
	fill();
	n += look(part, &w);
	n += w - 1;
    }
    return n != 0;
}
