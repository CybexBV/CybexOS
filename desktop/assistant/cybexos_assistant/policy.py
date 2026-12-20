"""What the agent may do without asking, and the file snapshots behind Undo.

Every permission prompt from either agent reaches decide_tool(),
decide_command() or decide_edit(). They are pure apart from reading the
lifecycle status for an apply card and the installation's base, so the table
in docs/assistant.md is tested here rather than through a model.

The base (release.json's "base": nixos or arch) decides which system files
are vendor files and which package tools change the system behind the
updater's back. Every decision takes it as BASE; None reads release.json.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shlex

from . import shell, steps


READ_ONLY_TOOLS = frozenset({
    "Read", "Glob", "Grep", "LS", "NotebookRead", "WebSearch", "WebFetch",
    "TodoWrite", "Task", "Agent", "Skill", "ToolSearch", "BashOutput",
    "KillShell", "KillBash", "ExitPlanMode",
})
EDIT_TOOLS = {"Edit": "file_path", "Write": "file_path", "MultiEdit": "file_path",
              "NotebookEdit": "notebook_path"}
VENDOR_PREFIXES = ("/nix/store", "/etc/cybexos", "/run/current-system", "/etc/static")
# Arch Linux: the packaged system, Cybex OS's own files and the boot partition.
ARCH_VENDOR_PREFIXES = ("/usr/lib", "/usr/share/cybexos", "/efi")
# The machine's own declaration on Arch (docs/arch.md), staged with
# `cybex update stage local` like /etc/nixos/local on NixOS.
ARCH_MACHINE = "/etc/cybexos/machine.json"
RELEASE = "/etc/cybexos/release.json"
PERSONAL_PREFIXES = (".config/cybexos", ".local/share/cybexos/plugins")
TRUSTED_BIN = ("/run/current-system/sw/bin/", "/etc/profiles/per-user/", "/usr/bin/", "/bin/")

VENDOR_MESSAGE = ("Vendor files are read-only. Personal changes belong in ~/.config/cybexos, "
                  "a personal plugin under ~/.local/share/cybexos/plugins, or /etc/nixos/local "
                  "staged with cybex update stage local.")
ADMIN_MESSAGE = ("The assistant does not run commands as administrator. Stage apps with "
                 "cybex apps install --json APP or cybex apps remove --json --source nix APP, "
                 "and other system changes with cybex update stage local; the person reviews and "
                 "authenticates the staged change.")
FLATHUB_MESSAGE = ("This command changes Flathub apps at once, without the person's review or Undo. "
                   "Install or remove a Flathub app with the flatpak_install or flatpak_remove "
                   "tool. Stage a NixOS app with cybex apps install --json --source nix APP or "
                   "cybex apps remove --json --source nix APP.")
REBUILD_MESSAGE = ("Cybex OS applies only reviewed changes. Use cybex update stage local, then request "
                   "cybex update apply TRANSACTION REVIEW_TOKEN instead of nixos-rebuild.")
POWER_MESSAGE = ("The assistant never restarts, suspends or powers off the computer. Tell the "
                 "person what is needed so they can do it when they are ready.")
NESTED_MESSAGE = ("This command nests substitutions too deeply for the assistant to check. Write it "
                  "more plainly.")
STDIN_MESSAGE = ("This shell runs a script read from its input or from another command, which "
                 "can't be checked first. Run the commands themselves instead.")
RECOVERY_MESSAGE = ("Rollback, boot confirmation and retrying a failed deployment are the "
                    "person's decision. Explain the command instead of running it.")
PACKAGES_MESSAGE = ("Cybex OS on Arch Linux changes packages only through checked system updates, never with "
                    "pacman, makepkg or an AUR helper. Stage apps with cybex apps install --json --source arch APP "
                    "or cybex apps remove --json --source arch APP, updates with cybex update stage both, and free "
                    "space with cybex cleanup; the person reviews and authenticates the change.")
BOOT_MESSAGE = ("The boot loader and the system snapshots belong to Cybex OS's updater. Use cybex update to "
                "install updates and cybex cleanup to remove old snapshots; restoring a previous version is the "
                "person's decision.")
# The same refusals in Arch Linux's words: its own source and machine.json.
ARCH_MESSAGES = {
    VENDOR_MESSAGE: ("Vendor files are read-only. Personal changes belong in ~/.config/cybexos, a personal "
                     "plugin under ~/.local/share/cybexos/plugins, or /etc/cybexos/machine.json staged with "
                     "cybex update stage local."),
    ADMIN_MESSAGE: ("The assistant does not run commands as administrator. Stage apps with "
                    "cybex apps install --json --source arch APP or cybex apps remove --json --source arch APP, "
                    "and other system changes in /etc/cybexos/machine.json with cybex update stage local; the "
                    "person reviews and authenticates the staged change."),
    FLATHUB_MESSAGE: ("This command changes Flathub apps at once, without the person's review or Undo. "
                      "Install or remove a Flathub app with the flatpak_install or flatpak_remove tool. Stage an "
                      "Arch Linux app with cybex apps install --json --source arch APP or "
                      "cybex apps remove --json --source arch APP."),
}

ADMIN_COMMANDS = {"sudo", "doas", "pkexec", "su", "run0"}
# Arch Linux: building packages and AUR helpers install outside the updater.
PACKAGE_BUILDERS = {"makepkg", "yay", "paru", "pikaur", "trizen", "aura", "pamac"}
BOOT_COMMANDS = {"grub-install", "grub-mkconfig", "grub-mkstandalone"}
# pacman's operations (-Q, --query) and the sync options that only read the
# sync databases (-Si, -Ss, -Sl, -Sg, quiet and verbose).
PACMAN_OPERATIONS = {"--database": "D", "--files": "F", "--query": "Q", "--remove": "R", "--sync": "S",
                     "--deptest": "T", "--upgrade": "U", "--version": "V", "--help": "h"}
PACMAN_CHANGES = set("SRUD")
PACMAN_SYNC_READS = set("islgqv")
PACMAN_SYNC_READS_LONG = {"--info", "--search", "--list", "--groups", "--quiet", "--verbose"}
POWER_COMMANDS = {"reboot", "poweroff", "shutdown", "halt", "kexec"}
POWER_VERBS = {"reboot", "poweroff", "halt", "suspend", "hibernate", "hybrid-sleep",
               "suspend-then-hibernate", "kexec", "soft-reboot"}

SIMPLE_READ = {
    "ls", "cat", "head", "tail", "grep", "egrep", "fgrep", "rg", "fd", "find", "jq", "yq",
    "stat", "file", "wc", "which", "type", "uname", "id", "whoami", "date", "df", "du",
    "free", "lsblk", "lscpu", "lspci", "lsusb", "uptime", "readlink",
    "realpath", "basename", "dirname", "sort", "uniq", "cut", "tr", "column", "diff",
    "sha256sum", "md5sum", "pwd", "echo", "printf", "tree", "hostname", "groups",
    "locale", "nproc", "command", "cd", "test", "true",
}
FIND_ACTIONS = {"-exec", "-execdir", "-ok", "-okdir", "-delete", "-fprint", "-fprint0",
                "-fprintf", "-fls"}
GIT_READ = {"status", "log", "diff", "show", "rev-parse", "ls-files", "blame", "describe",
            "shortlog"}
HYPR_READ = {"monitors", "clients", "workspaces", "activeworkspace", "activewindow",
             "devices", "binds", "layers", "getoption", "version", "systeminfo",
             "cursorpos", "splash", "workspacerules", "layouts", "animations", "globalshortcuts",
             "configerrors"}
SYSTEMCTL_READ = {"status", "is-active", "is-enabled", "is-failed", "list-units",
                  "list-timers", "list-unit-files", "list-sockets", "list-dependencies",
                  "show", "cat", "show-environment"}
SYSTEMCTL_VALUE_OPTIONS = {"-t", "--type", "--state", "-n", "--lines", "-p", "--property",
                           "-o", "--output"}
# --cursor-file (also abbreviated, --cursor-f) writes the last cursor to a file.
JOURNAL_WRITES = ("--vacuum", "--rotate", "--flush", "--sync", "--relinquish-var",
                  "--smart-relinquish-var", "--setup-keys", "--update-catalog", "--cursor-")
STAGE_SCOPES = {"local", "upstream", "cybexos", "both", "firmware"}
# `cybex apps install|remove` (lifecycle/cybexos/cli.py): app names, and
# Flathub ids for --source flathub.
APP_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._+-]{0,199}$")
# lifecycle/cybexos/flathub.py's APP_ID: what `cybex apps install` takes
# from Flathub under the auto source.
FLATHUB_ID = re.compile(r"[A-Za-z][A-Za-z0-9_-]*(?:\.[A-Za-z0-9_-]+){2,}")
APP_SOURCES = ("auto", "nix", "flathub")
# Arch Linux names its packaged source "arch"; "nix" stays its alias there.
ARCH_APP_SOURCES = APP_SOURCES + ("arch",)
NATIVE_SOURCES = ("nix", "arch")
# Flatpak's own verbs that install or remove apps (remove is uninstall's alias).
FLATPAK_CHANGES = {"install", "uninstall", "remove"}
SHELLS = {"bash", "sh", "zsh", "dash", "fish", "ksh", "mksh"}
# How deep the refusals follow command lines handed on (bash -c, eval, flock
# -c); a line nested deeper is refused.
MAX_NESTING = 8
# A script path that is a shell's input or a file descriptor (bash /dev/stdin).
STDIN_SCRIPT = re.compile(r"/dev/stdin|/dev/fd/\d+|/proc/[^/]+/fd/\d+")
# The POSIX shells' short options that take the next word (-o NAME, -O NAME,
# mksh -T TTY, ksh -R FILE; counting one too many only makes a script read
# as standard input), and bash's long ones.
SHELL_VALUE_LETTERS = set("oORT")
SHELL_VALUE_LONG = ("--rcfile", "--init-file")
# fish's options that take a value (also attached, -cCMD, --command=CMD),
# and those whose value is a command line it runs: -c, and -C before its
# script, its input or an interactive session.
FISH_VALUE_LETTERS = set("cCpdfDo")
FISH_VALUE_LONG = ("--command", "--init-command", "--debug", "--debug-output",
                   "--debug-stack-frames", "--features", "--profile", "--profile-startup")
FISH_COMMAND_LONG = ("--command", "--init-command")
# Redirections that cannot write anything a person would miss.
SAFE_REDIRECT = re.compile(r"(?<!\S)(?:[12]?>\s*/dev/null|2>&1)(?!\S)")
HOME_VARIABLE = re.compile(r"^\$(?:HOME|\{HOME\})(?:/|$)")
OPERATORS = set(";&|<>()")
SHELL_KEYWORDS = {"if", "then", "elif", "else", "while", "until", "do", "{", "!", "time"}
MAX_DIFF = 6000
MAX_CHANGES = 16000


class Decision:
    """allow, deny or ask; ask carries the card the person sees."""

    def __init__(self, action, message="", card=None, step="", paths=(), key=None, always=False,
                 changes=False, step_kind=""):
        self.action = action
        # Asks even under Always allow (a desktop tool that could lose work).
        self.always = always
        # Allowed, but changes something (a desktop tool): not for a look-only question.
        self.changes = changes
        self.message = message
        self.card = card
        self.step = step
        # The step's kind for the shell to show (steps.KINDS); "" keeps the current one.
        self.step_kind = step_kind
        self.paths = list(paths)
        # What an "always" answer remembers for the rest of the conversation.
        self.key = key

    def __repr__(self):
        return f"Decision({self.action!r}, {self.message or self.step or ''!r})"


def allow(step="", paths=(), step_kind=""):
    return Decision("allow", step=step, paths=paths, step_kind=step_kind)


def deny(message):
    return Decision("deny", message=message)


def ask(card, key=None, paths=()):
    return Decision("ask", card=card, key=key, paths=paths)


def clip(text, limit):
    text = str(text)
    return text if len(text) <= limit else text[:limit - 1] + "…"


# ---- paths -----------------------------------------------------------------

def expand(path, home):
    path = str(path)
    if path == "~" or path.startswith("~/"):
        path = str(home) + path[1:]
    if not os.path.isabs(path):
        path = os.path.join(str(home), path)
    return os.path.normpath(path)


def under(path, prefix):
    prefix = prefix.rstrip("/")
    return path == prefix or path.startswith(prefix + "/")


def display(path, home):
    home = str(home).rstrip("/")
    return "~" + path[len(home):] if under(path, home) else path


def os_base(release=None):
    """The installation's base from release.json: "arch" or "nixos", also
    when the file is missing or names neither. CYBEXOS_RELEASE_FILE points
    at another file (tests, a staged root)."""
    path = release or os.environ.get("CYBEXOS_RELEASE_FILE") or RELEASE
    return "arch" if read_json(path).get("base") == "arch" else "nixos"


def worded(message, base):
    """A refusal in BASE's words."""
    return ARCH_MESSAGES.get(message, message) if base == "arch" else message


