/* Native systemd-scope launcher for Cybex OS (`cybexos-launch COMMAND [ARG...]`).
 *
 * Starts an application in a transient scope of its own under the account's
 * `app.slice`, matching the contract of `assets/scripts/cybexos-launch`:
 *
 * - Hyprland and Quickshell stay out of swap; applications launched from them
 *   must move into `app.slice` so they swap normally and outlive shell restarts.
 * - Talks directly to `$XDG_RUNTIME_DIR/systemd/private` over libsystemd's
 *   peer-to-peer sd-bus (no shell, no `systemd-run`, no `mktemp`, no `sleep`).
 * - Subscribes to `JobRemoved` *before* calling `StartTransientUnit` and waits
 *   for the job to finish (`result == "done"`) before letting the child exec,
 *   preventing early forked descendants from escaping `app.slice`.
 * - Non-blocking caller semantics: once the child's `execvp()` succeeds
 *   (detected via an `O_CLOEXEC` pipe reaching EOF), the parent exits 0.
 * - Closes the sd-bus connection completely in the parent before the child
 *   execs; the child never inherits a systemd socket FD.
 * - Falls back cleanly to direct `execvp()` in the caller's scope when there is
 *   no user service manager or the transient scope cannot be created.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/random.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <systemd/sd-bus.h>
#include <time.h>
#include <unistd.h>

#define SCOPE_TIMEOUT_USEC (5ULL * 1000ULL * 1000ULL)
#define STEM_MAX 48
#define RAND_LEN 6

static uint64_t monotonic_usec(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0)
        return 0;
    return (uint64_t)ts.tv_sec * 1000000ULL + (uint64_t)(ts.tv_nsec / 1000);
}

static size_t sanitize_stem(const char *arg0, char out[STEM_MAX + 1]) {
    const char *base = strrchr(arg0, '/');
    base = base ? base + 1 : arg0;
    size_t len = 0;
    for (size_t i = 0; base[i] != '\0' && len < STEM_MAX; i++) {
        unsigned char c = (unsigned char)base[i];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
                || (c >= '0' && c <= '9') || c == '_' || c == '.') {
            out[len++] = (char)c;
        } else {
            out[len++] = '_';
        }
    }
    out[len] = '\0';
    return len;
}

static int random_suffix(char out[RAND_LEN + 1]) {
    static const char alphabet[] =
        "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
    size_t filled = 0;
    unsigned char raw[32];

    while (filled < RAND_LEN) {
        ssize_t n = getrandom(raw, sizeof(raw), 0);
        if (n < 0) {
            if (errno == EINTR)
                continue;
            return -1;
        }
        for (ssize_t i = 0; i < n && filled < RAND_LEN; i++) {
            /* 248 = 62 * 4: uniform rejection sampling over 62 alnum chars. */
            if (raw[i] < 248)
                out[filled++] = alphabet[raw[i] % 62];
        }
    }
    out[RAND_LEN] = '\0';
    return 0;
}

static int encode_dbus_unix_address(const char *sock_path, char *out, size_t out_size) {
    static const char hex[] = "0123456789ABCDEF";
    static const char prefix[] = "unix:path=";
    size_t pos = sizeof(prefix) - 1;
    if (out_size <= pos)
        return -1;
    memcpy(out, prefix, pos);

    for (size_t i = 0; sock_path[i] != '\0'; i++) {
        unsigned char c = (unsigned char)sock_path[i];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
                || (c >= '0' && c <= '9') || c == '_' || c == '.' || c == '/' || c == '-') {
            if (pos + 1 >= out_size)
                return -1;
            out[pos++] = (char)c;
        } else {
            if (pos + 3 >= out_size)
                return -1;
            out[pos++] = '%';
            out[pos++] = hex[c >> 4];
            out[pos++] = hex[c & 0x0f];
        }
    }
    out[pos] = '\0';
    return 0;
}

