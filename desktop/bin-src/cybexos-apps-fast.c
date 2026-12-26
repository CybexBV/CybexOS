/* Fast-path cache reader for `cybexos-apps` hot subcommands:
 *   - `status` (when `!has_pending`)
 *   - `effective-defaults`
 *   - `terminal` and `terminal -- [command ...]`
 *   - `browser [url]` and `browser --private`
 *   - `files [path]`
 *   - `password`
 *   - `webapp <url>` (validated http/https URL, Chromium-class browser prefix)
 *
 * Python (`cybexos-apps`) remains the single source of truth for `.desktop`
 * discovery, parsing, role precedence, validation, and policy. It writes a flat
 * companion cache (`apps-fast-v1`, format `CYBEXOS_APPS_FAST_V4`) alongside
 * `apps-cache-v2.json` recording the exact environment variables, config/dir
 * stat signatures, and each resolved role's `.desktop` file path (`STAT`).
 *
 * This wrapper verifies ownership, restrictive permissions (`(mode & 0022) == 0`),
 * and every recorded signature against live OS state. On a 100% match it writes
 * the cached JSON, directly execs the terminal, or spawns GUI apps detached
 * (`fork` + `setsid` + `/dev/null` stdio, matching Python's `detached()`). On
 * any mismatch, corruption, non-simple entry, or exec failure it transparently
 * execs the Python implementation so warnings and desktop notifications work.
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
#include <sys/wait.h>
#include <unistd.h>

#ifndef CYBEXOS_APPS_PY
#error "CYBEXOS_APPS_PY must be defined at compile time"
#endif

#define MAX_CACHE_BYTES (512 * 1024)
#define MAX_ROLE_ARGS 64
#define MAX_WEBAPP_URL 2048

struct argv_slot {
    int seen;
    size_t argc;
    /* +1 for appended `--app=<url>` on webapp, +1 for trailing NULL. */
    char *argv[MAX_ROLE_ARGS + 2];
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

static int parse_u64(const char *s, size_t len, uint64_t *out) {
    if (len == 0 || len > 20)
        return -1;
    uint64_t v = 0;
    for (size_t i = 0; i < len; i++) {
        if (s[i] < '0' || s[i] > '9')
            return -1;
        uint64_t d = (uint64_t)(s[i] - '0');
        if (v > (UINT64_MAX - d) / 10)
            return -1;
        v = v * 10 + d;
    }
    *out = v;
    return 0;
}

static int parse_i64(const char *s, size_t len, int64_t *out) {
    if (len == 0 || len > 21)
        return -1;
    int neg = 0;
    size_t i = 0;
    if (s[0] == '-') {
        neg = 1;
        i = 1;
        if (len == 1)
            return -1;
    }
    uint64_t u = 0;
    if (parse_u64(s + i, len - i, &u) != 0)
        return -1;
    if (neg) {
        if (u > (uint64_t)INT64_MAX + 1ULL)
            return -1;
        *out = (u == (uint64_t)INT64_MAX + 1ULL) ? INT64_MIN : -(int64_t)u;
    } else {
        if (u > (uint64_t)INT64_MAX)
            return -1;
        *out = (int64_t)u;
    }
    return 0;
}

static int check_desktop_count(const char *dir_path, uint64_t expected) {
    DIR *dir = opendir(dir_path);
    if (!dir)
        return -1;
    uint64_t count = 0;
    struct dirent *ent;
    while ((ent = readdir(dir)) != NULL) {
        size_t n = strlen(ent->d_name);
        if (n >= 8 && memcmp(ent->d_name + n - 8, ".desktop", 8) == 0)
            count++;
    }
    closedir(dir);
    return count == expected ? 0 : -1;
}

static int parse_argv_slot(const char **pp, const char *end, uint64_t count, struct argv_slot *slot) {
    if (slot->seen || count > MAX_ROLE_ARGS)
        return -1;
    slot->seen = 1;
    const char *p = *pp;
    for (size_t i = 0; i < (size_t)count; i++) {
        const char *anl = memchr(p, '\n', (size_t)(end - p));
        if (!anl || (size_t)(anl - p) < 5 || memcmp(p, "ARG\t", 4) != 0)
            return -1;
        uint64_t alen = 0;
        if (parse_u64(p + 4, (size_t)(anl - (p + 4)), &alen) != 0)
            return -1;
        p = anl + 1;
        if (alen > MAX_CACHE_BYTES || alen >= (uint64_t)(end - p) || p[alen] != '\n')
            return -1;
        if (memchr(p, '\0', (size_t)alen) != NULL)
            return -1;
        char *arg = malloc((size_t)alen + 1);
        if (!arg)
            return -1;
        memcpy(arg, p, (size_t)alen);
        arg[alen] = '\0';
        slot->argv[i] = arg;
        slot->argc = i + 1;
        p += alen + 1;
    }
    slot->argv[slot->argc] = NULL;
    *pp = p;
    return 0;
}