def vendor(path, base=None):
    base = base or os_base()
    prefixes = VENDOR_PREFIXES + (ARCH_VENDOR_PREFIXES if base == "arch" else ())
    real = os.path.realpath(path)
    if base == "arch" and ARCH_MACHINE in (path, real):
        return False
    return any(under(candidate, prefix) for candidate in (path, real) for prefix in prefixes)


def personal(path, home):
    # The write lands where the path resolves: a link out of the personal
    # directories (a dotfile manager's link to ~/.bashrc) is an ordinary edit.
    def inside(candidate, base):
        return any(under(candidate, os.path.join(base, prefix)) for prefix in PERSONAL_PREFIXES)
    return inside(path, str(home)) and inside(os.path.realpath(path), os.path.realpath(str(home)))


def decide_edit(paths, home, diff="", reason="", base=None):
    """One edit (Claude) or one patch of several files (Codex)."""
    base = base or os_base()
    expanded = [expand(path, home) for path in paths if isinstance(path, str) and path]
    if not expanded:
        return ask({"kind": "edit", "title": "Edit a file", "detail": reason or "", "diff": clip(diff, MAX_DIFF)})
    if any(vendor(path, base) for path in expanded):
        return deny(worded(VENDOR_MESSAGE, base))
    if all(personal(path, home) for path in expanded):
        return allow(paths=expanded)
    shown = [display(path, home) for path in expanded]
    title = ("Edit " + os.path.basename(expanded[0])) if len(expanded) == 1 else f"Edit {len(expanded)} files"
    card = {"kind": "edit", "title": title, "detail": reason or "\n".join(shown[:8]),
            "path": shown[0], "diff": clip(diff, MAX_DIFF)}
    return ask(card, key=("edit", tuple(sorted(expanded))), paths=expanded)


