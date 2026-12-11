#!/bin/zsh
# eepy installer: curl -fsSL https://raw.githubusercontent.com/igorgukasyan/eepy/main/install.sh | zsh
# Downloads the latest eepy release from GitHub and runs its setup. `eepy update` runs this too.
# Everything is in one function called on the last line, so a cut-off download runs nothing.
eepy_install() {
  setopt local_options pipefail
  local d=$(mktemp -d) rc=1 url
  # releases/latest redirects to releases/tag/<tag>, or to releases when nothing is published
  url=$(curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/igorgukasyan/eepy/releases/latest)
  if [[ $url != */releases/tag/* ]]; then
    print -u2 "eepy install: no published release found; nothing was changed"
  elif curl -fsSL https://github.com/igorgukasyan/eepy/archive/refs/tags/${url:t}.tar.gz | tar -xzf - -C $d --strip-components 1 \
    && [[ -f $d/eepy && -f $d/kitty.txt ]]; then
    zsh $d/eepy setup; rc=$?
  else
    print -u2 "eepy install: download failed; nothing was changed"
  fi
  rm -rf $d
  return $rc
}
eepy_install
