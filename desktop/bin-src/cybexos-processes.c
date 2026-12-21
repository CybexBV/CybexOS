/* Bounded native /proc reader and start-time-verified signaller for the
 * Control Center's Top processes list (`Common/ProcessList.qml`).
 *
 * Matches `desktop/quickshell/scripts/processes` CLI, output format, and exit
 * codes verbatim:
 *   cybexos-processes list
 *       First line of /proc/stat, then one line per non-kthreadd process:
 *       `<own> <stat_line>` where `<own>` is `1` when owned by caller's euid,
 *       `0` otherwise. Exits 0 on success, 1 on read/write error.
 *   cybexos-processes signal PID START TERM|KILL
 *       Signals PID only while field 22 of `/proc/PID/stat` still equals START
 *       verbatim (PID-reuse guard). Exits 0 when signalled, 3 when gone or
 *       start-time mismatches, 2 on invalid arguments, 1 when kill() fails.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#define OUT_BUF_SIZE 65536
#define STAT_BUF_SIZE 4096

struct out_writer {
    char buf[OUT_BUF_SIZE];
    size_t len;
};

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

static int out_flush(struct out_writer *w) {
    if (w->len == 0)
        return 0;
    if (write_all(STDOUT_FILENO, w->buf, w->len) != 0)
        return -1;
    w->len = 0;
    return 0;
}

static int out_append(struct out_writer *w, const char *data, size_t n) {
    if (n == 0)
        return 0;
    if (w->len + n > OUT_BUF_SIZE) {
        if (out_flush(w) != 0)
            return -1;
        if (n >= OUT_BUF_SIZE)
            return write_all(STDOUT_FILENO, data, n);
    }
    memcpy(w->buf + w->len, data, n);
    w->len += n;
    return 0;
}

/* Read first line from an open procfs fd (up to cap bytes, stopping at first
 * newline or EOF). Returns line length excluding '\n', or -1 on error / empty.
 */
static ssize_t read_first_line(int fd, char *buf, size_t cap) {
    size_t got = 0;
    while (got < cap) {
        ssize_t n = read(fd, buf + got, cap - got);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            return -1;
        }
        if (n == 0)
            break;
        const char *nl = memchr(buf + got, '\n', (size_t)n);
        if (nl != NULL)
            return (ssize_t)(nl - buf);
        got += (size_t)n;
    }
    return got > 0 ? (ssize_t)got : -1;
}

static int is_positive_digits(const char *s) {
    if (!s || s[0] < '1' || s[0] > '9')
        return 0;
    for (const char *p = s + 1; *p != '\0'; p++) {
        if (*p < '0' || *p > '9')
            return 0;
    }
    return 1;
}

static int is_all_digits(const char *s) {
    if (!s || *s == '\0')
        return 0;
    for (const char *p = s; *p != '\0'; p++) {
        if (*p < '0' || *p > '9')
            return 0;
    }
    return 1;
}

static int is_kthreadd_child(const char *line, size_t len) {
    const char *rparen = memrchr(line, ')', len);
    if (!rparen)
        return 0;
    size_t rem = (size_t)((line + len) - rparen);
    /* Matches `") <state> 2 "` (bash `[[ ${line##*) } == ?' 2 '* ]]`). */
    return rem >= 6
        && rparen[1] == ' '
        && rparen[2] != ' '
        && rparen[3] == ' '
        && rparen[4] == '2'
        && rparen[5] == ' ';
}

