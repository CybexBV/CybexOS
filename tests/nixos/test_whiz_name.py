"""The assistant's character is called Whiz (he was Wiz before, docs/assistant.md):
the command-line help and the assistant's own text say Whiz, never Wiz."""

import argparse
from pathlib import Path
import re
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "lifecycle"))
sys.path.insert(0, str(ROOT / "desktop" / "assistant"))

from cybexos import cli, cli_format  # noqa: E402
from cybexos_assistant import NAME, cli as assistant_cli, desktop, prompt  # noqa: E402

OLD = re.compile(r"\bWiz\b")


def every_help(parser):
    """The help of a parser and of every subcommand under it, recursively."""
    texts = [parser.format_help()]
    for action in parser._actions:
        if isinstance(action, argparse._SubParsersAction):
            for choice in action.choices.values():
                texts.extend(every_help(choice))
    return texts


class WhizNameTests(unittest.TestCase):
    def test_the_cybex_command_says_whiz(self):
        texts = every_help(cli._build_parser())
        self.assertGreater(len(texts), 10)
        joined = "\n".join(texts)
        self.assertEqual(OLD.findall(joined), [])
        self.assertIn("Send a question to Whiz, the Cybex OS Assistant.", joined)
        for installed in (True, False):
            overview = cli_format.format_help(installed=installed)
            self.assertEqual(OLD.findall(overview), [])
            self.assertIn("Ask Whiz from the terminal", overview)

    def test_the_assistant_command_says_whiz(self):
        joined = "\n".join(every_help(assistant_cli.build_parser()))
        self.assertEqual(OLD.findall(joined), [])
        self.assertIn(f"{NAME}, the Cybex OS Assistant", joined)
        self.assertIn(f"Ask {NAME} a question", joined)

    def test_the_assistant_status_says_whiz(self):
        status = cli_format.format_assistant_status({"available": True})
        self.assertEqual(OLD.findall(status), [])
        self.assertIn("Cybex OS Assistant (Whiz):", status)

    def test_the_fish_completions_say_whiz(self):
        completions = (ROOT / "lifecycle/completions/cybex.fish").read_text()
        self.assertEqual(OLD.findall(completions), [])
        self.assertIn("-a ask -d 'Ask Whiz from the terminal'", completions)

    def test_what_the_agent_reads_says_whiz(self):
        self.assertEqual(NAME, "Whiz")
        self.assertEqual(OLD.findall(prompt.INSTRUCTIONS), [])
        for spec in desktop.TOOLS.values():
            self.assertEqual(OLD.findall(spec["description"]), [])
        sources = sorted((ROOT / "desktop/assistant/cybexos_assistant").glob("*.py"))
        self.assertGreater(len(sources), 5)
        for path in sources:
            self.assertEqual(OLD.findall(path.read_text()), [], path.name)

    def test_links_to_the_old_headings_still_land(self):
        # Headings renamed with him keep their old anchors for links made before.
        for document, old, new in (("docs/assistant.md", "wiz-elsewhere", "### Whiz elsewhere"),
                                   ("docs/branding.md", "wiz-in-the-terminal-not-on-the-password-screens",
                                    "### Whiz in the terminal, not on the password screens")):
            with self.subTest(document=document):
                text = (ROOT / document).read_text()
                self.assertIn(f'<a id="{old}"></a>\n\n{new}\n', text)
        # The repository's own links use the new anchors.
        for path in (ROOT / "docs").rglob("*.md"):
            self.assertEqual(re.findall(r"\]\([^)]*#wiz-[^)]*\)", path.read_text()), [], path)


if __name__ == "__main__":
    unittest.main()
