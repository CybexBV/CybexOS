"""The floating character (Whiz, Wiz before him) is retired: the assistant is
Ask Cybex (docs/assistant.md). The command line, its completions, the agent
skill and the documentation never name him again, except the history note
that keeps old links from the measurement records landing."""

import argparse
from pathlib import Path
import re
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "lifecycle"))
sys.path.insert(0, str(ROOT / "desktop" / "assistant"))

from cybexos import cli, cli_format  # noqa: E402
from cybexos_assistant import cli as assistant_cli  # noqa: E402

RETIRED = re.compile(r"\bW(?:h)?iz\b", re.I)


def every_help(parser):
    """The help of a parser and of every subcommand under it, recursively."""
    texts = [parser.format_help()]
    for action in parser._actions:
        if isinstance(action, argparse._SubParsersAction):
            for choice in action.choices.values():
                texts.extend(every_help(choice))
    return texts


class WhizRetiredTests(unittest.TestCase):
    def test_the_cybex_command_says_ask_cybex(self):
        texts = every_help(cli._build_parser())
        self.assertGreater(len(texts), 10)
        joined = "\n".join(texts)
        self.assertEqual(RETIRED.findall(joined), [])
        self.assertIn("Send a question to Ask Cybex, the Cybex OS Assistant", joined)
        for installed in (True, False):
            overview = cli_format.format_help(installed=installed)
            self.assertEqual(RETIRED.findall(overview), [])
            self.assertIn("Ask Cybex from the terminal", overview)

    def test_the_assistant_command_never_names_him(self):
        # `cybex assistant …` hands over to this parser.
        joined = "\n".join(every_help(assistant_cli.build_parser()))
        self.assertEqual(RETIRED.findall(joined), [])

    def test_the_assistant_status_says_ask_cybex(self):
        status = cli_format.format_assistant_status({"available": True})
        self.assertEqual(RETIRED.findall(status), [])
        self.assertIn("Ask Cybex:", status)

    def test_the_fish_completions_say_ask_cybex(self):
        completions = (ROOT / "lifecycle/completions/cybex.fish").read_text()
        self.assertEqual(RETIRED.findall(completions), [])
        self.assertIn("-a ask -d 'Ask Cybex from the terminal'", completions)
        self.assertIn("-a show -d 'Open the Ask Cybex panel'", completions)
        # The character's own command is gone.
        self.assertNotIn("untuck", completions)

    def test_the_skill_never_names_him(self):
        for path in sorted((ROOT / "agent-skills").rglob("*.md")):
            with self.subTest(path=path.relative_to(ROOT)):
                self.assertEqual(RETIRED.findall(path.read_text()), [])

    def test_the_documentation_never_names_him(self):
        # The measurement records describe releases that had him and stay as
        # they were; docs/assistant.md's history note says what he was.
        for path in sorted((ROOT / "docs").rglob("*.md")):
            relative = path.relative_to(ROOT / "docs")
            if relative.parts[0] == "measurements":
                continue
            text = path.read_text()
            if relative == Path("assistant.md"):
                text = text.replace('<a id="whiz-elsewhere"></a>', "")
            with self.subTest(path=str(relative)):
                self.assertEqual(RETIRED.findall(text), [])
                self.assertEqual(re.findall(r"\]\([^)]*#w(?:h)?iz-[^)]*\)", text), [])

    def test_old_links_from_the_records_still_land(self):
        guide = (ROOT / "docs/assistant.md").read_text()
        for path in (ROOT / "docs/measurements").glob("*.md"):
            for anchor in re.findall(r"\]\(\.\./assistant\.md#([^)]+)\)", path.read_text()):
                with self.subTest(record=path.name, anchor=anchor):
                    self.assertIn(f'<a id="{anchor}"></a>', guide)


if __name__ == "__main__":
    unittest.main()
