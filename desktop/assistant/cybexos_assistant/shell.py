"""The commands a shell command line runs, for the policy's refusals.

Enough of the shell's grammar to find every command a line can run, the way
bash reads it: quotes ('…', "…", $'…', $"…"), escapes and line
continuations, comments, the operators that end a command, redirections and
their targets, here-documents, and every substitution ($(…), `…`, <(…),
>(…), ${…} and $((…))), also inside double quotes and here-documents, as a
command line of its own. What the shell keeps literal (single quotes, a
quoted here-document) runs nothing.

Words come back without their quotes. A word that holds an expansion keeps a
`$` in its place, so a reader can tell it does not know the word; a process
substitution keeps PROCESS. Each command also says whether its input is fed
to it (`fed`): by a pipe, by a redirection of its standard input, or because
it runs inside a group, loop or substitution that is fed.
"""

from __future__ import annotations


class Unreadable(ValueError):
    """The line ends inside a quote or substitution: the shell would refuse it."""


class TooDeep(ValueError):
    """Substitutions nested deeper than the policy reads."""


MAX_DEPTH = 24
BLANK = " \t\r"
OPERATORS = set(";&|()<>")
EXPANDED = "$()"
PROCESS = "$<()"
# Words that open and close a compound command, whose redirection or pipe
# feeds every command inside it.
OPENERS = {"{", "if", "while", "until", "for", "select"}
CLOSERS = {"}", "fi", "done"}
STDIN_REDIRECTIONS = {"<", "<<", "<<-", "<<<", "<&", "<>"}


class Command(list):
    """One command's words; `fed` when a pipe or redirection gives it input."""

    fed = False


def commands(text):
    """Every command's word list in TEXT, substitutions included."""
    found = []
    _Parser(text, found, 0).parse(0, closer="")
    return found