static int cmd_list(void) {
    static struct out_writer writer;
    writer.len = 0;

    int stat_fd = open("/proc/stat", O_RDONLY | O_CLOEXEC);
    if (stat_fd < 0)
        return 1;
    char stat_line[STAT_BUF_SIZE];
    ssize_t first_len = read_first_line(stat_fd, stat_line, sizeof(stat_line));
    close(stat_fd);
    if (first_len <= 0)
        return 1;

    if (out_append(&writer, stat_line, (size_t)first_len) != 0
            || out_append(&writer, "\n", 1) != 0)
        return 1;

    DIR *proc_dir = opendir("/proc");
    if (!proc_dir)
        return 1;
    int proc_fd = dirfd(proc_dir);
    if (proc_fd < 0) {
        closedir(proc_dir);
        return 1;
    }

    uid_t my_euid = geteuid();
    struct dirent *ent;
    while ((ent = readdir(proc_dir)) != NULL) {
        if (ent->d_type != DT_DIR && ent->d_type != DT_UNKNOWN)
            continue;
        const char *name = ent->d_name;
        if (!is_positive_digits(name))
            continue;
        /* Skip kthreadd (pid 2). */
        if (name[0] == '2' && name[1] == '\0')
            continue;

        int pid_fd = openat(proc_fd, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
        if (pid_fd < 0)
            continue;

        int sfd = openat(pid_fd, "stat", O_RDONLY | O_CLOEXEC);
        if (sfd < 0) {
            close(pid_fd);
            continue;
        }
        ssize_t slen = read_first_line(sfd, stat_line, sizeof(stat_line));
        close(sfd);
        if (slen <= 0) {
            close(pid_fd);
            continue;
        }
        if (is_kthreadd_child(stat_line, (size_t)slen)) {
            close(pid_fd);
            continue;
        }

        struct stat st;
        int ok_stat = (fstat(pid_fd, &st) == 0);
        close(pid_fd);
        if (!ok_stat)
            continue;

        char prefix[2];
        prefix[0] = (st.st_uid == my_euid) ? '1' : '0';
        prefix[1] = ' ';
        if (out_append(&writer, prefix, 2) != 0
                || out_append(&writer, stat_line, (size_t)slen) != 0
                || out_append(&writer, "\n", 1) != 0) {
            closedir(proc_dir);
            return 1;
        }
    }

    closedir(proc_dir);
    return out_flush(&writer) == 0 ? 0 : 1;
}

static int cmd_signal(const char *pid_str, const char *start_str, const char *sig_name) {
    if (!is_positive_digits(pid_str) || !is_all_digits(start_str))
        return 2;

    int sig;
    if (strcmp(sig_name, "TERM") == 0)
        sig = SIGTERM;
    else if (strcmp(sig_name, "KILL") == 0)
        sig = SIGKILL;
    else
        return 2;

    /* Guard against pid_t overflow (never pass <= 0 to kill()). */
    uint64_t pid_u64 = 0;
    for (const char *p = pid_str; *p != '\0'; p++) {
        uint64_t d = (uint64_t)(*p - '0');
        if (pid_u64 > ((uint64_t)INT_MAX - d) / 10ULL)
            return 3;
        pid_u64 = pid_u64 * 10ULL + d;
    }
    if (pid_u64 == 0 || pid_u64 > (uint64_t)INT_MAX)
        return 3;
    pid_t pid = (pid_t)pid_u64;

    char path[64];
    int pn = snprintf(path, sizeof(path), "/proc/%d/stat", (int)pid);
    if (pn <= 0 || (size_t)pn >= sizeof(path))
        return 3;

    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return 3;
    char stat_line[STAT_BUF_SIZE];
    ssize_t slen = read_first_line(fd, stat_line, sizeof(stat_line));
    close(fd);
    if (slen <= 0)
        return 3;

    const char *rparen = memrchr(stat_line, ')', (size_t)slen);
    if (!rparen || rparen + 2 > stat_line + slen || rparen[1] != ' ')
        return 3;

    const char *p = rparen + 2;
    const char *end = stat_line + slen;
    size_t start_len = strlen(start_str);

    for (int field = 0; field <= 19; field++) {
        while (p < end && (*p == ' ' || *p == '\t'))
            p++;
        if (p >= end)
            return 3;
        const char *tok = p;
        while (p < end && *p != ' ' && *p != '\t')
            p++;
        if (field == 19) {
            size_t tlen = (size_t)(p - tok);
            if (tlen != start_len || memcmp(tok, start_str, start_len) != 0)
                return 3;
        }
    }

    if (kill(pid, sig) != 0) {
        if (errno == ESRCH)
            return 3;
        fprintf(stderr, "kill: %s\n", strerror(errno));
        return 1;
    }
    return 0;
}

static void print_usage(const char *argv0) {
    const char *prog = argv0 ? strrchr(argv0, '/') : NULL;
    prog = prog ? prog + 1 : (argv0 ? argv0 : "cybexos-processes");
    fprintf(stderr, "usage: %s list | signal PID START TERM|KILL\n", prog);
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "list") == 0)
        return cmd_list();
    if (argc == 5 && strcmp(argv[1], "signal") == 0)
        return cmd_signal(argv[2], argv[3], argv[4]);
    print_usage(argc > 0 ? argv[0] : NULL);
    return 2;
}