def edit_preview(tool, tool_input):
    def lines(prefix, text):
        return "\n".join(prefix + line for line in str(text).splitlines()[:40])
    if tool == "Edit":
        return lines("- ", tool_input.get("old_string", "")) + "\n" + lines("+ ", tool_input.get("new_string", ""))
    if tool == "MultiEdit":
        parts = []
        for edit in (tool_input.get("edits") or [])[:6]:
            if isinstance(edit, dict):
                parts.append(lines("- ", edit.get("old_string", "")) + "\n" + lines("+ ", edit.get("new_string", "")))
        return "\n…\n".join(parts)
    if tool == "Write":
        return lines("+ ", tool_input.get("content", ""))
    if tool == "NotebookEdit":
        return lines("+ ", tool_input.get("new_source", ""))
    return ""


# ---- commands --------------------------------------------------------------

def tokens(command):
    lexer = shlex.shlex(command, posix=True, punctuation_chars=";&|<>()")
    lexer.whitespace_split = True
    lexer.commenters = ""
    return list(lexer)


def operator(token):
    return bool(token) and all(character in OPERATORS for character in token)


def commands_in(command):
    """Every command's word list in a command line (shell.commands). A line
    the shell couldn't read (an open quote) stops it there, so the lines
    before it are read on their own; None for a single such line."""
    try:
        return shell.commands(command)
    except shell.Unreadable:
        lines = command.splitlines()
        if len(lines) < 2:
            return None
        return [argv for line in lines for argv in (commands_in(line) or [])]


def segments(command):
    """commands_in, or None also when substitutions nest too deeply."""
    try:
        return commands_in(command)
    except shell.TooDeep:
        return None


