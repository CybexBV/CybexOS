/* Bounded native file-preview metadata inspector for the launcher split pane
 * (`Common/LauncherPreviewPane.qml`).
 *
 * Matches `desktop/quickshell/scripts/file-preview.py` JSON schema while
 * enforcing non-blocking safety on special files (FIFOs, sockets, device
 * nodes): non-regular files are never opened and return `kind: "binary"`, and
 * regular files are opened with `O_RDONLY | O_NONBLOCK | O_CLOEXEC` followed
 * by `fstat()` verification (`S_ISREG`) against TOCTOU races.
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pwd.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#define MAX_TEXT_BYTES 4096
#define MAX_DIR_ENTRIES 12
#define MAX_DIR_SCAN 4096

struct strbuf {
    char *data;
    size_t len;
    size_t cap;
};

static int sb_reserve(struct strbuf *sb, size_t extra) {
    if (extra > SIZE_MAX - sb->len - 1)
        return -1;
    size_t need = sb->len + extra + 1;
    if (need <= sb->cap)
        return 0;
    size_t ncap = sb->cap ? sb->cap : 512;
    while (ncap < need) {
        if (ncap > SIZE_MAX / 2) {
            ncap = need;
            break;
        }
        ncap *= 2;
    }
    char *p = realloc(sb->data, ncap);
    if (!p)
        return -1;
    sb->data = p;
    sb->cap = ncap;
    return 0;
}

static int sb_append_mem(struct strbuf *sb, const char *s, size_t n) {
    if (sb_reserve(sb, n) != 0)
        return -1;
    memcpy(sb->data + sb->len, s, n);
    sb->len += n;
    sb->data[sb->len] = '\0';
    return 0;
}

static int sb_append_cstr(struct strbuf *sb, const char *s) {
    return sb_append_mem(sb, s, strlen(s));
}

static int sb_append_char(struct strbuf *sb, char c) {
    return sb_append_mem(sb, &c, 1);
}

static void sb_free(struct strbuf *sb) {
    free(sb->data);
    sb->data = NULL;
    sb->len = 0;
    sb->cap = 0;
}

/* Append a JSON-quoted string, decoding raw bytes as UTF-8 with WHATWG /
 * Unicode Standard maximal-subpart U+FFFD replacement matching Python's
 * `bytes.decode("utf-8", errors="replace")`.
 */
