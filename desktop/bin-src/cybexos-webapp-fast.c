/* Fast-path launcher wrapper for `cybexos-webapp launch <id>`.
 *
 * Python (`cybexos-webapp`) remains the single source of truth for installing,
 * removing, listing, seeding, refreshing favicons, and reporting desktop
 * notifications on errors. On the hot `launch <id>` path when the app's
 * `.desktop` entry exists, `app.json` is safely owned/unwritable by others,
 * `"version"` is 1, `"id"` matches `<id>`, `"iconSource"` is `"favicon"`, and
 * `"url"` is a plain canonicalizable ASCII http(s) URL, this wrapper directly
 * execs `cybexos-apps webapp <url>` without starting CPython.
 *
 * On any non-launch subcommand, validation failure, JSON escape/ambiguity,
 * monogram/missing icon needing background refresh, or exec failure, it
 * transparently execs the authoritative Python script (`CYBEXOS_WEBAPP_PY`).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#ifndef CYBEXOS_WEBAPP_PY
#error "CYBEXOS_WEBAPP_PY must be defined at compile time"
#endif

#define MAX_APP_JSON_BYTES 65536
#define MAX_WEBAPP_ID 40
#define MAX_WEBAPP_URL 2048
#define MAX_TOP_KEYS 64
#define MAX_JSON_DEPTH 16

static int is_valid_id(const char *id) {
    if (!id)
        return 0;
    size_t len = strlen(id);
    if (len < 1 || len > MAX_WEBAPP_ID)
        return 0;
    unsigned char c0 = (unsigned char)id[0];
    if (!((c0 >= 'a' && c0 <= 'z') || (c0 >= '0' && c0 <= '9')))
        return 0;
    for (size_t i = 1; i < len; i++) {
        unsigned char c = (unsigned char)id[i];
        if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-'))
            return 0;
    }
    return 1;
}

static int is_valid_utf8(const unsigned char *s, size_t len) {
    size_t i = 0;
    while (i < len) {
        unsigned char c = s[i];
        if (c < 0x80) {
            i += 1;
        } else if (c >= 0xC2 && c <= 0xDF) {
            if (i + 1 >= len || (s[i + 1] & 0xC0) != 0x80)
                return 0;
            i += 2;
        } else if (c >= 0xE0 && c <= 0xEF) {
            unsigned char lo = (c == 0xE0) ? 0xA0 : 0x80;
            unsigned char hi = (c == 0xED) ? 0x9F : 0xBF;
            if (i + 2 >= len || s[i + 1] < lo || s[i + 1] > hi || (s[i + 2] & 0xC0) != 0x80)
                return 0;
            i += 3;
        } else if (c >= 0xF0 && c <= 0xF4) {
            unsigned char lo = (c == 0xF0) ? 0x90 : 0x80;
            unsigned char hi = (c == 0xF4) ? 0x8F : 0xBF;
            if (i + 3 >= len || s[i + 1] < lo || s[i + 1] > hi
                    || (s[i + 2] & 0xC0) != 0x80 || (s[i + 3] & 0xC0) != 0x80)
                return 0;
            i += 4;
        } else {
            return 0;
        }
    }
    return 1;
}

static void skip_ws(const char **pp, const char *end) {
    const char *p = *pp;
    while (p < end && (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n'))
        p++;
    *pp = p;
}

static int is_hex_digit(unsigned char c) {
    return (c >= '0' && c <= '9')
        || (c >= 'a' && c <= 'f')
        || (c >= 'A' && c <= 'F');
}

/* Parse a plain JSON string with NO backslash escape sequences and no control
 * characters. Returns 0 on success with start/len pointing inside the buffer.
 */
static int parse_plain_json_string(const char **pp, const char *end,
        const char **out_ptr, size_t *out_len) {
    const char *p = *pp;
    if (p >= end || *p != '"')
        return -1;
    p++;
    const char *start = p;
    while (p < end && *p != '"') {
        unsigned char c = (unsigned char)*p;
        if (c < 0x20 || c == '\\')
            return -1;
        p++;
    }
    if (p >= end || *p != '"')
        return -1;
    *out_ptr = start;
    *out_len = (size_t)(p - start);
    *pp = p + 1;
    return 0;
}