static void free_argv_slot(struct argv_slot *slot) {
    for (size_t i = 0; i < slot->argc; i++)
        free(slot->argv[i]);
    slot->argc = 0;
}

/* Replicate Python's detached() + GIO/Popen launch semantics: child runs in
 * its own session with stdio on /dev/null while the parent exits 0 as soon as
 * execvp() succeeds (EOF on CLOEXEC error pipe). If execvp() fails, reap the
 * child and return so main() falls back to Python (preserving notify()).
 */
static void launch_detached(char **argv, int wait_for_gio) {
    int err_fd[2];
    if (pipe2(err_fd, O_CLOEXEC) != 0)
        return;

    pid_t pid = fork();
    if (pid < 0) {
        close(err_fd[0]);
        close(err_fd[1]);
        return;
    }

    if (pid == 0) {
        close(err_fd[0]);
        if (err_fd[1] <= STDERR_FILENO) {
            int moved = fcntl(err_fd[1], F_DUPFD_CLOEXEC, 3);
            if (moved < 0) {
                char e = 'E';
                ssize_t w = write(err_fd[1], &e, 1);
                (void)w;
                _exit(127);
            }
            close(err_fd[1]);
            err_fd[1] = moved;
        }
        (void)setsid();
        int devnull = open("/dev/null", O_RDWR);
        if (devnull < 0
                || dup2(devnull, STDIN_FILENO) < 0
                || dup2(devnull, STDOUT_FILENO) < 0
                || dup2(devnull, STDERR_FILENO) < 0) {
            char e = 'E';
            ssize_t w = write(err_fd[1], &e, 1);
            (void)w;
            _exit(127);
        }
        if (devnull > STDERR_FILENO)
            close(devnull);

        /* Match GIO / Python Popen child hygiene: restore default SIGPIPE,
         * clear any inherited signal mask, and ensure inherited FDs >= 3 are
         * close-on-exec (preserving err_fd[1] until execvp() succeeds).
         */
        struct sigaction sa_dfl;
        memset(&sa_dfl, 0, sizeof(sa_dfl));
        sa_dfl.sa_handler = SIG_DFL;
        (void)sigaction(SIGPIPE, &sa_dfl, NULL);
        sigset_t empty_mask;
        sigemptyset(&empty_mask);
        (void)sigprocmask(SIG_SETMASK, &empty_mask, NULL);

#ifdef CLOSE_RANGE_CLOEXEC
        if (close_range(3, ~0U, CLOSE_RANGE_CLOEXEC) != 0)
#endif
        {
            DIR *fds = opendir("/proc/self/fd");
            if (fds) {
                int dir_fd = dirfd(fds);
                struct dirent *de;
                while ((de = readdir(fds)) != NULL) {
                    if (de->d_name[0] < '0' || de->d_name[0] > '9')
                        continue;
                    char *end = NULL;
                    long fd_num = strtol(de->d_name, &end, 10);
                    if (!end || *end != '\0' || fd_num < 3 || fd_num > INT_MAX)
                        continue;
                    int fdi = (int)fd_num;
                    if (fdi == dir_fd || fdi == err_fd[1])
                        continue;
                    int fl = fcntl(fdi, F_GETFD);
                    if (fl >= 0)
                        (void)fcntl(fdi, F_SETFD, fl | FD_CLOEXEC);
                }
                closedir(fds);
            }
        }

        execvp(argv[0], argv);
        char e = 'E';
        ssize_t w = write(err_fd[1], &e, 1);
        (void)w;
        close(err_fd[1]);
        _exit(127);
    }

    close(err_fd[1]);
    char b = 0;
    ssize_t n;
    do {
        n = read(err_fd[0], &b, 1);
    } while (n < 0 && errno == EINTR);
    close(err_fd[0]);

    if (n == 0 && !wait_for_gio)
        _exit(0);

    /* gio launch exits once it has handed off the request. A failed
     * handoff still needs Python's normal error handling and notification. */
    int status;
    pid_t waited;
    do {
        waited = waitpid(pid, &status, 0);
    } while (waited < 0 && errno == EINTR);
    if (n == 0 && waited == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0)
        _exit(0);
}