def command_list(command):
    """Pipelines joined by ;, && or ||, each a list of stages; None otherwise.

    Anything else a shell would interpret (redirection, background jobs,
    subshells, substitution) makes the line not simple.
    """
    if any(character in command for character in "`\n\r") or "$(" in command:
        return None
    try:
        words = tokens(SAFE_REDIRECT.sub(" ", command))
    except ValueError:
        return None
    pipelines = [[[]]]
    for token in words:
        if token == "|":
            pipelines[-1].append([])
        elif token in (";", "&&", "||"):
            pipelines.append([[]])
        elif operator(token):
            return None
        else:
            pipelines[-1][-1].append(token)
    if pipelines[-1] == [[]] and len(pipelines) > 1:
        pipelines.pop()
    return pipelines if all(all(stages) for stages in pipelines) else None


def program(argv):
    """The executable's name, or "" for a path outside the system profile."""
    name = argv[0]
    if "/" in name:
        if not name.startswith(TRUSTED_BIN):
            return ""
        name = os.path.basename(name)
    return name


def refusals(command, depth=0, fed=False, base="nixos"):
    """The refusal for any command in a command line, every pipeline stage,
    chained command, subshell, substitution and shell -c script; "" if none.
    FED: the line's input is fed to it, so a shell in it may read a script."""
    try:
        found = commands_in(command)
    except shell.TooDeep:
        return NESTED_MESSAGE
    for argv in found or []:
        message = refusal(argv, depth, fed or getattr(argv, "fed", False), base)
        if message:
            return message
    return ""


def nested_refusals(lines, depth, fed, base="nixos"):
    """refusals() of the command lines a command hands on (bash -c, eval)."""
    for line in lines:
        if depth >= MAX_NESTING:
            return NESTED_MESSAGE
        message = refusals(line, depth + 1, fed, base)
        if message:
            return message
    return ""


def names_option(flag, options):
    """Whether long FLAG is one of OPTIONS or a getopt abbreviation of one."""
    return len(flag) > 2 and any(option.startswith(flag) for option in options)


def shell_call(name, args):
    """How shell NAME runs ARGS: the command lines it runs (-c, fish's -C;
    every word after -c too, since a refusal is cheap to be wrong about), its
    script word, and whether it reads its script from standard input (no
    -c and no script, or -s)."""
    fish = name == "fish"
    lines, command_mode, stdin_mode = [], False, False
    index = 0
    while index < len(args):
        word = args[index]
        index += 1
        if word in ("--", "-"):
            break
        if word.startswith("--"):
            flag, has_value, value = word.partition("=")
            runs = names_option(flag, FISH_COMMAND_LONG if fish else ("--command",))
            if runs or names_option(flag, FISH_VALUE_LONG if fish else SHELL_VALUE_LONG):
                if not has_value:
                    value = args[index] if index < len(args) else ""
                    index += 1
            if runs:
                lines.append(value)
                command_mode = command_mode or "--command".startswith(flag)
            continue
        if word[:1] in "-+" and len(word) > 1:
            letters = word[1:]
            for position, letter in enumerate(letters):
                rest = letters[position + 1:]
                if fish and letter in FISH_VALUE_LETTERS:
                    if not rest:
                        rest = args[index] if index < len(args) else ""
                        index += 1
                    if letter in "cC":
                        lines.append(rest)
                    command_mode = command_mode or letter == "c"
                    break
                if fish:
                    continue
                if letter == "c":
                    command_mode = True
                elif letter == "s":
                    stdin_mode = True
                elif letter in SHELL_VALUE_LETTERS:
                    # Its value is the rest of the word, or the next one.
                    index += 0 if rest else 1
                    break
            continue
        index -= 1
        break
    positionals = args[index:]
    if command_mode:
        return lines + positionals, None, False
    script = None if stdin_mode or not positionals else positionals[0]
    return lines, script, script is None


# Commands that run the rest of their words as a command (`nohup sudo …`):
# how many words before it are the wrapper's own (timeout's duration, flock's
# file), and its options that take the next word as their value.
WRAPPERS = {
    "command": (0, set()), "builtin": (0, set()), "exec": (0, {"-a"}), "nohup": (0, set()),
    "nice": (0, {"-n", "--adjustment"}), "setsid": (0, set()),
    "ionice": (0, {"-c", "--class", "-n", "--classdata"}),
    "stdbuf": (0, {"-i", "-o", "-e", "--input", "--output", "--error"}),
    "timeout": (1, {"-k", "--kill-after", "-s", "--signal"}),
    "xargs": (0, {"-a", "--arg-file", "-d", "--delimiter", "-E", "-I", "-L", "--max-lines", "-n",
                  "--max-args", "-P", "--max-procs", "-s", "--max-chars", "--process-slot-var"}),
    "flock": (1, {"-w", "--timeout", "-E", "--conflict-exit-code"}),
    "chrt": (1, set()), "taskset": (1, set()),
    "systemd-run": (0, {"-u", "--unit", "-p", "--property", "-E", "--setenv", "--description", "--slice",
                        "--uid", "--gid", "--nice", "-M", "--machine", "-H", "--host", "--working-directory",
                        "--on-active", "--on-boot", "--on-startup", "--on-unit-active", "--on-unit-inactive",
                        "--on-calendar", "--timer-property", "--path-property", "--socket-property"}),
    "busybox": (0, set()),
}
# Shells that take their command line as one string: eval, and watch's command.
JOINED = {"eval", "watch"}
# -d/--differences takes its value only attached (-d=permanent), so the next
# word is the command.
WATCH_VALUE_OPTIONS = {"-n", "--interval", "-q", "--equexit", "-s", "--shell"}
SYSTEMCTL_POWER_JOBS = {"start", "restart", "try-restart", "reload-or-restart", "try-reload-or-restart", "isolate"}
POWER_TARGETS = {verb + ".target" for verb in POWER_VERBS} | {"ctrl-alt-del.target"}