static int sb_append_json_bytes(struct strbuf *sb, const unsigned char *data, size_t len) {
    static const char hex[] = "0123456789abcdef";
    static const char fffd[3] = { (char)0xEF, (char)0xBF, (char)0xBD };

    if (sb_append_char(sb, '"') != 0)
        return -1;

    size_t i = 0;
    while (i < len) {
        unsigned char c = data[i];
        if (c < 0x80) {
            switch (c) {
            case '"':
                if (sb_append_mem(sb, "\\\"", 2) != 0) return -1;
                break;
            case '\\':
                if (sb_append_mem(sb, "\\\\", 2) != 0) return -1;
                break;
            case '\b':
                if (sb_append_mem(sb, "\\b", 2) != 0) return -1;
                break;
            case '\f':
                if (sb_append_mem(sb, "\\f", 2) != 0) return -1;
                break;
            case '\n':
                if (sb_append_mem(sb, "\\n", 2) != 0) return -1;
                break;
            case '\r':
                if (sb_append_mem(sb, "\\r", 2) != 0) return -1;
                break;
            case '\t':
                if (sb_append_mem(sb, "\\t", 2) != 0) return -1;
                break;
            default:
                if (c < 0x20) {
                    char esc[6] = { '\\', 'u', '0', '0', hex[(c >> 4) & 0xf], hex[c & 0xf] };
                    if (sb_append_mem(sb, esc, 6) != 0) return -1;
                } else {
                    if (sb_append_char(sb, (char)c) != 0) return -1;
                }
                break;
            }
            i += 1;
        } else if (c >= 0xC2 && c <= 0xDF) {
            if (i + 1 < len && (data[i + 1] & 0xC0) == 0x80) {
                if (sb_append_mem(sb, (const char *)(data + i), 2) != 0) return -1;
                i += 2;
            } else {
                if (sb_append_mem(sb, fffd, 3) != 0) return -1;
                i += 1;
            }
        } else if (c >= 0xE0 && c <= 0xEF) {
            unsigned char lo = (c == 0xE0) ? 0xA0 : 0x80;
            unsigned char hi = (c == 0xED) ? 0x9F : 0xBF;
            if (i + 1 < len && data[i + 1] >= lo && data[i + 1] <= hi) {
                if (i + 2 < len && (data[i + 2] & 0xC0) == 0x80) {
                    if (sb_append_mem(sb, (const char *)(data + i), 3) != 0) return -1;
                    i += 3;
                } else {
                    if (sb_append_mem(sb, fffd, 3) != 0) return -1;
                    i += 2;
                }
            } else {
                if (sb_append_mem(sb, fffd, 3) != 0) return -1;
                i += 1;
            }
        } else if (c >= 0xF0 && c <= 0xF4) {
            unsigned char lo = (c == 0xF0) ? 0x90 : 0x80;
            unsigned char hi = (c == 0xF4) ? 0x8F : 0xBF;
            if (i + 1 < len && data[i + 1] >= lo && data[i + 1] <= hi) {
                if (i + 2 < len && (data[i + 2] & 0xC0) == 0x80) {
                    if (i + 3 < len && (data[i + 3] & 0xC0) == 0x80) {
                        if (sb_append_mem(sb, (const char *)(data + i), 4) != 0) return -1;
                        i += 4;
                    } else {
                        if (sb_append_mem(sb, fffd, 3) != 0) return -1;
                        i += 3;
                    }
                } else {
                    if (sb_append_mem(sb, fffd, 3) != 0) return -1;
                    i += 2;
                }
            } else {
                if (sb_append_mem(sb, fffd, 3) != 0) return -1;
                i += 1;
            }
        } else {
            if (sb_append_mem(sb, fffd, 3) != 0) return -1;
            i += 1;
        }
    }

    return sb_append_char(sb, '"');
}

