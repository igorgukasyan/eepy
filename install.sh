#!/bin/zsh
# eepy installer: curl -fsSL https://raw.githubusercontent.com/igorgukasyan/eepy/main/install.sh | zsh
# Downloads eepy from GitHub's main branch and runs its setup. `eepy update` runs this too.
# Everything is in one function called on the last line, so a cut-off download runs nothing.
eepy_install() {
  setopt local_options pipefail
  local d=$(mktemp -d) rc=1
  if curl -fsSL https://github.com/igorgukasyan/eepy/archive/refs/heads/main.tar.gz | tar -xzf - -C $d --strip-components 1 \
    && [[ -f $d/eepy && -f $d/kitty.txt ]]; then
    zsh $d/eepy setup; rc=$?
  else
    print -u2 "eepy install: download failed; nothing was changed"
  fi
  rm -rf $d
  return $rc
}
eepy_install