def wrapped(name, args):
    """The command a wrapper (WRAPPERS) runs, or None when it runs none
    (`command -v sudo` only looks it up)."""
    positionals, values = WRAPPERS[name]
    args = list(args)
    while args and args[0].startswith("-") and args[0] != "-":
        option = args.pop(0)
        if option == "--":
            break
        if name == "command" and option in ("-v", "-V"):
            return None
        if option in values and args:
            args.pop(0)
    return args[positionals:]


def joined(name, args):
    """The command line eval or watch hands a shell."""
    args = list(args)
    if name == "watch":
        while args and args[0].startswith("-"):
            option = args.pop(0)
            if option == "--":
                break
            if option in WATCH_VALUE_OPTIONS and args:
                args.pop(0)
    return " ".join(args)


def refusal(argv, depth=0, fed=False, base="nixos"):
    words = list(argv)
    # Assignments, env with its options, and the shell's own words before a
    # command (if, then, do, a group's {, !, time).
    while True:
        words = steps.unwrapped(words)
        if not words or words[0] not in SHELL_KEYWORDS:
            break
        words.pop(0)
    if not words:
        return ""
    name = os.path.basename(words[0])
    if name in WRAPPERS:
        # The wrapped command is always shorter, so no depth limit is needed:
        # `nohup nohup nohup nohup sudo …` is read to its end.
        command = wrapped(name, words[1:])
        message = refusal(command, depth, fed, base) if command else ""
        if message:
            return message
    if name in JOINED:
        message = nested_refusals([joined(name, words[1:])], depth, fed, base)
        if message:
            return message
    if name == "flock":
        # flock FILE -c COMMAND hands COMMAND to a shell.
        scripts = [script for option, script in zip(words[1:], words[2:], strict=False)
                   if option in ("-c", "--command")]
        message = nested_refusals(scripts, depth, fed, base)
        if message:
            return message
    if name in SHELLS:
        lines, script, reads_input = shell_call(name, words[1:])
        message = nested_refusals(lines, depth, fed, base)
        if message:
            return message
        # `echo reboot | bash`, `bash <<< TEXT`, `bash /dev/stdin`, `bash <(curl …)`.
        if (fed and reads_input) or (script is not None and STDIN_SCRIPT.fullmatch(script)) \
                or any(shell.PROCESS in word for word in words[1:]):
            return STDIN_MESSAGE
    if name in ("source", ".") and len(words) > 1:
        script = words[2] if words[1] == "--" and len(words) > 2 else words[1]
        if STDIN_SCRIPT.fullmatch(script) or shell.PROCESS in script:
            return STDIN_MESSAGE
    if name in ADMIN_COMMANDS:
        return ADMIN_MESSAGE
    if name == "nixos-rebuild":
        return REBUILD_MESSAGE
    if name in POWER_COMMANDS:
        return POWER_MESSAGE
    verbs = [word for word in words[1:] if not word.startswith("-")]
    if name in ("systemctl", "loginctl") and verbs and verbs[0] in POWER_VERBS:
        return POWER_MESSAGE
    # Starting a power target reboots or suspends as its verb would.
    if name == "systemctl" and verbs and verbs[0] in SYSTEMCTL_POWER_JOBS \
            and any(unit in POWER_TARGETS for unit in verbs[1:]):
        return POWER_MESSAGE
    if name == "cybex" and verbs[:1] == ["update"] and len(verbs) > 1 \
            and verbs[1] in ("rollback", "confirm", "retry-failed"):
        return RECOVERY_MESSAGE
    if name == "cybex" and (may_touch_flathub(app_change(words[1:], base)) or flathub_change(verbs)):
        return FLATHUB_MESSAGE
    if name == "flatpak" and verbs[:1] and verbs[0] in FLATPAK_CHANGES:
        return FLATHUB_MESSAGE
    if base == "arch":
        return arch_refusal(name, words[1:], verbs)
    return ""


def arch_refusal(name, args, verbs):
    """Arch Linux's package and boot tools, which would change the running
    system behind the updater's back (docs/arch.md)."""
    if name in PACKAGE_BUILDERS:
        return PACKAGES_MESSAGE
    # -F and -T only read; a line with no or several operations does nothing.
    if name == "pacman" and pacman_operation(args) in PACMAN_CHANGES and not pacman_read_only(args):
        return PACKAGES_MESSAGE
    if name in BOOT_COMMANDS:
        return BOOT_MESSAGE
    # btrfs takes unique prefixes: `btrfs sub del`, `btrfs su set`.
    if name == "btrfs" and len(verbs) > 1 and len(verbs[0]) > 1 and "subvolume".startswith(verbs[0]) \
            and ("delete".startswith(verbs[1]) or len(verbs[1]) > 1 and "set-default".startswith(verbs[1])):
        return BOOT_MESSAGE
    return ""


def pacman_operation(args):
    """pacman's operation letter (Q, S, R…); "" for none or several."""
    found = set()
    for arg in args:
        if arg == "--":
            break
        if arg.startswith("--"):
            # getopt takes abbreviations (--rem): count every operation one may name.
            flag = arg.split("=", 1)[0]
            found.update(letter for option, letter in PACMAN_OPERATIONS.items()
                         if option == flag or len(flag) > 3 and option.startswith(flag))
        elif arg.startswith("-") and len(arg) > 1:
            found.update(letter for letter in arg[1:] if letter.isupper())
    return found.pop() if len(found) == 1 else ""


