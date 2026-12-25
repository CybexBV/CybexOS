#!/bin/bash -p
# Starts @title@: this account's own copy when it has a complete one that is
# newer than the copy this Cybex OS release ships, otherwise the release's.
# `cybex update tools` keeps the account's copy (lifecycle/cybexos/tools.py,
# whose Copies.chosen asks the same questions).
shopt -s execfail
shipped='@shipped@' shipped_version='@version@' find='@find@'

# Not a link, and this account's own.
own() { [[ ! -L $1 && -O $1 ]]; }

# A folder and every one above it.
chain=()
above() {
  local path=$1
  while [[ -n $path ]]; do
    chain+=("$path")
    path=${path%/*}
  done
  chain+=(/)
}

# Nothing from the root folder down to the last file of the copy may be
# changed by another account than root: neither where it is written nor where
# it really is, past any links above it.
alone() {
  local tools=$1 name=$2 folder=$3 root=0 known='' first count found
  # A sandbox that doesn't know root, such as T3 Code's, shows root's files as
  # the kernel's stand-in for accounts it doesn't know.
  while read -r first _ count; do
    (( first == 0 && count > 0 )) && known=1
  done < /proc/self/uid_map
  [[ $known ]] || read -r root < /proc/sys/kernel/overflowuid || return 1
  above "${tools%/*}"
  above "$(cd -P -- "${tools%/*}" && pwd -P)"
  chain+=("$tools" "$tools/$name" "$tools/$name/current" "$tools/$name/record.json" "$tools/$name/versions")
  # A folder everybody may write to, such as /tmp, is fine when it is root's
  # and only owners may rename in it.
  found=$("$find" "${chain[@]}" -maxdepth 0 \( ! -uid "$root" ! -uid "$EUID" -o ! -type l -perm /022 ! \( -uid "$root" -perm -1000 \) \) \
    -print -quit) && [[ -z $found ]] || return 1
  found=$("$find" "$folder" \( ! -uid "$EUID" -o ! -type f ! -type d -o -perm /022 \) -print -quit) && [[ -z $found ]]
}

# The copy to start, if this account has one that counts.
chosen() {
  local data=${XDG_DATA_HOME-} tools record version versions part='(0|[1-9][0-9]{0,8})' shape mine theirs
  # A relative folder would depend on where the command runs: a project could
  # bring its own.
  if [[ $data != /* ]]; then
    [[ ${HOME-} == /* ]] || return 1
    data=$HOME/.local/share
  fi
  tools=$data/cybexos/tools
  own "$tools" && own "$tools/@name@" && own "$tools/@name@/current" && [[ -f $tools/@name@/current ]] || return 1
  shape="^$part\\.$part\\.$part\$"
  IFS= read -r version < "$tools/@name@/current" && [[ $version =~ $shape ]] || return 1
  mine=("${BASH_REMATCH[@]:1}")
  [[ $shipped_version =~ $shape ]]
  theirs=("${BASH_REMATCH[@]:1}")
  (( mine[0] != theirs[0] ? mine[0] > theirs[0] : mine[1] != theirs[1] ? mine[1] > theirs[1] : mine[2] > theirs[2] )) || return 1
  # The updater's record must name it.
  own "$tools/@name@/record.json" && [[ -f $tools/@name@/record.json ]] && record=$(< "$tools/@name@/record.json") || return 1
  [[ $record =~ \"schema\":[[:space:]]*1[^0-9] && $record =~ \"versions\":[[:space:]]*\[([^]]*)\] \
    && ${BASH_REMATCH[1]} == *"\"$version\""* ]] || return 1
  versions=$tools/@name@/versions
  program=$versions/$version/@program@
  own "$versions" && own "$versions/$version" && own "$program" && [[ -f $program && -x $program ]] \
    && alone "$tools" @name@ "$versions/$version"
}

# Root never runs what an account downloaded, nor does a set-user-ID caller.
if [[ $EUID -ne 0 && $EUID -eq $UID ]] && chosen 2> /dev/null; then
  exec -- "$program" "$@"
fi
exec -- "$shipped" "$@"
