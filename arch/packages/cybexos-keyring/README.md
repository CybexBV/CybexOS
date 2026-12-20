# cybexos-keyring

`cybexos.gpg`, `cybexos-trusted` and `cybexos-revoked` are the public half of
the offline `[cybexos]` signing key (`CDFCABCEFBDCA259C4DCA4E50F89F736547B8935`,
`Cybex OS Arch Repository <packages@cybex.net>`), in pacman's keyring format
(`pacman-key --populate`). The private half stays offline on the signing host;
never commit private or placeholder keys here.
