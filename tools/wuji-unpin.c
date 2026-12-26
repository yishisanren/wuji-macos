// SPDX-License-Identifier: MIT
#include <fcntl.h>
#include <linux/fs.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <unistd.h>
int main(int argc, char **argv) {
    struct stat st;
    int fd = argc == 3 ? open(argv[1], O_WRONLY | O_NOFOLLOW | O_NONBLOCK) : -1;
    if (fd < 0 || fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_nlink != 1 ||
        st.st_ino != strtoull(argv[2], NULL, 10)) return 1;
    unsigned zero = 0;
    if (ioctl(fd, _IOW(0xf5, 13, unsigned), &zero) < 0) return 2; // F2FS_IOC_SET_PIN_FILE
    return ftruncate(fd, 0) || fsync(fd) || fstat(fd, &st) || st.st_size || close(fd);
}
