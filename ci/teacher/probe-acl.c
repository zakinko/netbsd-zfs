/* Print a file's NFSv4 ACL raw, and the trivial ACL libc compares it to. */
#define _ACL_PRIVATE
#include <sys/types.h>
#include <sys/acl.h>
#include <stdio.h>

static void
dump(const char *what, acl_t a)
{
	int i;

	printf("%s: cnt %d\n", what, a->ats_acl.acl_cnt);
	for (i = 0; i < a->ats_acl.acl_cnt; i++) {
		struct acl_entry *e = &a->ats_acl.acl_entry[i];
		printf("  tag %#x id %d perm %#x type %#x flags %#x\n",
		    e->ae_tag, (int)e->ae_id, e->ae_perm, e->ae_entry_type,
		    e->ae_flags);
	}
}

int
main(int argc, char **argv)
{
	int i, t;

	for (i = 1; i < argc; i++) {
		acl_t a = acl_get_file(argv[i], ACL_TYPE_NFS4), s;
		if (a == NULL) { perror(argv[i]); continue; }
		dump(argv[i], a);
		s = acl_strip_np(a, 0);
		if (s != NULL)
			dump("  strip", s);
		acl_is_trivial_np(a, &t);
		printf("  trivial %d\n", t);
	}
	return 0;
}