static int sb_append_json_cstr(struct strbuf *sb, const char *s) {
    return sb_append_json_bytes(sb, (const unsigned char *)s, strlen(s));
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

static void emit_missing(void) {
    static const char msg[] = "{\"kind\":\"missing\"}\n";
    (void)write_all(STDOUT_FILENO, msg, sizeof(msg) - 1);
}

/* Expand leading `~` or `~user` matching Python `os.path.expanduser()`. */
static char *expand_tilde(const char *raw) {
    if (!raw || raw[0] != '~')
        return raw ? strdup(raw) : NULL;

    const char *slash = strchr(raw + 1, '/');
    size_t ulen = slash ? (size_t)(slash - (raw + 1)) : strlen(raw + 1);
    const char *rest = slash ? slash : "";

    const char *home = NULL;
    if (ulen == 0) {
        home = getenv("HOME");
        if (!home || home[0] == '\0') {
            struct passwd *pw = getpwuid(getuid());
            if (pw && pw->pw_dir)
                home = pw->pw_dir;
        }
    } else if (ulen < 256) {
        char user[256];
        memcpy(user, raw + 1, ulen);
        user[ulen] = '\0';
        struct passwd *pw = getpwnam(user);
        if (pw && pw->pw_dir)
            home = pw->pw_dir;
    }

    if (!home)
        return strdup(raw);

    size_t hlen = strlen(home);
    while (hlen > 1 && home[hlen - 1] == '/')
        hlen--;

    size_t rlen = strlen(rest);
    if (hlen == 1 && home[0] == '/' && rlen > 0 && rest[0] == '/')
        hlen = 0;

    char *out = malloc(hlen + rlen + 1);
    if (!out)
        return NULL;
    if (hlen > 0)
        memcpy(out, home, hlen);
    memcpy(out + hlen, rest, rlen);
    out[hlen + rlen] = '\0';
    return out;
}

/* Normalize POSIX path identically to Python `pathlib.Path(raw)`: collapse
 * duplicate slashes (preserving leading `//` per POSIX) and drop `.` segments
 * without resolving symlinks or `..`.
 */
static char *normalize_path(const char *raw) {
    size_t lead = 0;
    while (raw[lead] == '/')
        lead++;

    struct strbuf sb = { NULL, 0, 0 };
    size_t root_len = 0;
    if (lead == 2) {
        if (sb_append_mem(&sb, "//", 2) != 0) { sb_free(&sb); return NULL; }
        root_len = 2;
    } else if (lead >= 1) {
        if (sb_append_char(&sb, '/') != 0) { sb_free(&sb); return NULL; }
        root_len = 1;
    }

    const char *p = raw + lead;
    int first_seg = 1;
    while (*p != '\0') {
        while (*p == '/')
            p++;
        if (*p == '\0')
            break;
        const char *seg = p;
        while (*p != '\0' && *p != '/')
            p++;
        size_t slen = (size_t)(p - seg);
        if (slen == 1 && seg[0] == '.')
            continue;
        if (!first_seg) {
            if (sb_append_char(&sb, '/') != 0) { sb_free(&sb); return NULL; }
        }
        if (sb_append_mem(&sb, seg, slen) != 0) { sb_free(&sb); return NULL; }
        first_seg = 0;
    }

    if (sb.len == 0) {
        if (sb_append_char(&sb, '.') != 0) { sb_free(&sb); return NULL; }
    } else if (root_len > 0 && sb.len == root_len) {
        /* Already "/" or "//". */
    }
    return sb.data;
}

static void split_name_parent(const char *norm,
        const char **out_name, char **out_parent) {
    if (strcmp(norm, "/") == 0 || strcmp(norm, "//") == 0 || strcmp(norm, ".") == 0) {
        *out_name = norm;
        *out_parent = strdup(norm);
        return;
    }
    const char *slash = strrchr(norm, '/');
    if (!slash) {
        *out_name = norm;
        *out_parent = strdup(".");
        return;
    }
    *out_name = slash + 1;
    if (slash == norm) {
        *out_parent = strdup("/");
    } else if (slash == norm + 1 && norm[0] == '/' && norm[1] == '/') {
        *out_parent = strdup("//");
    } else {
        size_t plen = (size_t)(slash - norm);
        char *parent = malloc(plen + 1);
        if (parent) {
            memcpy(parent, norm, plen);
            parent[plen] = '\0';
        }
        *out_parent = parent;
    }
}

/* Match Python `PurePosixPath.suffix` (3.12+). */
static const char *path_suffix(const char *name) {
    if (!name || strcmp(name, "/") == 0 || strcmp(name, "//") == 0
            || strcmp(name, ".") == 0 || strcmp(name, "..") == 0)
        return "";
    const char *p = name;
    while (*p == '.')
        p++;
    const char *dot = strrchr(p, '.');
    return (dot && dot > p && dot[1] != '\0') ? dot : "";
}

static void format_human_size(off_t size, char *out, size_t cap) {
    static const char *const units[] = { "B", "KB", "MB", "GB" };
    double value = (double)(size < 0 ? 0 : size);
    for (size_t i = 0; i < 4; i++) {
        if (value < 1024.0 || i == 3) {
            if (i == 0)
                snprintf(out, cap, "%lld B", (long long)size);
            else
                snprintf(out, cap, "%.1f %s", value, units[i]);
            return;
        }
        value /= 1024.0;
    }
}

struct mime_entry {
    const char *ext;
    const char *mime;
};

/* Lexicographically sorted by `ext` (lowercase, with leading dot) for bsearch. */
static const struct mime_entry MIME_TABLE[] = {
    { ".bin",  "application/octet-stream" },
    { ".bmp",  "image/bmp" },
    { ".c",    "text/plain" },
    { ".cjs",  "text/javascript" },
    { ".conf", "text/plain" },
    { ".cpp",  "text/x-c++src" },
    { ".css",  "text/css" },
    { ".csv",  "text/csv" },
    { ".flac", "audio/x-flac" },
    { ".gif",  "image/gif" },
    { ".go",   "text/x-go" },
    { ".gz",   "application/gzip" },
    { ".h",    "text/plain" },
    { ".htm",  "text/html" },
    { ".html", "text/html" },
    { ".ini",  "text/plain" },
    { ".jpeg", "image/jpeg" },
    { ".jpg",  "image/jpeg" },
    { ".js",   "text/javascript" },
    { ".json", "application/json" },
    { ".log",  "text/plain" },
    { ".lua",  "text/x-lua" },
    { ".md",   "text/markdown" },
    { ".mjs",  "text/javascript" },
    { ".mkv",  "video/x-matroska" },
    { ".mp3",  "audio/mpeg" },
    { ".mp4",  "video/mp4" },
    { ".nix",  "text/x-nix" },
    { ".ogg",  "audio/ogg" },
    { ".pdf",  "application/pdf" },
    { ".png",  "image/png" },
    { ".py",   "text/x-python" },
    { ".qml",  "text/x-qml" },
    { ".rs",   "text/x-rust" },
    { ".sh",   "application/x-sh" },
    { ".svg",  "image/svg+xml" },
    { ".tar",  "application/x-tar" },
    { ".toml", "application/toml" },
    { ".ts",   "text/typescript" },
    { ".txt",  "text/plain" },
    { ".wav",  "audio/x-wav" },
    { ".webm", "video/webm" },
    { ".webp", "image/webp" },
    { ".xml",  "text/xml" },
    { ".xz",   "application/x-xz" },
    { ".yaml", "application/yaml" },
    { ".yml",  "application/yaml" },
    { ".zip",  "application/zip" },
    { ".zst",  "application/zstd" },
};

static int mime_cmp(const void *key, const void *elem) {
    return strcmp((const char *)key, ((const struct mime_entry *)elem)->ext);
}

static const char *lookup_mime(const char *ext_lower, char *fallback_buf, size_t fallback_cap) {
    if (ext_lower[0] != '\0') {
        const struct mime_entry *found = bsearch(
            ext_lower, MIME_TABLE, sizeof(MIME_TABLE) / sizeof(MIME_TABLE[0]),
            sizeof(MIME_TABLE[0]), mime_cmp);
        if (found)
            return found->mime;
        const char *p = ext_lower;
        while (*p == '.')
            p++;
        size_t j = 0;
        while (*p != '\0' && j + 1 < fallback_cap) {
            fallback_buf[j++] = (char)toupper((unsigned char)*p);
            p++;
        }
        fallback_buf[j] = '\0';
        return fallback_buf;
    }
    return "File";
}

static int is_image_ext(const char *ext_lower) {
    return strcmp(ext_lower, ".png") == 0
        || strcmp(ext_lower, ".jpg") == 0
        || strcmp(ext_lower, ".jpeg") == 0
        || strcmp(ext_lower, ".webp") == 0
        || strcmp(ext_lower, ".gif") == 0
        || strcmp(ext_lower, ".bmp") == 0
        || strcmp(ext_lower, ".svg") == 0;
}

/* Encode an absolute path into a `file://...` URI matching Python's
 * `Path.resolve().as_uri()` (RFC 3986 unreserved + `/`).
 */
static int encode_file_uri(struct strbuf *sb, const char *abs_path) {
    static const char hex[] = "0123456789ABCDEF";
    if (sb_append_cstr(sb, "file://") != 0)
        return -1;
    for (const unsigned char *p = (const unsigned char *)abs_path; *p != '\0'; p++) {
        unsigned char c = *p;
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
                || (c >= '0' && c <= '9')
                || c == '-' || c == '_' || c == '.' || c == '~' || c == '/') {
            if (sb_append_char(sb, (char)c) != 0)
                return -1;
        } else {
            char pct[3] = { '%', hex[(c >> 4) & 0xf], hex[c & 0xf] };
            if (sb_append_mem(sb, pct, 3) != 0)
                return -1;
        }
    }
    return 0;
}

