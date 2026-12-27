# The launcher on 27 December 2026

The real shell in a private 1440 × 900 Sway session on The Beast, with the same
made-up apps, files and clipboard. A stand-in names three apps as open, because
Sway has no Hyprland windows.

- [Before](before.webp), at `4cbb245b`: just opened, `s`, `crome`, and a picture
  in the clipboard history. That account had no app history yet, so the old
  opening screen lacks its frequent apps.
- [After](after.webp): the same four, then the Emoji tab, the menu, a sum, and
  the emoji for `heart`.

`tests/launcher.py` drives it with typed keys and clicks and checks what each
does. Not seen here: a Hyprland session with blur, a paste into another window,
switching to an app that is open, and a screen reader.