static int write_byte_no_sigpipe(int fd, char b) {
    struct sigaction ign, old;
    memset(&ign, 0, sizeof(ign));
    ign.sa_handler = SIG_IGN;
    int saved = (sigaction(SIGPIPE, &ign, &old) == 0);

    ssize_t n;
    do {
        n = write(fd, &b, 1);
    } while (n < 0 && errno == EINTR);

    if (saved)
        (void)sigaction(SIGPIPE, &old, NULL);
    return n == 1 ? 0 : -1;
}

static void reset_sigchld(void) {
    struct sigaction dfl;
    memset(&dfl, 0, sizeof(dfl));
    dfl.sa_handler = SIG_DFL;
    (void)sigaction(SIGCHLD, &dfl, NULL);
}

static void exec_direct(char **cmd) {
    reset_sigchld();
    execvp(cmd[0], cmd);
    fprintf(stderr, "cybexos-launch: %s: %s\n", cmd[0], strerror(errno));
    _exit(127);
}

struct job_ctx {
    const char *unit_name;
    char job_path[256];
    int done;
    int ok;
};

static int on_job_removed(sd_bus_message *m, void *userdata, sd_bus_error *ret_error) {
    (void)ret_error;
    struct job_ctx *ctx = userdata;
    uint32_t id = 0;
    const char *job = NULL;
    const char *unit = NULL;
    const char *result = NULL;

    if (sd_bus_message_read(m, "uoss", &id, &job, &unit, &result) < 0)
        return 0;

    int match = 0;
    if (ctx->job_path[0] != '\0')
        match = (strcmp(job, ctx->job_path) == 0);
    else if (ctx->unit_name && ctx->unit_name[0] != '\0')
        match = (strcmp(unit, ctx->unit_name) == 0);

    if (match) {
        ctx->done = 1;
        ctx->ok = (strcmp(result, "done") == 0);
    }
    return 0;
}

static int on_subscribe_reply(sd_bus_message *m, void *userdata, sd_bus_error *ret_error) {
    (void)ret_error;
    struct job_ctx *ctx = userdata;
    if (sd_bus_message_is_method_error(m, NULL)) {
        ctx->done = 1;
        ctx->ok = 0;
    }
    return 0;
}

static int on_disconnected(sd_bus_message *m, void *userdata, sd_bus_error *ret_error) {
    (void)m;
    (void)ret_error;
    struct job_ctx *ctx = userdata;
    ctx->done = 1;
    ctx->ok = 0;
    return 0;
}