class _Parser:
    def __init__(self, text, found, depth, inherit=False):
        if depth > MAX_DEPTH:
            raise TooDeep("nested too deeply")
        self.text = text
        self.found = found
        self.depth = depth
        # Every command here is fed: a substitution in a fed pipeline stage
        # reads that stage's input.
        self.inherit = inherit
        self.piped = self.redirected = False
        self.groups, self.closed = [], None

    def feeding(self):
        return self.inherit or self.piped

    def nested(self, start, closer):
        """A substitution's command line, from START to its CLOSER; the index after it."""
        return _Parser(self.text, self.found, self.depth + 1, self.feeding()).parse(start, closer)

    # ---- a command list ------------------------------------------------------

    def parse(self, index, closer):
        text = self.text
        self.words, self.word, self.in_word, self.quoted = [], [], False, False
        self.target = self.delimiter = False
        self.heredocs = []
        self.cases, self.pattern = 0, False
        # A pipe waiting for the command it feeds; a redirection of the
        # command's own input; open compound commands as (first command, fed);
        # the first command of one just closed, which a redirection still feeds.
        self.piped = self.redirected = False
        self.groups, self.closed = [], None
        parens = 0
        while index < len(text):
            character = text[index]
            if character in BLANK:
                self.end_word()
                index += 1
            elif character == "\n":
                self.end_word()
                if not self.pattern:
                    self.end_command()
                index = self.heredoc_bodies(index + 1)
            elif character == "#" and not self.in_word:
                end = text.find("\n", index)
                index = len(text) if end < 0 else end
            elif character in OPERATORS and not self.process_substitution(index):
                if character in "<>" or text.startswith("&>", index):
                    index = self.redirection(index)
                    continue
                self.end_word()
                if self.pattern:
                    # A case pattern (`a|b)`, `(a)`) is no command.
                    if character == ")":
                        self.pattern = False
                    self.words = []
                    index += 1
                    continue
                self.end_command()
                if character == "|" and text.startswith("||", index):
                    index += 2
                    continue
                if character == "|":
                    self.piped = True
                    index += 2 if text.startswith("|&", index) else 1
                    continue
                if character == "(":
                    parens += 1
                    self.open_group()
                elif character == ")":
                    if parens:
                        parens -= 1
                        self.close_group()
                    elif closer == ")":
                        return index + 1
                elif character == ";" and self.cases and text.startswith(";;", index):
                    self.pattern = True
                    index += 2
                    if index < len(text) and text[index] == "&":
                        index += 1
                    continue
                elif character == ";" and self.cases and text.startswith(";&", index):
                    self.pattern = True
                    index += 2
                    continue
                index += 1
            else:
                index = self.word_part(index)
        if closer:
            raise Unreadable("an open substitution")
        self.end_word()
        self.end_command()
        if self.heredocs:
            raise Unreadable("a here-document without its body")
        return index

    def end_word(self):
        if not self.in_word:
            return
        word = "".join(self.word)
        if self.target:
            self.target = False
        elif self.delimiter:
            self.heredocs.append((word, self.quoted, self.delimiter == "strip"))
            self.delimiter = False
        else:
            self.words.append(word)
            self.closed = None
        self.word, self.in_word, self.quoted = [], False, False
        # `case WORD in` starts patterns; `esac` in a pattern's place ends them.
        if self.words[:1] == ["case"] and len(self.words) == 3 and self.words[2] == "in":
            self.open_group()
            self.end_command()
            self.cases += 1
            self.pattern = True
        elif self.pattern and self.words == ["esac"]:
            self.words = []
            self.cases -= 1
            self.pattern = False
            self.close_group()
        elif len(self.words) == 1 and self.words[0] in OPENERS:
            self.open_group()
        elif len(self.words) == 1 and self.words[0] in CLOSERS:
            self.words = []
            self.close_group()

    def end_command(self):
        if self.words:
            command = Command(self.words)
            command.fed = self.inherit or self.piped or self.redirected
            self.found.append(command)
            self.piped = False
        self.words = []
        self.redirected = False
        self.closed = None

    def open_group(self):
        """A compound command starts: a pipe into it feeds all of it."""
        self.groups.append((len(self.found), self.feeding()))
        self.piped = False

    def close_group(self):
        if not self.groups:
            return
        start, fed = self.groups.pop()
        if fed:
            self.feed(start)
        self.closed = start

    def feed(self, start):
        for command in self.found[start:]:
            command.fed = True

    def process_substitution(self, index):
        text = self.text
        return not self.in_word and text[index] in "<>" and text.startswith("(", index + 1)

    def redirection(self, index):
        """A redirection operator: its target is no word of the command; an
        fd number before it neither. Here-documents wait for their body."""
        text = self.text
        number = None
        if self.in_word and not self.quoted and "".join(self.word).isdigit():
            number = "".join(self.word)
            self.word, self.in_word = [], False
        self.end_word()
        for operator in ("<<<", "<<-", "&>>", "<<", ">>", "<&", ">&", "<>", ">|", "&>", "<", ">"):
            if text.startswith(operator, index):
                break
        if operator in STDIN_REDIRECTIONS and number in (None, "0"):
            # `{ …; } < FILE` and `done <<< TEXT` feed the whole compound command.
            if self.closed is not None and not self.words:
                self.feed(self.closed)
            else:
                self.redirected = True
        if operator == "<<":
            self.delimiter = "keep"
        elif operator == "<<-":
            self.delimiter = "strip"
        else:
            self.target = True
        return index + len(operator)

    def heredoc_bodies(self, index):
        """Skips the bodies of the here-documents the line opened; an unquoted
        one's substitutions run."""
        text = self.text
        for delimiter, quoted, strip in self.heredocs:
            while True:
                if index >= len(text):
                    raise Unreadable("a here-document without its end")
                end = text.find("\n", index)
                end = len(text) if end < 0 else end
                line = text[index:end]
                index = end + 1
                if (line.lstrip("\t") if strip else line) == delimiter:
                    break
                if not quoted:
                    self.expansions(line)
        self.heredocs = []
        return index

    def expansions(self, line):
        """The substitutions in a here-document line (as inside double quotes)."""
        index = 0
        while index < len(line):
            if line[index] == "\\":
                index += 2
            elif line[index] in "$`":
                index = _Parser(line, self.found, self.depth, self.inherit).dollar_or_backtick(index, [])
            else:
                index += 1

    # ---- one word ----------------------------------------------------------------

    def word_part(self, index):
        text = self.text
        character = text[index]
        self.in_word = True
        if character == "\\":
            if index + 1 < len(text) and text[index + 1] == "\n":
                if len(self.word) == 0:
                    self.in_word = False
                return index + 2
            self.quoted = True
            self.word.append(text[index + 1:index + 2])
            return index + 2
        if character == "'":
            end = text.find("'", index + 1)
            if end < 0:
                raise Unreadable("an open single quote")
            self.quoted = True
            self.word.append(text[index + 1:end])
            return end + 1
        if character == '"':
            self.quoted = True
            return self.double_quoted(index + 1)
        if character == "$" and text.startswith("$'", index):
            self.quoted = True
            return self.ansi_c(index + 2)
        if character == "$" and text.startswith('$"', index):
            self.quoted = True
            return self.double_quoted(index + 2)
        if character in "$`":
            return self.dollar_or_backtick(index, self.word)
        if character in "<>" and text.startswith("(", index + 1):
            self.word.append(PROCESS)
            return self.nested(index + 2, ")")
        self.word.append(character)
        return index + 1

    def double_quoted(self, index):
        text = self.text
        while index < len(text):
            character = text[index]
            if character == '"':
                return index + 1
            if character == "\\" and index + 1 < len(text):
                following = text[index + 1]
                if following != "\n":
                    self.word.append(following if following in '$`"\\' else "\\" + following)
                index += 2
            elif character in "$`":
                index = self.dollar_or_backtick(index, self.word)
            else:
                self.word.append(character)
                index += 1
        raise Unreadable("an open double quote")

    def ansi_c(self, index):
        text = self.text
        while index < len(text):
            character = text[index]
            if character == "'":
                return index + 1
            if character == "\\" and index + 1 < len(text):
                self.word.append(text[index + 1])
                index += 2
            else:
                self.word.append(character)
                index += 1
        raise Unreadable("an open $'")

    def dollar_or_backtick(self, index, word):
        """$(…), $((…)), ${…}, `…` or a plain $NAME at INDEX; the index after it."""
        text = self.text
        if text[index] == "`":
            content, index = self.backtick(index + 1)
            word.append(EXPANDED)
            self.found.extend(_nested_commands(content, self.depth + 1, self.feeding()))
            return index
        if text.startswith("$(", index):
            word.append(EXPANDED)
            return self.nested(index + 2, ")")
        if text.startswith("${", index):
            word.append(EXPANDED)
            return self.braced(index + 2)
        word.append("$")
        return index + 1

    def backtick(self, index):
        """A backquoted command's text, unescaped the way the shell reads it."""
        text, content = self.text, []
        while index < len(text):
            character = text[index]
            if character == "`":
                return "".join(content), index + 1
            if character == "\\" and index + 1 < len(text) and text[index + 1] in "$`\\":
                content.append(text[index + 1])
                index += 2
            else:
                content.append(character)
                index += 1
        raise Unreadable("an open backquote")

    def braced(self, index):
        """A parameter expansion's ${…}: its substitutions run."""
        text, depth = self.text, 1
        while index < len(text):
            character = text[index]
            if character == "\\":
                index += 2
            elif character == "'":
                end = text.find("'", index + 1)
                if end < 0:
                    raise Unreadable("an open single quote")
                index = end + 1
            elif character == '"':
                index = self.double_quoted_skip(index + 1)
            elif character in "$`":
                index = self.dollar_or_backtick(index, [])
            elif character == "{":
                depth += 1
                index += 1
            elif character == "}":
                depth -= 1
                index += 1
                if not depth:
                    return index
            else:
                index += 1
        raise Unreadable("an open ${")

    def double_quoted_skip(self, index):
        saved = self.word
        self.word = []
        try:
            return self.double_quoted(index)
        finally:
            self.word = saved


def _nested_commands(text, depth, inherit):
    found = []
    _Parser(text, found, depth, inherit).parse(0, closer="")
    return found