static int append_base_fields(struct strbuf *sb, const char *name,
        const char *parent, const char *size_str, const char *mime) {
    if (sb_append_cstr(sb, "{\"name\":") != 0) return -1;
    if (sb_append_json_cstr(sb, name) != 0) return -1;
    if (sb_append_cstr(sb, ",\"dir\":") != 0) return -1;
    if (sb_append_json_cstr(sb, parent) != 0) return -1;
    if (sb_append_cstr(sb, ",\"size\":") != 0) return -1;
    if (sb_append_json_cstr(sb, size_str) != 0) return -1;
    if (sb_append_cstr(sb, ",\"mime\":") != 0) return -1;
    if (sb_append_json_cstr(sb, mime) != 0) return -1;
    return 0;
}

static int inspect_directory(const char *path, const char *name, const char *parent) {
    char *top[MAX_DIR_ENTRIES];
    size_t count = 0;

    DIR *dir = opendir(path);
    if (dir) {
        size_t scanned = 0;
        struct dirent *ent;
        while (scanned < MAX_DIR_SCAN && (ent = readdir(dir)) != NULL) {
            const char *en = ent->d_name;
            if (en[0] == '.' && (en[1] == '\0' || (en[1] == '.' && en[2] == '\0')))
                continue;
            scanned++;

            if (count == MAX_DIR_ENTRIES && strcmp(en, top[count - 1]) >= 0)
                continue;

            char *copy = strdup(en);
            if (!copy)
                break;

            size_t pos = count;
            while (pos > 0 && strcmp(copy, top[pos - 1]) < 0)
                pos--;

            if (count == MAX_DIR_ENTRIES) {
                free(top[MAX_DIR_ENTRIES - 1]);
                memmove(&top[pos + 1], &top[pos],
                    (MAX_DIR_ENTRIES - 1 - pos) * sizeof(top[0]));
                top[pos] = copy;
            } else {
                memmove(&top[pos + 1], &top[pos],
                    (count - pos) * sizeof(top[0]));
                top[pos] = copy;
                count++;
            }
        }
        closedir(dir);
    }

    struct strbuf sb = { NULL, 0, 0 };
    int rc = 0;
    if (sb_append_cstr(&sb, "{\"kind\":\"dir\",\"name\":") != 0
            || sb_append_json_cstr(&sb, name) != 0
            || sb_append_cstr(&sb, ",\"dir\":") != 0
            || sb_append_json_cstr(&sb, parent) != 0
            || sb_append_cstr(&sb, ",\"entries\":[") != 0) {
        rc = -1;
    }
    for (size_t i = 0; rc == 0 && i < count; i++) {
        if (i > 0 && sb_append_char(&sb, ',') != 0)
            rc = -1;
        else if (sb_append_json_cstr(&sb, top[i]) != 0)
            rc = -1;
    }
    if (rc == 0 && sb_append_cstr(&sb, "]}\n") != 0)
        rc = -1;

    for (size_t i = 0; i < count; i++)
        free(top[i]);

    if (rc == 0)
        (void)write_all(STDOUT_FILENO, sb.data, sb.len);
    else
        emit_missing();
    sb_free(&sb);
    return 0;
}