/* Skip any RFC 8259 JSON string (allows valid escapes in non-critical fields
 * such as display `name`).
 */
static int skip_json_string(const char **pp, const char *end) {
    const char *p = *pp;
    if (p >= end || *p != '"')
        return -1;
    p++;
    while (p < end && *p != '"') {
        unsigned char c = (unsigned char)*p;
        if (c < 0x20)
            return -1;
        if (c == '\\') {
            p++;
            if (p >= end)
                return -1;
            switch (*p) {
            case '"':
            case '\\':
            case '/':
            case 'b':
            case 'f':
            case 'n':
            case 'r':
            case 't':
                p++;
                break;
            case 'u':
                p++;
                if (end - p < 4)
                    return -1;
                for (int k = 0; k < 4; k++) {
                    if (!is_hex_digit((unsigned char)p[k]))
                        return -1;
                }
                p += 4;
                break;
            default:
                return -1;
            }
        } else {
            p++;
        }
    }
    if (p >= end || *p != '"')
        return -1;
    *pp = p + 1;
    return 0;
}

static int skip_json_number(const char **pp, const char *end) {
    const char *p = *pp;
    if (p < end && *p == '-')
        p++;
    if (p >= end)
        return -1;
    if (*p == '0') {
        p++;
    } else if (*p >= '1' && *p <= '9') {
        while (p < end && *p >= '0' && *p <= '9')
            p++;
    } else {
        return -1;
    }
    if (p < end && *p == '.') {
        p++;
        if (p >= end || *p < '0' || *p > '9')
            return -1;
        while (p < end && *p >= '0' && *p <= '9')
            p++;
    }
    if (p < end && (*p == 'e' || *p == 'E')) {
        p++;
        if (p < end && (*p == '+' || *p == '-'))
            p++;
        if (p >= end || *p < '0' || *p > '9')
            return -1;
        while (p < end && *p >= '0' && *p <= '9')
            p++;
    }
    *pp = p;
    return 0;
}

static int skip_json_value(const char **pp, const char *end, int depth) {
    if (depth > MAX_JSON_DEPTH)
        return -1;
    skip_ws(pp, end);
    const char *p = *pp;
    if (p >= end)
        return -1;
    if (*p == '"')
        return skip_json_string(pp, end);
    if (*p == '-' || (*p >= '0' && *p <= '9'))
        return skip_json_number(pp, end);
    if (*p == 't') {
        if (end - p < 4 || memcmp(p, "true", 4) != 0)
            return -1;
        *pp = p + 4;
        return 0;
    }
    if (*p == 'f') {
        if (end - p < 5 || memcmp(p, "false", 5) != 0)
            return -1;
        *pp = p + 5;
        return 0;
    }
    if (*p == 'n') {
        if (end - p < 4 || memcmp(p, "null", 4) != 0)
            return -1;
        *pp = p + 4;
        return 0;
    }
    if (*p == '[') {
        p++;
        *pp = p;
        skip_ws(pp, end);
        if (*pp < end && **pp == ']') {
            (*pp)++;
            return 0;
        }
        for (;;) {
            if (skip_json_value(pp, end, depth + 1) != 0)
                return -1;
            skip_ws(pp, end);
            if (*pp >= end)
                return -1;
            if (**pp == ']') {
                (*pp)++;
                return 0;
            }
            if (**pp != ',')
                return -1;
            (*pp)++;
        }
    }
    if (*p == '{') {
        p++;
        *pp = p;
        skip_ws(pp, end);
        if (*pp < end && **pp == '}') {
            (*pp)++;
            return 0;
        }
        for (;;) {
            skip_ws(pp, end);
            if (skip_json_string(pp, end) != 0)
                return -1;
            skip_ws(pp, end);
            if (*pp >= end || **pp != ':')
                return -1;
            (*pp)++;
            if (skip_json_value(pp, end, depth + 1) != 0)
                return -1;
            skip_ws(pp, end);
            if (*pp >= end)
                return -1;
            if (**pp == '}') {
                (*pp)++;
                return 0;
            }
            if (**pp != ',')
                return -1;
            (*pp)++;
        }
    }
    return -1;
}

