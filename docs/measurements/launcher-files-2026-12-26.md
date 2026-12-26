# Launcher file search on 26 December 2026

Both screenshots show the same search in a private 1440 × 900 Sway session
on The Beast. A stand-in for `fd` printed one match, flushed its output
and stayed open for five seconds. The screenshots were taken about 650 ms
after that first match, while the search was still running.

| Before | After |
| --- | --- |
| [Still searching](launcher-files-before.png) | [First result and preview](launcher-files-after.png) |

The old launcher at `46145f75` waited for the process to finish. The new
one displays each complete path as it arrives. This checks how the shell
handles a slow search. Actual search time depends on the files and storage.