def pacman_read_only(args):
    """pacman -Q… (the local database) and -Si, -Ss, -Sl, -Sg (the sync
    databases) and -T, which change nothing; -V and --help only print."""
    operation = pacman_operation(args)
    if operation in ("Q", "T", "V", "h"):
        return True
    if operation != "S":
        return False
    letters = {letter for arg in args if arg.startswith("-") and not arg.startswith("--")
               for letter in arg[1:] if not letter.isupper()}
    longs = {arg.split("=", 1)[0] for arg in args if arg.startswith("--") and arg != "--"} - {"--sync"}
    return bool(letters | longs) and letters <= PACMAN_SYNC_READS and longs <= PACMAN_SYNC_READS_LONG \
        and bool(letters & set("islg") or longs & {"--info", "--search", "--list", "--groups"})


def flathub_change(verbs):
    """Whether `cybex software flathub …` installs, removes or updates apps
    (what Software and the flatpak tools run), or a shell expansion hides
    which it does."""
    if verbs[:2] != ["software", "flathub"] or len(verbs) < 3:
        return False
    return verbs[2] in ("install", "remove", "update") or bool(EXPANSIONS & set(verbs[2]))


def short_flags(args, letters):
    return any(arg.startswith("-") and not arg.startswith("--") and any(letter in arg[1:] for letter in letters)
               for arg in args)


def git_read_only(args):
    args = list(args)
    while args and args[0] in ("-C", "--no-pager", "-P"):
        args = args[2:] if args[0] == "-C" else args[1:]
    if not args or args[0].startswith("-"):
        return False
    verb, rest = args[0], args[1:]
    if any(arg.startswith("--output") or arg in ("--ext-diff", "-c") for arg in rest):
        return False
    if verb in GIT_READ:
        return True
    if verb == "branch":
        return all(arg in ("-a", "-r", "-v", "-vv", "--list", "--all", "--remotes", "--show-current") for arg in rest)
    if verb == "remote":
        return all(arg in ("-v", "--verbose") for arg in rest)
    return False


def hyprctl_read_only(args):
    args = list(args)
    while args and args[0].startswith("-"):
        if args[0] in ("-j", "--json"):
            args = args[1:]
        elif args[0] in ("-i", "--instance") and len(args) > 1:
            args = args[2:]
        else:
            return False
    return bool(args) and args[0] in HYPR_READ


def systemctl_read_only(args):
    args = list(args)
    while args and args[0].startswith("-"):
        option = args[0]
        if option in ("-H", "--host", "-M", "--machine") or option.startswith(("--host=", "--machine=")):
            return False
        args = args[2:] if option in SYSTEMCTL_VALUE_OPTIONS else args[1:]
    return bool(args) and args[0] in SYSTEMCTL_READ


def cybex_read_only(args):
    verbs = [arg for arg in args if arg != "--json"]
    if verbs in (["version"], ["status"], ["hardware"], ["doctor"], ["region"]):
        return True
    if verbs[:1] == ["update"] and verbs[1:] in (["channel"], ["automatic"]):
        return True
    head = verbs[:2]
    return (head[:1] == ["update"] and head[1:] in (["status"], ["check"], ["history"], ["log"])
            or head[:1] == ["software"] and head[1:] in (["list"], ["catalogue"], ["search"], ["check"], ["request"])
            or verbs[:2] == ["software", "flathub"] and verbs[2:3] in (["status"], ["search"], ["app"], ["updates"])
            or head[:1] == ["apps"] and head[1:] in (["list"], ["search"], ["info"], ["updates"])
            or head == ["cleanup", "status"]
            or head[:1] == ["region"] and head[1:] in (["status"], ["timezones"], ["locales"])
            or head in (["plugin", "list"], ["shell", "status"], ["theme", "list"])
            or head[:1] == ["agent"] and head[1:] in (["list"], ["get"])
            or head[:1] == ["maintenance"] and head[1:] in (["status"], ["request"])
            or head[:1] == ["assistant"] and head[1:] == ["status"])


def abbreviates(word, option, shortest):
    """Whether WORD names the long OPTION or a getopt abbreviation of it at
    least SHORTEST characters long (with or without =VALUE)."""
    flag = word.split("=", 1)[0]
    return len(flag) >= shortest and flag.startswith("--") and option.startswith(flag)


