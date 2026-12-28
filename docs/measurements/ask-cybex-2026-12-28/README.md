# Ask Cybex on 28 December 2026

The real shell and the assistant's service in a private 1440 × 900 Sway
session, driven by [`tests/assistant-overlay.py`](../../../tests/assistant-overlay.py)
and [`tests/assistant-reply-views.py`](../../../tests/assistant-reply-views.py)
with a stand-in for Claude Code. The questions, answers and apps are made up.

- [Before](before.webp), at `69759e12`: a solid card with a title, a field and
  a style of its own for each view.
- [Asking](asking.webp): a new question, listening, working and the
  conversations; in daylight, a long question, who answers, and the accounts.
- [Answers](answers.webp): the steps out, a setting, a command to allow, an app
  to install, what changed in daylight, the installed app, no answer, and a
  conversation from the list.

The owner approved an interactive mockup first. What differs from it:

- **Listening names who gets the words** ("Let go of Super+I to ask Claude
  Code"): the old panel said so too, and it is where the words go.
- **A step's file or command** stands beside it, not its seconds: the service
  doesn't time them.
- **While it works the microphone is away**: a second question can't be spoken.
- **The line waits too** while something has to be chosen: it says so instead
  of offering a reply nobody would read.
- **An install has no percentage.** Flatpak reports none, so the bar runs.
- **An app's card** also has its exact ID and licence, in small print.
- **"Ask about this page"** is there with Screen context on, which is off by
  default; without it the tile shows where to change the wallpaper.
- **Run now** stays beside a waiting question, and **More** at the edge of a
  long answer.
- **Copy conversation** went with the ••• menu. Its other rows have a place:
  copy and terminal under the answer, delete in the list, New question in the
  head.

Measured in that session, drawn by the processor: the panel draws 30 frames a
second while it works or a new question has just opened, every frame while it
follows your voice, and none once it has rested for twelve seconds or folds
into the clock. The layer the compositor blurs is as wide as the panel, a
little over a quarter of a 1920 × 1080 screen. It used to be all of it, and
therefore solid.

Not seen here: the blur behind it over a wallpaper, the power it takes on a real graphics card, a real microphone,
and a real Claude Code or Codex.
