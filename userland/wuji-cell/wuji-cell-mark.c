/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/*
 * The one record wuji-cell.sh keeps: was the modem being tried when the tablet went down?
 *   wuji-cell-mark get FILE          prints it. 3: there is none. Anything else but 0: do not trust it
 *   wuji-cell-mark put FILE TEXT     0 only once TEXT is the record and on the flash, whatever happens the moment after
 * A line "TEXT CHECKSUM". The old record stays whole until the new one takes its name.
 */
#include <errno.h>
#include <fcntl.h>
#include <libgen.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

enum { TextMax = 100, LineMax = TextMax + 10 };          /* " %08x\n" */

static uint32_t
checksum(const char *text, size_t n)
{
	uint32_t h = 2166136261u;                       /* FNV-1a */
	while (n--) {
		h = (h ^ (uint8_t)*text++) * 16777619u;
	}
	return h;
}

static int
failed(const char *what)
{
	perror(what);
	return 1;
}

static int
get(const char *file)
{
	char line[LineMax + 1], sum[12];
	const int fd = open(file, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
	if (fd < 0) {
		return errno == ENOENT ? 3 : failed(file);
	}
	const ssize_t got = read(fd, line, sizeof(line));
	close(fd);
	if (got < 11) {
		return 1;
	}
	const size_t n = (size_t)got - 10;
	snprintf(sum, sizeof(sum), " %08x\n", checksum(line, n));
	if (memcmp(line + n, sum, 10)) {
		return 1;
	}
	return printf("%.*s\n", (int)n, line) > 0 && fflush(stdout) == 0 ? 0 : 1;
}

/* fsync() leaves it in the drive's cache on macOS, and says nothing when it does. */
static int
landed(int fd)
{
	const int bad = fcntl(fd, F_FULLFSYNC);
	return close(fd) == 0 && bad != -1;
}

static int
put(const char *file, const char *text)
{
	char line[LineMax + 1], next[1024], dir[1024];
	const size_t n = strlen(text);
	if (n < 1 || n > TextMax || strchr(text, '\n') || strlen(file) + 5 > sizeof(next)) {
		errno = EINVAL;
		return failed("put");
	}
	const size_t length = (size_t)snprintf(line, sizeof(line), "%s %08x\n", text, checksum(text, n));
	snprintf(next, sizeof(next), "%s.new", file);
	strcpy(dir, file);

	int fd = open(next, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0600);
	if (fd < 0) {
		return failed(next);
	}
	if (write(fd, line, length) != (ssize_t)length) {
		return failed("write");
	}
	if (!landed(fd)) {
		return failed("the record on the flash");
	}
	if (rename(next, file)) {
		return failed("rename");
	}
	fd = open(dirname(dir), O_RDONLY | O_CLOEXEC);   /* the name is the directory's */
	if (fd < 0 || !landed(fd)) {
		return failed("its name on the flash");
	}
	return 0;
}

int
main(int argc, char **argv)
{
	if (argc == 3 && !strcmp(argv[1], "get")) {
		return get(argv[2]);
	}
	if (argc == 4 && !strcmp(argv[1], "put")) {
		return put(argv[2], argv[3]);
	}
	fputs("usage: wuji-cell-mark get FILE | put FILE TEXT\n", stderr);
	return 64;
}