def read_only(argv, base="nixos"):
    name = program(argv)
    args = argv[1:]
    if not name or any("$" in word and not HOME_VARIABLE.match(word) for word in argv):
        return False
    if name in SIMPLE_READ:
        if name == "find":
            return not any(arg in FIND_ACTIONS for arg in args)
        if name == "fd":
            return not any(arg in ("--exec", "--exec-batch") or arg.startswith(("--exec=", "--exec-batch="))
                           for arg in args) and not short_flags(args, "xX")
        if name == "rg":
            return not any(arg == "--pre" or arg.startswith("--pre=") for arg in args)
        if name == "sort":
            # GNU sort takes unique abbreviations: --out=FILE writes FILE, and
            # --compress-program runs a program on the data.
            return not any(abbreviates(arg, "--output", 3) or abbreviates(arg, "--compress-program", 4)
                           for arg in args) and not short_flags(args, "o")
        if name == "file":
            return not any(abbreviates(arg, "--compile", 4) for arg in args) and not short_flags(args, "C")
        if name == "uniq":
            return len([arg for arg in args if not arg.startswith("-")]) <= 1
        if name == "tree":
            return "-o" not in args
        if name == "yq":
            return not any(arg.startswith("--inplace") for arg in args) and not short_flags(args, "i")
        if name == "date":
            return not any(arg.startswith("--set") for arg in args) and not short_flags(args, "s")
        if name == "hostname":
            return all(arg.startswith("-") for arg in args)
        if name == "command":
            return args[:1] == ["-v"]
        return True
    if name == "git":
        return git_read_only(args)
    if name == "hyprctl":
        return hyprctl_read_only(args)
    if name == "cybex":
        return cybex_read_only(args)
    if name == "systemctl":
        return systemctl_read_only(args)
    if name == "journalctl":
        return not any(arg.startswith(JOURNAL_WRITES) for arg in args)
    # Evaluation is not reading: an expression can read the environment,
    # fetch from the network and build through import-from-derivation.
    if name == "nix":
        return args == ["--version"]
    if name == "pacman" and base == "arch":
        return pacman_read_only(args)
    return False


def read_json(path):
    try:
        value = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError):
        return {}
    return value if isinstance(value, dict) else {}


def apply_card(command, transaction, status_path):
    status = read_json(status_path) if status_path else {}
    same = status.get("transaction") == transaction
    detail = (status.get("phase") if same else "") or \
        "Review the package changes, then authenticate as administrator to apply them."
    return {"kind": "apply", "title": "Apply the staged change", "detail": clip(detail, 400),
            "command": command, "transaction": transaction,
            "changes": clip(status.get("changes", ""), MAX_CHANGES) if same else "",
            "ready": bool(same and status.get("state") == "ready")}


UNREADABLE = "unreadable"
# Shell expansions: the policy can't know the words they make.
EXPANSIONS = set("$`*?[]{}\\")


def long_option(word, names):
    """The long option NAMES holds that WORD names or abbreviates, the way
    argparse reads it; "" for none or more than one."""
    flag = word.split("=", 1)[0]
    if flag == "--" or not flag.startswith("--"):
        return ""
    if flag in names:
        return flag
    found = [name for name in names if name.startswith(flag)]
    return found[0] if len(found) == 1 else ""


def app_change(args, base="nixos"):
    """`cybex [--json] apps [--json] install|remove …`, read the way
    lifecycle/cybexos/cli.py's argparse reads it (options anywhere, unique
    abbreviations, --source=S, -- before names, names with spaces): (verb,
    source, names, json, yes). None for any other command, and for one that
    only prints help or that argparse turns away, so nothing runs (an unknown
    option, a missing name or --source value, a source it doesn't offer).
    UNREADABLE when a shell expansion leaves the words unknown."""
    words, json_mode, apps, verb = list(args), False, False, ""
    while words and not verb:
        word = words.pop(0)
        if EXPANSIONS & set(word) or word == "--":
            return UNREADABLE
        if word.startswith("-") and word != "-":
            # cybex's own -h and -V print and stop; anything else fails.
            if long_option(word, ("--json",)) == "--json" and "=" not in word:
                json_mode = True
            else:
                return None
        elif not apps and word == "apps":
            apps = True
        elif apps and word in ("install", "remove"):
            verb = word
        else:
            return None
    if not verb:
        return None
    if any(EXPANSIONS & set(word) for word in words):
        return UNREADABLE
    source, names, yes = "auto", [], False
    while words:
        word = words.pop(0)
        if word == "--":
            names.extend(words)
            break
        if not word.startswith("-") or word == "-":
            names.append(word)
        elif word.startswith("--"):
            option = long_option(word, ("--json", "--source", "--yes", "--help"))
            value = word.split("=", 1)[1] if "=" in word else None
            if option == "--source":
                if value is None:
                    if not words:
                        return None
                    value = words.pop(0)
                source = value
            elif option in ("--json", "--yes") and value is None:
                json_mode = json_mode or option == "--json"
                yes = yes or option == "--yes"
            else:
                return None
        elif set(word[1:]) == {"y"}:
            yes = True
        else:
            return None
    if source not in (ARCH_APP_SOURCES if base == "arch" else APP_SOURCES) or not names:
        return None
    return verb, source, names, json_mode, yes


def stages_for_nixos(verb, source, names):
    """Whether `cybex apps VERB` certainly stages a NixOS change, the way
    lifecycle/cybexos/cli_flows.py resolves it. An install with the auto
    source takes a Flathub ID from Flathub; a removal with it may match an
    installed Flathub app by ID or by display name, so only --source nix is
    sure. Arch Linux's packaged source stages the same way."""
    if source in NATIVE_SOURCES:
        return True
    return verb == "install" and source == "auto" and not any(FLATHUB_ID.fullmatch(name) for name in names)


def may_touch_flathub(change):
    """Whether an app_change() result may install or remove a Flathub app."""
    if change is None:
        return False
    return change == UNREADABLE or not stages_for_nixos(*change[:3])


