# Settings applied only when machine.json asks

`cybexos-system` installs these in `/usr/share/cybexos/system-optional`.
`cybexos-system-apply` links each into `/etc` only when the machine's
declaration turns the matching setting on; otherwise they have no effect.

| File | Linked to | When |
|---|---|---|
| `systemd/sddm.service.d/90-cybexos-autologin-keyring.conf` | `/etc/systemd/system/sddm.service.d/` | Automatic login (encrypted disk) |