static int inspect_path(const char *raw) {
    char *expanded = expand_tilde(raw);
    if (!expanded) {
        emit_missing();
        return 0;
    }
    char *norm = normalize_path(expanded);
    free(expanded);
    if (!norm) {
        emit_missing();
        return 0;
    }

    struct stat st;
    if (stat(norm, &st) != 0) {
        free(norm);
        emit_missing();
        return 0;
    }

    const char *name = NULL;
    char *parent = NULL;
    split_name_parent(norm, &name, &parent);
    if (!parent) {
        free(norm);
        emit_missing();
        return 0;
    }

    if (S_ISDIR(st.st_mode)) {
        (void)inspect_directory(norm, name, parent);
        free(parent);
        free(norm);
        return 0;
    }

    const char *raw_ext = path_suffix(name);
    char ext_lower[64];
    size_t elen = strlen(raw_ext);
    if (elen >= sizeof(ext_lower))
        elen = sizeof(ext_lower) - 1;
    for (size_t i = 0; i < elen; i++)
        ext_lower[i] = (char)tolower((unsigned char)raw_ext[i]);
    ext_lower[elen] = '\0';

    char fallback_mime[64];
    const char *mime = lookup_mime(ext_lower, fallback_mime, sizeof(fallback_mime));

    char size_str[64];
    format_human_size(st.st_size, size_str, sizeof(size_str));

    struct strbuf sb = { NULL, 0, 0 };

    /* Safety guard: never open FIFOs, sockets, or device nodes. */
    if (!S_ISREG(st.st_mode)) {
        if (append_base_fields(&sb, name, parent, size_str, mime) == 0
                && sb_append_cstr(&sb, ",\"kind\":\"binary\"}\n") == 0) {
            (void)write_all(STDOUT_FILENO, sb.data, sb.len);
        } else {
            emit_missing();
        }
        sb_free(&sb);
        free(parent);
        free(norm);
        return 0;
    }

    if (is_image_ext(ext_lower)) {
        char resolved[PATH_MAX];
        if (realpath(norm, resolved) != NULL) {
            struct strbuf uri = { NULL, 0, 0 };
            if (encode_file_uri(&uri, resolved) == 0
                    && append_base_fields(&sb, name, parent, size_str, mime) == 0
                    && sb_append_cstr(&sb, ",\"kind\":\"image\",\"url\":") == 0
                    && sb_append_json_cstr(&sb, uri.data) == 0
                    && sb_append_cstr(&sb, "}\n") == 0) {
                (void)write_all(STDOUT_FILENO, sb.data, sb.len);
            } else {
                emit_missing();
            }
            sb_free(&uri);
        } else {
            emit_missing();
        }
        sb_free(&sb);
        free(parent);
        free(norm);
        return 0;
    }

    int fd = open(norm, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        if (append_base_fields(&sb, name, parent, size_str, mime) == 0
                && sb_append_cstr(&sb, ",\"kind\":\"binary\"}\n") == 0) {
            (void)write_all(STDOUT_FILENO, sb.data, sb.len);
        } else {
            emit_missing();
        }
        sb_free(&sb);
        free(parent);
        free(norm);
        return 0;
    }

    struct stat fst;
    if (fstat(fd, &fst) != 0 || !S_ISREG(fst.st_mode)) {
        close(fd);
        if (append_base_fields(&sb, name, parent, size_str, mime) == 0
                && sb_append_cstr(&sb, ",\"kind\":\"binary\"}\n") == 0) {
            (void)write_all(STDOUT_FILENO, sb.data, sb.len);
        } else {
            emit_missing();
        }
        sb_free(&sb);
        free(parent);
        free(norm);
        return 0;
    }

    unsigned char chunk[MAX_TEXT_BYTES];
    size_t got = 0;
    int read_failed = 0;
    while (got < MAX_TEXT_BYTES) {
        ssize_t r = read(fd, chunk + got, MAX_TEXT_BYTES - got);
        if (r < 0) {
            if (errno == EINTR)
                continue;
            read_failed = 1;
            break;
        }
        if (r == 0)
            break;
        got += (size_t)r;
    }
    close(fd);

    format_human_size(fst.st_size, size_str, sizeof(size_str));

    if (read_failed || memchr(chunk, '\0', got) != NULL) {
        if (append_base_fields(&sb, name, parent, size_str, mime) == 0
                && sb_append_cstr(&sb, ",\"kind\":\"binary\"}\n") == 0) {
            (void)write_all(STDOUT_FILENO, sb.data, sb.len);
        } else {
            emit_missing();
        }
        sb_free(&sb);
        free(parent);
        free(norm);
        return 0;
    }

    int truncated = (fst.st_size > MAX_TEXT_BYTES);
    if (append_base_fields(&sb, name, parent, size_str, mime) == 0
            && sb_append_cstr(&sb, ",\"kind\":\"text\",\"preview\":") == 0
            && sb_append_json_bytes(&sb, chunk, got) == 0
            && sb_append_cstr(&sb, truncated ? ",\"truncated\":true}\n" : ",\"truncated\":false}\n") == 0) {
        (void)write_all(STDOUT_FILENO, sb.data, sb.len);
    } else {
        emit_missing();
    }

    sb_free(&sb);
    free(parent);
    free(norm);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2 || !argv[1] || argv[1][0] == '\0') {
        emit_missing();
        return 0;
    }
    return inspect_path(argv[1]);
}
