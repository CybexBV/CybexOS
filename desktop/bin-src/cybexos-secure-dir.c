/* Create and verify a private, owner-checked, non-symlink directory, then
 * emit a 32-char lowercase hex token for unpredictable temporary filenames.
 *
 * Used by Hyprland's Lua configuration (workspace_state.lua and
 * keybinding_preferences.lua) in place of spawning Python on cold boot.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stddef.h>
#include <string.h>
#include <sys/random.h>
#include <sys/stat.h>
#include <unistd.h>

static int is_existing_dir(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && S_ISDIR(st.st_mode);
}

static int mkdir_p(char *path, mode_t mode) {
    for (char *p = path + 1; *p != '\0'; p++) {
        if (*p != '/')
            continue;
        *p = '\0';
        if (mkdir(path, mode) != 0) {
            int err = errno;
            if (err != EEXIST && !((err == EROFS || err == EACCES || err == EPERM) && is_existing_dir(path))) {
                *p = '/';
                return -1;
            }
        }
        *p = '/';
    }
    if (mkdir(path, mode) != 0 && errno != EEXIST)
        return -1;
    return 0;
}

static int fill_random(unsigned char *buf, size_t len) {
    size_t got = 0;
    while (got < len) {
        ssize_t n = getrandom(buf + got, len - got, 0);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            if (errno == ENOSYS) {
                int fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
                if (fd < 0)
                    return -1;
                while (got < len) {
                    n = read(fd, buf + got, len - got);
                    if (n < 0) {
                        if (errno == EINTR)
                            continue;
                        close(fd);
                        return -1;
                    }
                    if (n == 0) {
                        close(fd);
                        return -1;
                    }
                    got += (size_t)n;
                }
                close(fd);
                return 0;
            }
            return -1;
        }
        got += (size_t)n;
    }
    return 0;
}

static int write_all(int fd, const char *buf, size_t len) {
    while (len > 0) {
        ssize_t n = write(fd, buf, len);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            return -1;
        }
        buf += (size_t)n;
        len -= (size_t)n;
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 2 || argv[1][0] == '\0')
        return 1;

    size_t len = strlen(argv[1]);
    if (len >= PATH_MAX)
        return 1;

    char path[PATH_MAX];
    memcpy(path, argv[1], len + 1);
    /* Strip trailing slashes (except "/") so O_NOFOLLOW never follows a symlink. */
    while (len > 1 && path[len - 1] == '/')
        path[--len] = '\0';

    /* Fast path: open existing directory directly without traversing read-only
     * root ancestors via mkdir_p(); fall back to mkdir_p() only on ENOENT.
     */
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        if (errno != ENOENT || mkdir_p(path, 0700) != 0)
            return 1;
        fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0)
            return 1;
    }

    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != geteuid()) {
        close(fd);
        return 1;
    }
    if (fchmod(fd, 0700) != 0) {
        close(fd);
        return 1;
    }
    close(fd);

    unsigned char raw[16];
    if (fill_random(raw, sizeof(raw)) != 0)
        return 1;

    static const char hex[] = "0123456789abcdef";
    char out[33];
    for (size_t i = 0; i < sizeof(raw); i++) {
        out[i * 2] = hex[raw[i] >> 4];
        out[i * 2 + 1] = hex[raw[i] & 0x0f];
    }
    out[32] = '\n';

    return write_all(STDOUT_FILENO, out, sizeof(out)) == 0 ? 0 : 1;
}