static int parse_exact_int_one(const char **pp, const char *end) {
    skip_ws(pp, end);
    const char *p = *pp;
    if (p >= end || *p != '1')
        return -1;
    p++;
    if (p < end) {
        unsigned char next = (unsigned char)*p;
        if ((next >= '0' && next <= '9') || next == '.' || next == 'e' || next == 'E')
            return -1;
    }
    *pp = p;
    return 0;
}

/* Validate and canonicalize a plain ASCII http(s) URL matching
 * `cybexos-webapp`'s `validate_url()` and `_fast_canonical_ascii_url()`.
 * Any ambiguity (uppercase scheme/host, Punycode `xn--`, trailing dot, IPv6,
 * userinfo, non-ASCII, backslash, or empty `?`/`#` suffix) returns -1 so we
 * fall back cleanly to Python.
 */
static int canonicalize_plain_url(const char *raw, size_t len,
        char *out, size_t out_cap) {
    if (len == 0 || len > MAX_WEBAPP_URL)
        return -1;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)raw[i];
        if (c <= 0x20 || c >= 0x7f || c == '\\')
            return -1;
    }

    size_t prefix_len = 0;
    if (len > 8 && memcmp(raw, "https://", 8) == 0)
        prefix_len = 8;
    else if (len > 7 && memcmp(raw, "http://", 7) == 0)
        prefix_len = 7;
    else
        return -1;

    const char *rest = raw + prefix_len;
    size_t rest_len = len - prefix_len;
    size_t sep = rest_len;
    for (size_t i = 0; i < rest_len; i++) {
        if (rest[i] == '/' || rest[i] == '?' || rest[i] == '#') {
            sep = i;
            break;
        }
    }

    const char *netloc = rest;
    size_t netloc_len = sep;
    const char *tail = rest + sep;
    size_t tail_len = rest_len - sep;

    if (netloc_len == 0)
        return -1;

    const char *colon = NULL;
    for (size_t i = 0; i < netloc_len; i++) {
        char c = netloc[i];
        if (c == '@' || c == '[' || c == ']')
            return -1;
        if (c == ':') {
            if (colon != NULL)
                return -1;
            colon = netloc + i;
        }
    }

    const char *host = netloc;
    size_t host_len = netloc_len;
    if (colon != NULL) {
        host_len = (size_t)(colon - netloc);
        const char *port_s = colon + 1;
        size_t port_len = netloc_len - host_len - 1;
        if (port_len == 0 || port_len > 5 || port_s[0] == '0')
            return -1;
        unsigned int port = 0;
        for (size_t i = 0; i < port_len; i++) {
            if (port_s[i] < '0' || port_s[i] > '9')
                return -1;
            port = port * 10U + (unsigned int)(port_s[i] - '0');
        }
        if (port < 1 || port > 65535)
            return -1;
    }

    if (host_len == 0 || host_len > 253 || host[0] == '.' || host[host_len - 1] == '.')
        return -1;

    size_t label_count = 0;
    int all_numeric_labels = 1;
    int strict_ipv4 = 1;
    size_t pos = 0;
    while (pos < host_len) {
        size_t start = pos;
        while (pos < host_len && host[pos] != '.')
            pos++;
        size_t llen = pos - start;
        if (llen < 1 || llen > 63)
            return -1;
        const char *lbl = host + start;
        unsigned char first = (unsigned char)lbl[0];
        unsigned char last = (unsigned char)lbl[llen - 1];
        if (!((first >= 'a' && first <= 'z') || (first >= '0' && first <= '9')))
            return -1;
        if (!((last >= 'a' && last <= 'z') || (last >= '0' && last <= '9')))
            return -1;
        if (llen >= 4 && memcmp(lbl, "xn--", 4) == 0)
            return -1;

        int label_all_digits = 1;
        unsigned int octet = 0;
        for (size_t i = 0; i < llen; i++) {
            unsigned char c = (unsigned char)lbl[i];
            if (c >= '0' && c <= '9') {
                if (octet <= 255)
                    octet = octet * 10U + (unsigned int)(c - '0');
            } else if ((c >= 'a' && c <= 'z') || c == '-') {
                label_all_digits = 0;
            } else {
                return -1;
            }
        }
        if (!label_all_digits) {
            all_numeric_labels = 0;
            strict_ipv4 = 0;
        } else {
            if (llen > 3 || (llen > 1 && lbl[0] == '0') || octet > 255)
                strict_ipv4 = 0;
        }

        label_count++;
        if (pos < host_len)
            pos++; /* skip '.' */
    }

    if (all_numeric_labels && !(strict_ipv4 && label_count == 4))
        return -1;

    /* `urlsplit().geturl()` strips an empty query `?` or fragment `#`. Let
     * Python handle those edge cases so output is always byte-identical.
     */
    if (tail_len > 0) {
        if (tail[tail_len - 1] == '?' || tail[tail_len - 1] == '#')
            return -1;
        for (size_t i = 0; i + 1 < tail_len; i++) {
            if (tail[i] == '?' && tail[i + 1] == '#')
                return -1;
        }
    }

    if (tail_len == 0) {
        if (len + 2 > out_cap)
            return -1;
        memcpy(out, raw, len);
        out[len] = '/';
        out[len + 1] = '\0';
        return 0;
    }
    if (tail[0] != '/') {
        size_t head_len = prefix_len + netloc_len;
        if (len + 2 > out_cap)
            return -1;
        memcpy(out, raw, head_len);
        out[head_len] = '/';
        memcpy(out + head_len + 1, tail, tail_len);
        out[len + 1] = '\0';
        return 0;
    }
    if (len + 1 > out_cap)
        return -1;
    memcpy(out, raw, len);
    out[len] = '\0';
    return 0;
}

