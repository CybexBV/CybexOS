#!@shell@ -p
# Starts @title@: this account's own copy when it has a complete one that is
# newer than the copy this Cybex OS release ships, otherwise the release's.
# `cybex update tools` keeps the account's copy (lifecycle/cybexos/tools.py,
# whose Copies.chosen asks the same questions). Only bash's own commands run
# here, so starting a tool costs no other process.
shopt -s execfail

# Not a link, and this account's own.
own() { [[ ! -L $1 && -O $1 ]]; }

# Root never runs what an account downloaded, nor does a set-user-ID caller.
if [[ $EUID -ne 0 && $EUID -eq $UID ]]; then
  data=${XDG_DATA_HOME-}
  [[ $data == /* ]] || data=${HOME-}/.local/share
  tools=$data/cybexos/tools
  part='(0|[1-9][0-9]{0,8})'
  if own "$tools" && own "$tools/@name@" && own "$tools/@name@/current" && [[ -f $tools/@name@/current ]] \
    && IFS= read -r version < "$tools/@name@/current" && [[ $version =~ ^$part\.$part\.$part$ ]]; then
    major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[3]}
    versions=$tools/@name@/versions
    program=$versions/$version/@program@
    if (( major != @major@ ? major > @major@ : minor != @minor@ ? minor > @minor@ : patch > @patch@ )) \
      && own "$versions" && own "$versions/$version" && own "$program" && [[ -f $program && -x $program ]]; then
      exec -- "$program" "$@"
    fi
  fi
fi
exec -- "@shipped@" "$@"