static int is_valid_webapp_url(const char *url) {
    if (!url)
        return 0;
    size_t len = strlen(url);
    if (len == 0 || len > MAX_WEBAPP_URL)
        return 0;
    int ok_scheme = (len > 7 && memcmp(url, "http://", 7) == 0)
                 || (len > 8 && memcmp(url, "https://", 8) == 0);
    if (!ok_scheme)
        return 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)url[i];
        /* Reject control chars, ASCII space, DEL, and non-ASCII bytes (let Python handle Unicode). */
        if (c <= 0x20 || c >= 0x7f)
            return 0;
    }
    return 1;
}

enum action_kind {
    ACT_NONE = 0,
    ACT_STATUS,
    ACT_DEFAULTS,
    ACT_TERMINAL,
    ACT_TERMINAL_COMMAND,
    ACT_OPEN_URL,
    ACT_OPEN_FOLDER,
    ACT_BROWSER,
    ACT_BROWSER_PRIVATE,
    ACT_FILES,
    ACT_PASSWORD,
    ACT_WEBAPP
};

static enum action_kind classify_args(int argc, char **argv) {
    if (argc > 3 && strcmp(argv[1], "terminal") == 0 && strcmp(argv[2], "--") == 0)
        return ACT_TERMINAL_COMMAND;
    if (argc == 2) {
        if (strcmp(argv[1], "status") == 0)
            return ACT_STATUS;
        if (strcmp(argv[1], "effective-defaults") == 0)
            return ACT_DEFAULTS;
        if (strcmp(argv[1], "terminal") == 0)
            return ACT_TERMINAL;
        if (strcmp(argv[1], "browser") == 0)
            return ACT_BROWSER;
        if (strcmp(argv[1], "files") == 0)
            return ACT_FILES;
        if (strcmp(argv[1], "password") == 0)
            return ACT_PASSWORD;
        return ACT_NONE;
    }
    if (argc == 3) {
        if (strcmp(argv[1], "terminal") == 0 && strcmp(argv[2], "--") == 0)
            return ACT_TERMINAL;
        if (strcmp(argv[1], "browser") == 0 && strcmp(argv[2], "--private") == 0)
            return ACT_BROWSER_PRIVATE;
        if (strcmp(argv[1], "files") == 0 && argv[2][0] == '/')
            return ACT_OPEN_FOLDER;
        if (strcmp(argv[1], "browser") == 0 && is_valid_webapp_url(argv[2]))
            return ACT_OPEN_URL;
        if (strcmp(argv[1], "webapp") == 0 && is_valid_webapp_url(argv[2]))
            return ACT_WEBAPP;
    }
    return ACT_NONE;
}

