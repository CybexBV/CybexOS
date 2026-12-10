/* Fast-path cache reader for `cybexos-apps status`, `effective-defaults`, and
 * bare `terminal [--]`.
 *
 * Python (`cybexos-apps`) remains the single source of truth for `.desktop`
 * discovery, role precedence, validation, and policy. It writes a flat
 * companion cache (`apps-fast-v1`) alongside `apps-cache-v2.json` recording the
 * exact environment variables and file/directory stat signatures it observed.
 *
 * This wrapper verifies every recorded signature against live OS state. On a
 * 100% match it writes the cached JSON or execs the cached terminal directly
 * without starting Python; on any mismatch, corruption, pending choice, or
 * other subcommand it transparently execs the Python implementation.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef CYBEXOS_APPS_PY
#error "CYBEXOS_APPS_PY must be defined at compile time"
#endif

#define MAX_CACHE_BYTES (512 * 1024)
#define MAX_TERM_ARGS 64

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

enum action_kind {
    ACT_NONE = 0,
    ACT_STATUS,
    ACT_DEFAULTS,
    ACT_TERMINAL
};

static enum action_kind classify_args(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "status") == 0)
        return ACT_STATUS;
    if (argc == 2 && strcmp(argv[1], "effective-defaults") == 0)
        return ACT_DEFAULTS;
    if (argc == 2 && strcmp(argv[1], "terminal") == 0)
        return ACT_TERMINAL;
    if (argc == 3 && strcmp(argv[1], "terminal") == 0 && strcmp(argv[2], "--") == 0)
        return ACT_TERMINAL;
    return ACT_NONE;
}

static void try_fast_path(enum action_kind act) {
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
    if (!nl || (size_t)(nl - p) != 20 || memcmp(p, "CYBEXOS_APPS_FAST_V1", 20) != 0) {
        free(buf);
        return;
    }
    p = nl + 1;

    int has_pending = 1;
    int has_term_choice = 1;
    int saw_end_meta = 0;
    int saw_term_argc = 0;
    const char *status_ptr = NULL;
    size_t status_len = 0;
    const char *defaults_ptr = NULL;
    size_t defaults_len = 0;
    char *term_argv[MAX_TERM_ARGS + 1];
    size_t term_argc = 0;
    memset(term_argv, 0, sizeof(term_argv));

    while (p < end) {
        nl = memchr(p, '\n', (size_t)(end - p));
        if (!nl)
            goto fail;
        size_t lsize = (size_t)(nl - p);
        const char *line = p;
        p = nl + 1;

        if (lsize == 8 && memcmp(line, "END_META", 8) == 0) {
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
            } else if (klen == 15 && memcmp(line, "HAS_TERM_CHOICE", 15) == 0) {
                if (rlen != 1 || (rest[0] != '0' && rest[0] != '1'))
                    goto fail;
                has_term_choice = rest[0] - '0';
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
                if (nbytes > (uint64_t)(end - p))
                    goto fail;
                status_ptr = p;
                status_len = (size_t)nbytes;
                p += nbytes;
            } else if (klen == 8 && memcmp(line, "DEFAULTS", 8) == 0) {
                if (nbytes > (uint64_t)(end - p))
                    goto fail;
                defaults_ptr = p;
                defaults_len = (size_t)nbytes;
                p += nbytes;
            } else if (klen == 9 && memcmp(line, "TERM_ARGC", 9) == 0) {
                if (saw_term_argc || nbytes > MAX_TERM_ARGS)
                    goto fail;
                saw_term_argc = 1;
                term_argc = (size_t)nbytes;
                for (size_t i = 0; i < term_argc; i++) {
                    const char *anl = memchr(p, '\n', (size_t)(end - p));
                    if (!anl || (size_t)(anl - p) < 5 || memcmp(p, "ARG\t", 4) != 0)
                        goto fail;
                    uint64_t alen = 0;
                    if (parse_u64(p + 4, (size_t)(anl - (p + 4)), &alen) != 0)
                        goto fail;
                    p = anl + 1;
                    if (alen > MAX_CACHE_BYTES || alen >= (uint64_t)(end - p) || p[alen] != '\n')
                        goto fail;
                    char *arg = malloc((size_t)alen + 1);
                    if (!arg)
                        goto fail;
                    memcpy(arg, p, (size_t)alen);
                    arg[alen] = '\0';
                    term_argv[i] = arg;
                    p += alen + 1;
                }
                term_argv[term_argc] = NULL;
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
    } else if (act == ACT_TERMINAL && !has_term_choice && term_argc > 0 && term_argv[0][0] != '\0') {
        execvp(term_argv[0], term_argv);
    }

fail:
    for (size_t i = 0; i < term_argc; i++)
        free(term_argv[i]);
    free(buf);
}

int main(int argc, char **argv) {
    enum action_kind act = classify_args(argc, argv);
    if (act != ACT_NONE)
        try_fast_path(act);
    execv(CYBEXOS_APPS_PY, argv);
    perror("cybexos-apps");
    return 127;
}
