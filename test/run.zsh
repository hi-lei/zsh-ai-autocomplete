#!/usr/bin/env zsh
# Runs every test file in its own zsh. Usage: test/run.zsh [name ...]
emulate -L zsh
local root=${0:A:h:h} file name
local -i failed=0
local -a files
if (( $# )); then files=($root/test/${^@}.test.zsh); else files=($root/test/*.test.zsh(N)); fi
for file in $files; do
  name=${${file:t}%.test.zsh}
  # The stand-in kubectl comes first, so no test reads a real kubeconfig.
  PATH=$root/test/bin:$PATH ZAC_ROOT=$root ZAC_TEST=$name zsh -f -c '
    [[ $(whence -p kubectl) == $ZAC_ROOT/test/bin/kubectl ]] || { print "refusing to run: kubectl is not the stand-in"; exit 1 }
    source $ZAC_ROOT/test/lib.zsh
    for f in $ZAC_ROOT/lib/*.zsh; do source $f; done
    source $ZAC_ROOT/test/$ZAC_TEST.test.zsh
    finish $ZAC_TEST' || failed=1
done
return $failed