static int start_scope_for_pid(const char *bus_addr, const char *unit_name,
                               const char *description, uint32_t pid) {
    sd_bus *bus = NULL;
    sd_bus_slot *job_slot = NULL;
    sd_bus_slot *disc_slot = NULL;
    sd_bus_slot *sub_slot = NULL;
    sd_bus_message *m = NULL;
    sd_bus_message *reply = NULL;
    sd_bus_error error = SD_BUS_ERROR_NULL;
    struct job_ctx ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.unit_name = unit_name;

    uint64_t start = monotonic_usec();
    uint64_t deadline = start + SCOPE_TIMEOUT_USEC;
    int r;

    r = sd_bus_new(&bus);
    if (r < 0)
        goto finish;
    r = sd_bus_set_address(bus, bus_addr);
    if (r < 0)
        goto finish;
    r = sd_bus_start(bus);
    if (r < 0)
        goto finish;

    /* Register JobRemoved and Disconnected matches BEFORE sending RPCs. */
    r = sd_bus_match_signal(
        bus, &job_slot, NULL,
        "/org/freedesktop/systemd1",
        "org.freedesktop.systemd1.Manager",
        "JobRemoved",
        on_job_removed, &ctx);
    if (r < 0)
        goto finish;

    r = sd_bus_match_signal(
        bus, &disc_slot, NULL,
        "/org/freedesktop/DBus/Local",
        "org.freedesktop.DBus.Local",
        "Disconnected",
        on_disconnected, &ctx);
    if (r < 0)
        goto finish;

    /* Pipeline Subscribe ahead of StartTransientUnit on the ordered private socket. */
    r = sd_bus_call_method_async(
        bus, &sub_slot,
        "org.freedesktop.systemd1",
        "/org/freedesktop/systemd1",
        "org.freedesktop.systemd1.Manager",
        "Subscribe",
        on_subscribe_reply, &ctx, "");
    if (r < 0)
        goto finish;

    r = sd_bus_message_new_method_call(
        bus, &m,
        "org.freedesktop.systemd1",
        "/org/freedesktop/systemd1",
        "org.freedesktop.systemd1.Manager",
        "StartTransientUnit");
    if (r < 0)
        goto finish;

    r = sd_bus_message_append(m, "ss", unit_name, "fail");
    if (r < 0)
        goto finish;

    r = sd_bus_message_open_container(m, 'a', "(sv)");
    if (r < 0)
        goto finish;

    /* ("PIDs", "au", [pid]) */
    r = sd_bus_message_open_container(m, 'r', "sv");
    if (r < 0)
        goto finish;
    r = sd_bus_message_append(m, "s", "PIDs");
    if (r < 0)
        goto finish;
    r = sd_bus_message_open_container(m, 'v', "au");
    if (r < 0)
        goto finish;
    r = sd_bus_message_open_container(m, 'a', "u");
    if (r < 0)
        goto finish;
    r = sd_bus_message_append(m, "u", pid);
    if (r < 0)
        goto finish;
    r = sd_bus_message_close_container(m);
    if (r < 0)
        goto finish;
    r = sd_bus_message_close_container(m);
    if (r < 0)
        goto finish;
    r = sd_bus_message_close_container(m);
    if (r < 0)
        goto finish;

    /* ("Description", "s", description) */
    if (description && description[0] != '\0') {
        r = sd_bus_message_append(m, "(sv)", "Description", "s", description);
        if (r < 0)
            goto finish;
    }

    /* ("Slice", "s", "app.slice") */
    r = sd_bus_message_append(m, "(sv)", "Slice", "s", "app.slice");
    if (r < 0)
        goto finish;

    /* ("CollectMode", "s", "inactive-or-failed") */
    r = sd_bus_message_append(m, "(sv)", "CollectMode", "s", "inactive-or-failed");
    if (r < 0)
        goto finish;

    r = sd_bus_message_close_container(m);
    if (r < 0)
        goto finish;

    /* aux = [] */
    r = sd_bus_message_open_container(m, 'a', "(sa(sv))");
    if (r < 0)
        goto finish;
    r = sd_bus_message_close_container(m);
    if (r < 0)
        goto finish;

    uint64_t now = monotonic_usec();
    if (now >= deadline)
        goto finish;
    r = sd_bus_call(bus, m, deadline - now, &error, &reply);
    if (r < 0)
        goto finish;

    const char *jp = NULL;
    r = sd_bus_message_read(reply, "o", &jp);
    if (r < 0 || !jp || jp[0] == '\0' || strlen(jp) >= sizeof(ctx.job_path))
        goto finish;
    strcpy(ctx.job_path, jp);

    while (!ctx.done) {
        r = sd_bus_process(bus, NULL);
        if (r < 0)
            break;
        if (ctx.done)
            break;
        if (r > 0)
            continue;
        if (!sd_bus_is_open(bus))
            break;
        now = monotonic_usec();
        if (now >= deadline)
            break;
        r = sd_bus_wait(bus, deadline - now);
        if (r < 0 && r != -EINTR)
            break;
    }

finish:
    sd_bus_error_free(&error);
    sd_bus_message_unref(reply);
    sd_bus_message_unref(m);
    sd_bus_slot_unref(sub_slot);
    sd_bus_slot_unref(job_slot);
    sd_bus_slot_unref(disc_slot);
    sd_bus_close_unref(bus);
    return (ctx.done && ctx.ok) ? 0 : -1;
}