static void try_fast_path(enum action_kind act, int argc, char **argv) {
    char cache_path[PATH_MAX];
    const char *xdg_cache = getenv("XDG_CACHE_HOME");
    int written;
    if (xdg_cache && xdg_cache[0] != '\0') {
        written = snprintf(cache_path, sizeof(cache_path), "%s/cybexos/apps-fast-v1", xdg_cache);
    } else {
        const char *home = getenv("HOME");
        if (!home || home[0] == '\0')
            return;
        written = snprintf(cache_path, sizeof(cache_path), "%s/.cache/cybexos/apps-fast-v1", home);
    }
    if (written <= 0 || (size_t)written >= sizeof(cache_path))
        return;

    int fd = open(cache_path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0)
        return;

    struct stat cst;
    if (fstat(fd, &cst) != 0 || !S_ISREG(cst.st_mode) || cst.st_uid != getuid()
            || (cst.st_mode & 0022) != 0
            || cst.st_size <= 0 || cst.st_size > MAX_CACHE_BYTES) {
        close(fd);
        return;
    }

    size_t total = (size_t)cst.st_size;
    char *buf = malloc(total + 1);
    if (!buf) {
        close(fd);
        return;
    }

    size_t got = 0;
    while (got < total) {
        ssize_t n = read(fd, buf + got, total - got);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            free(buf);
            close(fd);
            return;
        }
        if (n == 0)
            break;
        got += (size_t)n;
    }
    close(fd);
    if (got != total) {
        free(buf);
        return;
    }
    buf[total] = '\0';

    const char *p = buf;
    const char *end = buf + total;
    const char *nl = memchr(p, '\n', (size_t)(end - p));
    if (!nl || (size_t)(nl - p) != 20 || memcmp(p, "CYBEXOS_APPS_FAST_V4", 20) != 0) {
        free(buf);
        return;
    }
    p = nl + 1;

    int has_pending = 1;
    int saw_end_meta = 0;
    const char *status_ptr = NULL;
    size_t status_len = 0;
    const char *defaults_ptr = NULL;
    size_t defaults_len = 0;
    struct argv_slot term_command = {0};
    struct argv_slot browser_entry = {0};
    struct argv_slot files_entry = {0};
    struct argv_slot term_slot;
    struct argv_slot browser_slot;
    struct argv_slot browser_priv_slot;
    struct argv_slot files_slot;
    struct argv_slot password_slot;
    struct argv_slot webapp_slot;
    memset(&term_slot, 0, sizeof(term_slot));
    memset(&browser_slot, 0, sizeof(browser_slot));
    memset(&browser_priv_slot, 0, sizeof(browser_priv_slot));
    memset(&files_slot, 0, sizeof(files_slot));
    memset(&password_slot, 0, sizeof(password_slot));
    memset(&webapp_slot, 0, sizeof(webapp_slot));

    while (p < end) {
        nl = memchr(p, '\n', (size_t)(end - p));
        if (!nl)
            goto fail;
        size_t lsize = (size_t)(nl - p);
        const char *line = p;
        p = nl + 1;

        if (!saw_end_meta && lsize == 8 && memcmp(line, "END_META", 8) == 0) {
            saw_end_meta = 1;
            continue;
        }

        if (!saw_end_meta) {
            const char *t1 = memchr(line, '\t', lsize);
            if (!t1)
                goto fail;
            size_t klen = (size_t)(t1 - line);
            const char *rest = t1 + 1;
            size_t rlen = lsize - klen - 1;

            if (klen == 3 && memcmp(line, "ENV", 3) == 0) {
                const char *t2 = memchr(rest, '\t', rlen);
                if (!t2)
                    goto fail;
                size_t nlen = (size_t)(t2 - rest);
                if (nlen == 0 || nlen >= 64)
                    goto fail;
                char name[64];
                memcpy(name, rest, nlen);
                name[nlen] = '\0';
                const char *val = t2 + 1;
                size_t vlen = rlen - nlen - 1;
                const char *actual = getenv(name);
                if (!actual)
                    actual = "";
                if (strlen(actual) != vlen || memcmp(actual, val, vlen) != 0)
                    goto fail;
            } else if (klen == 4 && memcmp(line, "MISS", 4) == 0) {
                if (rlen == 0 || rlen >= PATH_MAX)
                    goto fail;
                char path[PATH_MAX];
                memcpy(path, rest, rlen);
                path[rlen] = '\0';
                struct stat st;
                if (stat(path, &st) == 0)
                    goto fail;
            } else if (klen == 4 && memcmp(line, "STAT", 4) == 0) {
                const char *t2 = memchr(rest, '\t', rlen);
                if (!t2)
                    goto fail;
                const char *t3 = memchr(t2 + 1, '\t', (size_t)((line + lsize) - (t2 + 1)));
                if (!t3)
                    goto fail;
                const char *t4 = memchr(t3 + 1, '\t', (size_t)((line + lsize) - (t3 + 1)));
                if (!t4)
                    goto fail;
                const char *t5 = memchr(t4 + 1, '\t', (size_t)((line + lsize) - (t4 + 1)));
                if (!t5)
                    goto fail;
                uint64_t ino = 0;
                int64_t sec = 0, nsec = 0, sz = 0;
                if (parse_u64(rest, (size_t)(t2 - rest), &ino) != 0
                        || parse_i64(t2 + 1, (size_t)(t3 - (t2 + 1)), &sec) != 0
                        || parse_i64(t3 + 1, (size_t)(t4 - (t3 + 1)), &nsec) != 0
                        || parse_i64(t4 + 1, (size_t)(t5 - (t4 + 1)), &sz) != 0)
                    goto fail;
                size_t plen = (size_t)((line + lsize) - (t5 + 1));
                if (plen == 0 || plen >= PATH_MAX)
                    goto fail;
                char path[PATH_MAX];
                memcpy(path, t5 + 1, plen);
                path[plen] = '\0';
                struct stat st;
                if (stat(path, &st) != 0)
                    goto fail;
                if ((uint64_t)st.st_ino != ino
                        || (int64_t)st.st_mtim.tv_sec != sec
                        || (int64_t)st.st_mtim.tv_nsec != nsec
                        || (int64_t)st.st_size != sz)
                    goto fail;
            } else if (klen == 4 && memcmp(line, "REAL", 4) == 0) {
                const char *t2 = memchr(rest, '\t', rlen);
                if (!t2)
                    goto fail;
                size_t elen = (size_t)(t2 - rest);
                size_t plen = rlen - elen - 1;
                if (plen == 0 || plen >= PATH_MAX)
                    goto fail;
                char path[PATH_MAX], resolved[PATH_MAX];
                memcpy(path, t2 + 1, plen);
                path[plen] = '\0';
                if (!realpath(path, resolved))
                    goto fail;
                if (strlen(resolved) != elen || memcmp(resolved, rest, elen) != 0)
                    goto fail;
            } else if (klen == 6 && memcmp(line, "DCOUNT", 6) == 0) {
                const char *t2 = memchr(rest, '\t', rlen);
                if (!t2)
                    goto fail;
                uint64_t expected = 0;
                if (parse_u64(rest, (size_t)(t2 - rest), &expected) != 0)
                    goto fail;
                size_t plen = rlen - (size_t)(t2 - rest) - 1;
                if (plen == 0 || plen >= PATH_MAX)
                    goto fail;
                char path[PATH_MAX];
                memcpy(path, t2 + 1, plen);
                path[plen] = '\0';
                if (check_desktop_count(path, expected) != 0)
                    goto fail;
            } else if (klen == 11 && memcmp(line, "HAS_PENDING", 11) == 0) {
                if (rlen != 1 || (rest[0] != '0' && rest[0] != '1'))
                    goto fail;
                has_pending = rest[0] - '0';
            } else {
                goto fail;
            }
        } else {
            const char *t1 = memchr(line, '\t', lsize);
            if (!t1)
                goto fail;
            size_t klen = (size_t)(t1 - line);
            uint64_t nbytes = 0;
            if (parse_u64(t1 + 1, lsize - klen - 1, &nbytes) != 0)
                goto fail;

            if (klen == 6 && memcmp(line, "STATUS", 6) == 0) {
                if (status_ptr != NULL || nbytes > (uint64_t)(end - p))
                    goto fail;
                status_ptr = p;
                status_len = (size_t)nbytes;
                p += nbytes;
            } else if (klen == 8 && memcmp(line, "DEFAULTS", 8) == 0) {
                if (defaults_ptr != NULL || nbytes > (uint64_t)(end - p))
                    goto fail;
                defaults_ptr = p;
                defaults_len = (size_t)nbytes;
                p += nbytes;
            } else if (klen == 9 && memcmp(line, "TERM_ARGC", 9) == 0) {
                if (parse_argv_slot(&p, end, nbytes, &term_slot) != 0)
                    goto fail;
            } else if (klen == 12 && memcmp(line, "TERM_COMMAND", 12) == 0) {
                if (parse_argv_slot(&p, end, nbytes, &term_command) != 0)
                    goto fail;
            } else if (klen == 13 && memcmp(line, "BROWSER_ENTRY", 13) == 0) {
                if (parse_argv_slot(&p, end, nbytes, &browser_entry) != 0)
                    goto fail;
            } else if (klen == 11 && memcmp(line, "FILES_ENTRY", 11) == 0) {
                if (parse_argv_slot(&p, end, nbytes, &files_entry) != 0)
                    goto fail;
            } else if (klen == 12 && memcmp(line, "BROWSER_ARGC", 12) == 0) {
                if (parse_argv_slot(&p, end, nbytes, &browser_slot) != 0)
                    goto fail;
            } else if (klen == 17 && memcmp(line, "BROWSER_PRIV_ARGC", 17) == 0) {
                if (parse_argv_slot(&p, end, nbytes, &browser_priv_slot) != 0)
                    goto fail;
            } else if (klen == 10 && memcmp(line, "FILES_ARGC", 10) == 0) {
                if (parse_argv_slot(&p, end, nbytes, &files_slot) != 0)
                    goto fail;
            } else if (klen == 13 && memcmp(line, "PASSWORD_ARGC", 13) == 0) {
                if (parse_argv_slot(&p, end, nbytes, &password_slot) != 0)
                    goto fail;
            } else if (klen == 18 && memcmp(line, "WEBAPP_PREFIX_ARGC", 18) == 0) {
                if (parse_argv_slot(&p, end, nbytes, &webapp_slot) != 0)
                    goto fail;
            } else {
                goto fail;
            }
        }
    }

    if (!saw_end_meta)
        goto fail;

    if (act == ACT_STATUS && !has_pending && status_ptr && status_len > 0) {
        if (write_all(STDOUT_FILENO, status_ptr, status_len) == 0)
            _exit(0);
    } else if (act == ACT_DEFAULTS && defaults_ptr && defaults_len > 0) {
        if (write_all(STDOUT_FILENO, defaults_ptr, defaults_len) == 0)
            _exit(0);
    } else if (act == ACT_TERMINAL && term_slot.argc > 0 && term_slot.argv[0][0] != '\0') {
        execvp(term_slot.argv[0], term_slot.argv);
    } else if (act == ACT_TERMINAL_COMMAND && term_command.argc && term_command.argv[0][0]) {
        /* Keep the child's arguments verbatim, including empty strings. */
        size_t tail = (size_t)argc - 3;
        char **command = calloc(term_command.argc + tail + 1, sizeof(*command));
        if (command) {
            memcpy(command, term_command.argv, term_command.argc * sizeof(*command));
            memcpy(command + term_command.argc, argv + 3, tail * sizeof(*command));
            execvp(command[0], command);
            free(command);
        }
    } else if (act == ACT_OPEN_URL || act == ACT_OPEN_FOLDER) {
        /* Use the exact validated entry. GIO knows where to substitute
         * %U/%F and how to encode paths, including spaces and Unicode. */
        struct argv_slot *entry = act == ACT_OPEN_URL ? &browser_entry : &files_entry;
        if (entry->argc == 1 && entry->argv[0][0] == '/') {
            char *cmd[] = {"gio", "launch", entry->argv[0], argv[2], NULL};
            launch_detached(cmd, 1);
        }
    } else if (act == ACT_BROWSER && browser_slot.argc > 0 && browser_slot.argv[0][0] != '\0') {
        launch_detached(browser_slot.argv, 0);
    } else if (act == ACT_BROWSER_PRIVATE && browser_priv_slot.argc > 0
            && browser_priv_slot.argv[0][0] != '\0') {
        launch_detached(browser_priv_slot.argv, 0);
    } else if (act == ACT_FILES && files_slot.argc > 0 && files_slot.argv[0][0] != '\0') {
        launch_detached(files_slot.argv, 0);
    } else if (act == ACT_PASSWORD && password_slot.argc > 0
            && password_slot.argv[0][0] != '\0') {
        launch_detached(password_slot.argv, 0);
    } else if (act == ACT_WEBAPP && webapp_slot.argc > 0
            && webapp_slot.argv[0][0] != '\0') {
        const char *webapp_url = argv[2];
        size_t ulen = strlen(webapp_url);
        char *app_arg = malloc(6 + ulen + 1);
        if (app_arg) {
            memcpy(app_arg, "--app=", 6);
            memcpy(app_arg + 6, webapp_url, ulen + 1);
            webapp_slot.argv[webapp_slot.argc] = app_arg;
            webapp_slot.argv[webapp_slot.argc + 1] = NULL;
            launch_detached(webapp_slot.argv, 0);
            free(app_arg);
        }
    }

fail:
    free_argv_slot(&term_command);
    free_argv_slot(&browser_entry);
    free_argv_slot(&files_entry);
    free_argv_slot(&term_slot);
    free_argv_slot(&browser_slot);
    free_argv_slot(&browser_priv_slot);
    free_argv_slot(&files_slot);
    free_argv_slot(&password_slot);
    free_argv_slot(&webapp_slot);
    free(buf);
}

int main(int argc, char **argv) {
    enum action_kind act = classify_args(argc, argv);
    if (act != ACT_NONE)
        try_fast_path(act, argc, argv);
    execv(CYBEXOS_APPS_PY, argv);
    perror("cybexos-apps");
    return 127;
}
