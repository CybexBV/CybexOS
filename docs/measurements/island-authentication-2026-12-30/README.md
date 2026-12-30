# Authentication in the Dynamic Island

The same request to install an update on the same desktop. The clock
returns when the request ends.

| Before | After |
| --- | --- |
| ![Centred prompt](before.webp) | ![The fingerprint request replaces the clock](after.webp) |

| Fingerprint retry | Security key |
| --- | --- |
| ![Try the reader again](retry.webp) | ![Touch the key](key.webp) |
| **Password fallback** | **Wrong password** |
| ![Password and Install button](password.webp) | ![The password field clears for another attempt](wrong.webp) |
| **Approval** | **Bottom bar** |
| ![The island says Approved](approved.webp) | ![The prompt opens upwards](bottom.webp) |

[`tests/control-center.py --part authentication`](../../../tests/control-center.py)
drove the shell with a virtual keyboard in a private 1440 × 900 Sway
session. The before picture uses `e5f12279`. The test substitutes a
Polkit conversation in its own copy of the shell. It checks focus,
retry, cancellation, an immediate second request, a waiting notification
and the centred dialog. [The lifecycle tests](../../../tests/qml-lifecycle/shell.qml)
also exercise both layouts with multiple accounts and a verification code.

These are interface tests. They do not authenticate a real account,
exercise a physical reader or install an update.