def decide_command(command, home=None, status_path=None, depth=0, base=None):
    if not isinstance(command, str) or not command.strip():
        return ask({"kind": "command", "title": "Run a command", "detail": "", "command": ""})
    base = base or os_base()
    command = command.strip()
    message = refusals(command, base=base)
    if message:
        return deny(worded(message, base))
    pipelines = command_list(command)
    if pipelines is not None and len(pipelines) == 1 and len(pipelines[0]) == 1:
        argv = pipelines[0][0]
        name = program(argv)
        if name in SHELLS and len(argv) == 3 and argv[1] in ("-c", "-lc", "-cl", "-ec", "-ce") and depth < 3:
            inner = decide_command(argv[2], home, status_path, depth + 1, base)
            if inner.action != "ask":
                return inner
        if name == "cybex":
            verbs = [arg for arg in argv[1:] if arg != "--json"]
            # Only a configuration change asks for the password; an update
            # from its trusted sources prepares at once (docs/updates.md).
            if verbs[:2] == ["update", "stage"] and len(verbs) == 3 and verbs[2] in STAGE_SCOPES:
                return allow(step="Waiting for administrator authentication" if verbs[2] == "local"
                             else "Preparing the update", step_kind="install")
            if verbs[:2] == ["software", "stage"] and len(verbs) == 3:
                return allow(step="Waiting for administrator authentication", step_kind="install")
            # refusals() turned away anything that may touch Flathub.
            change = app_change(argv[1:], base)
            if change not in (None, UNREADABLE):
                verb, source, names, json_mode, yes = change
                if json_mode and not yes and all(APP_NAME.fullmatch(name) for name in names) \
                        and stages_for_nixos(verb, source, names):
                    return allow(step="Waiting for administrator authentication", step_kind="install")
            if verbs[:2] == ["update", "apply"] and len(verbs) == 4:
                card = apply_card(command, verbs[2], status_path)
                return ask(card, key=None)
    if pipelines is not None and all(read_only(stage, base) for stages in pipelines for stage in stages):
        return allow()
    card = {"kind": "command", "title": "Run a command", "detail": "", "command": clip(command, 4000)}
    return ask(card, key=("command", command))


def decide_tool(name, tool_input, home, status_path=None, base=None):
    """Claude Code's can_use_tool: one tool call and its input."""
    tool_input = tool_input if isinstance(tool_input, dict) else {}
    if name in READ_ONLY_TOOLS:
        return allow()
    if name == "Bash":
        return decide_command(tool_input.get("command"), home, status_path, base=base)
    if name in EDIT_TOOLS:
        path = tool_input.get(EDIT_TOOLS[name])
        decision = decide_edit([path] if isinstance(path, str) else [], home, edit_preview(name, tool_input),
                               base=base)
        return decision
    if name.startswith("mcp__cybexos__"):
        # Cybex OS's own desktop tools: the service decides on every call
        # itself, asking the person when it should (server.desktop_call).
        return allow()
    if name.startswith("mcp__"):
        parts = name.split("__")
        server, tool = (parts[1], "__".join(parts[2:])) if len(parts) > 2 else ("", name)
        title = f"Use {tool}" + (f" from {server}" if server else "")
    else:
        title = f"Use {name}"
    detail = clip(json.dumps(tool_input, ensure_ascii=False, indent=1), 1500)
    return ask({"kind": "other", "title": title, "detail": detail, "tool": name}, key=("tool", name))


# ---- undo ------------------------------------------------------------------

WATCHED = (".config/cybexos/shell.json", ".config/cybexos/displays.json", ".config/cybexos/hypr/user.lua")
MAX_SNAPSHOT = 8 * 1024 * 1024
UNSNAPSHOTTABLE = object()


def file_state(path):
    """None when absent, (bytes, mode) for a regular file, or UNSNAPSHOTTABLE."""
    try:
        status = os.lstat(path)
    except FileNotFoundError:
        return None
    except OSError:
        return UNSNAPSHOTTABLE
    if not os.path.isfile(path) or os.path.islink(path) or status.st_size > MAX_SNAPSHOT:
        return UNSNAPSHOTTABLE
    try:
        return Path(path).read_bytes(), status.st_mode & 0o7777
    except OSError:
        return UNSNAPSHOTTABLE


def content(state):
    return None if state is None else state[0]


class Snapshots:
    """Pre-images of the files one turn may change, so Undo can restore them."""

    def __init__(self, home):
        self.home = str(home)
        self.before = {}
        self.after = {}

    def begin(self):
        for relative in WATCHED:
            self.take(os.path.join(self.home, relative))

    def take(self, path):
        path = expand(path, self.home)
        if path not in self.before:
            self.before[path] = file_state(path)

    def finish(self):
        """Record post-images; returns the changed paths for display."""
        self.after = {}
        for path, before in self.before.items():
            if before is UNSNAPSHOTTABLE:
                continue
            now = file_state(path)
            if now is UNSNAPSHOTTABLE or content(now) == content(before):
                continue
            self.after[path] = now
        return [display(path, self.home) for path in sorted(self.after)]



# ---- what a turn produced ---------------------------------------------------

PLUGIN_ID = re.compile(r"^[a-z0-9]+(\.[a-z0-9-]+)+$")


def plugin_manifests(home):
    root = Path(home) / ".local/share/cybexos/plugins"
    found = {}
    try:
        manifests = sorted(root.glob("*/manifest.json"))
    except OSError:
        return found
    for manifest in manifests:
        data = read_json(manifest)
        identifier = data.get("id")
        if isinstance(identifier, str) and PLUGIN_ID.fullmatch(identifier):
            name = data.get("name")
            found[identifier] = clip(name, 80) if isinstance(name, str) and name.strip() else identifier
    return found


def new_plugins(before, after):
    return [{"id": identifier, "name": after[identifier]} for identifier in sorted(after) if identifier not in before]


def staged_transaction(before, after):
    transaction = after.get("transaction")
    if after.get("state") == "ready" and isinstance(transaction, str) and transaction \
            and transaction != before.get("transaction"):
        return transaction
    return ""
