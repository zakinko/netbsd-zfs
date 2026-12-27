/*
 * Call VIsAlwaysAttach() and VIsNeverAttach(), taken out of partition.c,
 * for paths of every length, on a stack full of non-NUL bytes.
 */
#include <sys/types.h>
#include <sys/stat.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define AFS_NAMEI_ENV 1
#define afs_stat_st stat
#define afs_stat stat
#define OS_DIRSEP "/"
#ifndef VICE_PARTITION_PREFIX
#define VICE_PARTITION_PREFIX "/vicep"
#endif
#define VICE_PREFIX_SIZE (sizeof(VICE_PARTITION_PREFIX)-1)
#define VICE_ALWAYSATTACH_FILE "AlwaysAttach"
#define VICE_NEVERATTACH_FILE "NeverAttach"

#include "funcs.h"

/* Not part of what is tested; gcc 5's AddressSanitizer trips over it. */
#if defined(__GNUC__) && (__GNUC__ > 4 || __GNUC_MINOR__ >= 8)
__attribute__((no_sanitize_address))
#endif
static void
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
    static char part[1200], file[1300];
    int len, on, a, n, w, bad = 0;
    const char *root = VICE_PARTITION_PREFIX "a";

    mkdir(root, 0755);
    for (len = (int)strlen(root); len < 1100; len++) {
	memset(part, 'x', sizeof(part));
	memcpy(part, root, strlen(root));
	if (len > (int)strlen(root) + 1)
	    part[strlen(root)] = '/';
	part[len] = '\0';
	for (on = 0; on < 2; on++) {
	    int made = 0, want;
	    if (on && (len == (int)strlen(root) || (len > 9 && len < 243))) {
		mkdir(part, 0755);
		sprintf(file, "%s/AlwaysAttach", part);
		fclose(fopen(file, "w"));
		sprintf(file, "%s/NeverAttach", part);
		fclose(fopen(file, "w"));
		made = 1;
	    }
	    fill(); a = VIsAlwaysAttach(part, &w);
	    fill(); n = VIsNeverAttach(part);
	    want = made;
	    /* checkfile is 256 bytes: "/AlwaysAttach" 13, "/NeverAttach" 12 */
	    if (a != (want && len + 13 < 256) || n != (want && len + 12 < 256) || w != 1) {
		if (bad++ < 5)
		    printf("len %d file %d: always %d never %d\n", len, made, a, n);
	    }
	    if (made) {
		unlink(file);
		sprintf(file, "%s/AlwaysAttach", part);
		unlink(file);
		if (len != (int)strlen(root))
		    rmdir(part);
	    }
	}
    }
    rmdir(root);
    printf("lengths checked, %d wrong\n", bad);
    return bad != 0;
}