struct key_span {
    const char *ptr;
    size_t len;
};

static int try_fast_launch(const char *ident) {
    if (!is_valid_id(ident))
        return -1;

    char data_home[PATH_MAX];
    const char *xdg_data = getenv("XDG_DATA_HOME");
    int n;
    if (xdg_data && xdg_data[0] != '\0') {
        n = snprintf(data_home, sizeof(data_home), "%s", xdg_data);
    } else {
        const char *home = getenv("HOME");
        if (!home || home[0] == '\0')
            return -1;
        n = snprintf(data_home, sizeof(data_home), "%s/.local/share", home);
    }
    if (n <= 0 || (size_t)n >= sizeof(data_home))
        return -1;

    char desktop_path[PATH_MAX];
    n = snprintf(desktop_path, sizeof(desktop_path),
        "%s/applications/cybexos-webapp-%s.desktop", data_home, ident);
    if (n <= 0 || (size_t)n >= sizeof(desktop_path))
        return -1;

    struct stat dst;
    if (stat(desktop_path, &dst) != 0 || !S_ISREG(dst.st_mode))
        return -1;

    char app_dir[PATH_MAX];
    n = snprintf(app_dir, sizeof(app_dir), "%s/cybexos/webapps/%s", data_home, ident);
    if (n <= 0 || (size_t)n >= sizeof(app_dir))
        return -1;

    int dirfd = open(app_dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (dirfd < 0)
        return -1;
    int fd = openat(dirfd, "app.json", O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
    close(dirfd);
    if (fd < 0)
        return -1;

    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode)
            || st.st_uid != getuid()
            || (st.st_mode & 0022) != 0
            || st.st_size <= 0 || st.st_size > MAX_APP_JSON_BYTES) {
        close(fd);
        return -1;
    }

    size_t total = (size_t)st.st_size;
    char *buf = malloc(total + 1);
    if (!buf) {
        close(fd);
        return -1;
    }

    size_t got = 0;
    while (got < total) {
        ssize_t r = read(fd, buf + got, total - got);
        if (r < 0) {
            if (errno == EINTR)
                continue;
            free(buf);
            close(fd);
            return -1;
        }
        if (r == 0)
            break;
        got += (size_t)r;
    }
    close(fd);
    if (got != total || memchr(buf, '\0', total) != NULL
            || !is_valid_utf8((const unsigned char *)buf, total)) {
        free(buf);
        return -1;
    }
    buf[total] = '\0';

    const char *p = buf;
    const char *end = buf + total;
    skip_ws(&p, end);
    if (p >= end || *p != '{') {
        free(buf);
        return -1;
    }
    p++;
    skip_ws(&p, end);

    struct key_span keys[MAX_TOP_KEYS];
    size_t key_count = 0;

    int seen_version = 0;
    int seen_id = 0;
    int seen_icon_source = 0;
    const char *url_ptr = NULL;
    size_t url_len = 0;
    size_t ident_len = strlen(ident);

    if (p < end && *p == '}') {
        p++;
    } else {
        for (;;) {
            skip_ws(&p, end);
            const char *kptr = NULL;
            size_t klen = 0;
            if (parse_plain_json_string(&p, end, &kptr, &klen) != 0)
                goto fail;
            if (key_count >= MAX_TOP_KEYS)
                goto fail;
            for (size_t i = 0; i < key_count; i++) {
                if (keys[i].len == klen && memcmp(keys[i].ptr, kptr, klen) == 0)
                    goto fail;
            }
            keys[key_count].ptr = kptr;
            keys[key_count].len = klen;
            key_count++;

            skip_ws(&p, end);
            if (p >= end || *p != ':')
                goto fail;
            p++;
            skip_ws(&p, end);

            if (klen == 7 && memcmp(kptr, "version", 7) == 0) {
                if (parse_exact_int_one(&p, end) != 0)
                    goto fail;
                seen_version = 1;
            } else if (klen == 2 && memcmp(kptr, "id", 2) == 0) {
                const char *vptr = NULL;
                size_t vlen = 0;
                if (parse_plain_json_string(&p, end, &vptr, &vlen) != 0)
                    goto fail;
                if (vlen != ident_len || memcmp(vptr, ident, ident_len) != 0)
                    goto fail;
                seen_id = 1;
            } else if (klen == 10 && memcmp(kptr, "iconSource", 10) == 0) {
                const char *vptr = NULL;
                size_t vlen = 0;
                if (parse_plain_json_string(&p, end, &vptr, &vlen) != 0)
                    goto fail;
                if (vlen != 7 || memcmp(vptr, "favicon", 7) != 0)
                    goto fail;
                seen_icon_source = 1;
            } else if (klen == 3 && memcmp(kptr, "url", 3) == 0) {
                if (parse_plain_json_string(&p, end, &url_ptr, &url_len) != 0)
                    goto fail;
            } else {
                if (skip_json_value(&p, end, 1) != 0)
                    goto fail;
            }

            skip_ws(&p, end);
            if (p >= end)
                goto fail;
            if (*p == '}') {
                p++;
                break;
            }
            if (*p != ',')
                goto fail;
            p++;
        }
    }

    skip_ws(&p, end);
    if (p != end)
        goto fail;

    if (!seen_version || !seen_id || !seen_icon_source || !url_ptr)
        goto fail;

    char canon_url[MAX_WEBAPP_URL + 2];
    if (canonicalize_plain_url(url_ptr, url_len, canon_url, sizeof(canon_url)) != 0)
        goto fail;

    free(buf);
    buf = NULL;

    char *cmd[] = { "cybexos-apps", "webapp", canon_url, NULL };
    execvp("cybexos-apps", cmd);
    return -1;

fail:
    free(buf);
    return -1;
}

int main(int argc, char **argv) {
    if (argc == 3 && strcmp(argv[1], "launch") == 0)
        (void)try_fast_launch(argv[2]);
    execv(CYBEXOS_WEBAPP_PY, argv);
    perror("cybexos-webapp");
    return 127;
}