int main(int argc, char **argv) {
    int argi = 1;
    if (argi < argc && strcmp(argv[argi], "--") == 0)
        argi++;
    if (argi >= argc) {
        fprintf(stderr, "usage: cybexos-launch COMMAND [ARG...]\n");
        return 2;
    }
    char **cmd = &argv[argi];
    reset_sigchld();

    char stem[STEM_MAX + 1];
    if (sanitize_stem(cmd[0], stem) == 0)
        exec_direct(cmd);

    char runtime_buf[64];
    const char *runtime = getenv("XDG_RUNTIME_DIR");
    if (!runtime || runtime[0] == '\0') {
        snprintf(runtime_buf, sizeof(runtime_buf), "/run/user/%u", (unsigned)getuid());
        runtime = runtime_buf;
    }

    char sock_path[PATH_MAX];
    int sn = snprintf(sock_path, sizeof(sock_path), "%s/systemd/private", runtime);
    if (sn <= 0 || (size_t)sn >= sizeof(sock_path))
        exec_direct(cmd);

    struct stat st;
    if (stat(sock_path, &st) != 0 || !S_ISSOCK(st.st_mode))
        exec_direct(cmd);

    char suffix[RAND_LEN + 1];
    if (random_suffix(suffix) != 0)
        exec_direct(cmd);

    char unit_name[128];
    int un = snprintf(unit_name, sizeof(unit_name), "app-cybexos-%s-%s.scope", stem, suffix);
    if (un <= 0 || (size_t)un >= sizeof(unit_name))
        exec_direct(cmd);

    char bus_addr[PATH_MAX * 3 + 16];
    if (encode_dbus_unix_address(sock_path, bus_addr, sizeof(bus_addr)) != 0)
        exec_direct(cmd);

    int go_fd[2], exec_fd[2];
    if (pipe2(go_fd, O_CLOEXEC) != 0)
        exec_direct(cmd);
    if (pipe2(exec_fd, O_CLOEXEC) != 0) {
        close(go_fd[0]);
        close(go_fd[1]);
        exec_direct(cmd);
    }

    pid_t child = fork();
    if (child < 0) {
        close(go_fd[0]);
        close(go_fd[1]);
        close(exec_fd[0]);
        close(exec_fd[1]);
        exec_direct(cmd);
    }

    if (child == 0) {
        close(go_fd[1]);
        close(exec_fd[0]);

        char signal_byte = 0;
        ssize_t n;
        do {
            n = read(go_fd[0], &signal_byte, 1);
        } while (n < 0 && errno == EINTR);
        close(go_fd[0]);

        if (n != 1 || signal_byte != 'G')
            _exit(0);

        execvp(cmd[0], cmd);
        int err = errno;
        size_t sent = 0;
        const char *ep = (const char *)&err;
        while (sent < sizeof(err)) {
            ssize_t w = write(exec_fd[1], ep + sent, sizeof(err) - sent);
            if (w < 0) {
                if (errno == EINTR)
                    continue;
                break;
            }
            sent += (size_t)w;
        }
        close(exec_fd[1]);
        _exit(127);
    }

    /* Parent: connect to systemd/private, move child into scope, close bus completely. */
    close(go_fd[0]);
    close(exec_fd[1]);

    if (start_scope_for_pid(bus_addr, unit_name, cmd[0], (uint32_t)child) == 0) {
        (void)write_byte_no_sigpipe(go_fd[1], 'G');
        close(go_fd[1]);

        int child_err = 0;
        size_t got = 0;
        char *ep = (char *)&child_err;
        while (got < sizeof(child_err)) {
            ssize_t n = read(exec_fd[0], ep + got, sizeof(child_err) - got);
            if (n < 0) {
                if (errno == EINTR)
                    continue;
                break;
            }
            if (n == 0)
                break;
            got += (size_t)n;
        }
        close(exec_fd[0]);

        if (got > 0) {
            while (waitpid(child, NULL, 0) < 0 && errno == EINTR) {}
            if (got == sizeof(child_err))
                fprintf(stderr, "cybexos-launch: %s: %s\n", cmd[0], strerror(child_err));
            return 127;
        }
        return 0;
    }

    /* Scope creation failed: release/reap waiting child and run in caller's scope. */
    (void)write_byte_no_sigpipe(go_fd[1], 'F');
    close(go_fd[1]);
    close(exec_fd[0]);
    while (waitpid(child, NULL, 0) < 0 && errno == EINTR) {}

    fprintf(stderr, "cybexos-launch: no scope for %s; starting it in the caller's\n", cmd[0]);
    exec_direct(cmd);
    return 127;
}
