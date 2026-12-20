# The agent CLIs the assistant drives, as Cybex OS packages them from the vendors' own
# builds: each runs, reports its pinned version, and still offers what the assistant
# uses. The vendor-updates workflow runs this before it releases an update.
# No network and no sign-in: Codex's app-server answers the assistant's `initialize`
# request; Claude Code still lists every option the assistant passes it
# (desktop/assistant/cybexos_assistant/claude.py). Both find the Cybex OS
# skill through the links cybexos-personal-init makes in $HOME: Codex's
# skills/list and Claude Code's session start name it.
#   nix build .#checks.x86_64-linux.agent-clis
{ pkgs, codex, claude-code }:
let
  handshake = pkgs.writeText "codex-app-server-handshake.py" ''
    import json, select, subprocess, sys, time
    server = subprocess.Popen([sys.argv[1], "app-server"], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, text=True)
    server.stdin.write(json.dumps({"id": 1, "method": "initialize", "params": {
        "clientInfo": {"name": "cybexos_assistant", "title": "Cybex OS Assistant", "version": "1"},
        "capabilities": {"experimentalApi": False, "requestAttestation": False}}}) + "\n")
    server.stdin.flush()
    deadline = time.monotonic() + 60
    try:
        while time.monotonic() < deadline:
            if not select.select([server.stdout], [], [], 1)[0]:
                continue
            line = server.stdout.readline()
            if not line:
                sys.exit("codex app-server exited before answering initialize")
            message = json.loads(line)
            if message.get("id") == 1:
                if "result" not in message:
                    sys.exit(f"codex app-server refused initialize: {message}")
                print("codex app-server:", json.dumps(message["result"]))
                break
        else:
            sys.exit("codex app-server did not answer initialize")
    finally:
        server.kill()
  '';
  # cybexos-personal-init's own links, aimed at this skill instead of the
  # system profile's (/run/current-system does not exist in the build).
  links = pkgs.writeText "cybexos-skill-links.py" ''
    import importlib.machinery, importlib.util, pathlib, sys
    loader = importlib.machinery.SourceFileLoader("personal_init", sys.argv[1])
    spec = importlib.util.spec_from_loader(loader.name, loader)
    personal = importlib.util.module_from_spec(spec)
    loader.exec_module(personal)
    personal.skill_path = lambda: sys.argv[2]
    personal.link_skills(pathlib.Path.home(), pathlib.Path(sys.argv[2]).parent)
  '';
  skills = pkgs.writeText "agent-skills.py" ''
    import json, select, subprocess, sys, time

    def lines(argv, send=(), env=None):
        process = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env)
        for message in send:
            process.stdin.write(json.dumps(message) + "\n")
        process.stdin.flush()
        if not send:
            process.stdin.close()
        deadline = time.monotonic() + 60
        try:
            while time.monotonic() < deadline:
                if select.select([process.stdout], [], [], 1)[0]:
                    line = process.stdout.readline()
                    if not line:
                        return
                    if line.startswith("{"):
                        yield json.loads(line)
        finally:
            process.kill()

    def codex(path):
        for message in lines([path, "app-server"], [
                {"id": 1, "method": "initialize", "params": {
                    "clientInfo": {"name": "cybexos_assistant", "title": "Cybex OS Assistant", "version": "1"},
                    "capabilities": {"experimentalApi": True, "requestAttestation": False}}},
                {"method": "initialized"}, {"id": 2, "method": "skills/list", "params": {"cwds": ["."]}}]):
            if message.get("id") == 2:
                return [skill["name"] for entry in message["result"]["data"] for skill in entry["skills"]
                        if skill.get("scope") == "user"]
        sys.exit("codex app-server did not answer skills/list")

    def claude(path):
        # The session's first message lists its skills before any request
        # leaves; the made-up key is never checked offline.
        import os
        env = dict(os.environ, ANTHROPIC_API_KEY="sk-ant-offline", CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1")
        for message in lines([path, "--print", "--output-format", "stream-json", "--verbose", "hello"], env=env):
            if message.get("type") == "system" and message.get("subtype") == "init":
                return message.get("skills", [])
        sys.exit("claude did not start a session")

    found = {"codex": codex, "claude": claude}[sys.argv[1]](sys.argv[2])
    print(sys.argv[1], "skills:", found)
    if "cybexos" not in found:
        sys.exit(f"{sys.argv[1]} does not find the Cybex OS skill in $HOME")
  '';
in
pkgs.runCommand "cybexos-agent-clis" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  export HOME=$(mktemp -d)
  cd "$HOME"

  version=$(${codex}/bin/codex --version)
  echo "$version"
  [ "$version" = "codex-cli ${codex.version}" ]
  # Codex finds its bundled tools through the package layout.
  ${codex}/lib/codex/codex-path/rg --version
  ${codex}/lib/codex/codex-resources/bwrap --version
  python3 -I ${handshake} ${codex}/bin/codex

  # A stripped Bun executable would answer with Bun's own version instead.
  version=$(${claude-code}/bin/claude --version)
  echo "$version"
  [ "$version" = "${claude-code.version} (Claude Code)" ]
  ${claude-code}/bin/claude --help > help
  for option in --print --input-format --output-format --verbose --include-partial-messages \
      --permission-prompt-tool --append-system-prompt --model --mcp-config --disallowedTools --resume; do
    grep -q -- "$option" help || { echo "claude --help no longer lists $option" >&2; exit 1; }
  done
  # Cybex OS updates Claude Code; Claude Code does not update itself.
  grep -q DISABLE_AUTOUPDATER ${claude-code}/bin/claude

  # The skill links every login makes (cybexos-agent-skills.service).
  python3 -I ${links} ${../../lifecycle/bin/cybexos-personal-init} ${../../agent-skills/cybexos}
  for base in .agents .claude .codex; do
    test -r "$HOME/$base/skills/cybexos/SKILL.md" || { echo "Unreadable skill under $base" >&2; exit 1; }
  done
  python3 -I ${skills} codex ${codex}/bin/codex
  python3 -I ${skills} claude ${claude-code}/bin/claude

  touch $out
''
