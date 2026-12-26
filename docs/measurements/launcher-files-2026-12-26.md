# Launcher file search on 26 December 2026

These two screenshots show the same search in a private 1440 × 900 Sway session
on The Beast. A stand-in for `fd` printed one match, flushed its output
and stayed open for five seconds. The screenshots were taken about 650 ms
after that first match, while the search was still running.

| Before | After |
| --- | --- |
| [Still searching](launcher-files-before.png) | [First result and preview](launcher-files-after.png) |

The old launcher at `46145f75` waited for the process to finish. The new
one displays each complete path as it arrives. This checks how the shell
handles a slow search. Actual search time depends on the files and storage.

In a [second run](launcher-files-folder.png), a folder arrived 300 ms after
the document. The launcher shows both names and keeps the first result
selected with its preview open. The folder path ends in `/`, as it does in
the output from the packaged `fd` 10.5.2.
