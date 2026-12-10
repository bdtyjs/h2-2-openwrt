#include <errno.h>
#include <fcntl.h>
#include <mtd/ubi-user.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

int main(int argc, char *argv[])
{
    if (argc < 3)
        return EXIT_FAILURE;

    int fd = open(argv[2], O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        perror(argv[2]);
        return EXIT_FAILURE;
    }

    int result;
    if (argc == 4 && strcmp(argv[1], "attach") == 0) {
        char *end;
        errno = 0;
        const long index = strtol(argv[3], &end, 10);
        if (errno || end == argv[3] || *end || index < 0 || index > 63) {
            close(fd);
            return EXIT_FAILURE;
        }
        struct ubi_attach_req request = {
            .ubi_num = 0,
            .mtd_num = (int)index,
            .vid_hdr_offset = 2048,
        };
        result = ioctl(fd, UBI_IOCATT, &request);
    } else if (argc == 3 && strcmp(argv[1], "block") == 0) {
        struct ubi_blkcreate_req request = {0};
        result = ioctl(fd, UBI_IOCVOLCRBLK, &request);
    } else {
        close(fd);
        return EXIT_FAILURE;
    }

    if (result < 0)
        perror(argv[1]);
    close(fd);
    return result < 0 ? EXIT_FAILURE : EXIT_SUCCESS;
}
