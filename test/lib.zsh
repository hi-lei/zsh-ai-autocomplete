# Assertions shared by the test files. A test file is run by `zsh -f` with the plugin's lib files sourced.
typeset -gi _t_failed=0 _t_passed=0

ok() {  # ok NAME ACTUAL EXPECTED
  if [[ $2 == $3 ]]; then
    (( _t_passed++ ))
  else
    (( _t_failed++ ))
    print -r -- "FAIL $1"$'\n'"  expected: ${(qqq)3}"$'\n'"  actual:   ${(qqq)2}"
  fi
}

finish() {
  print -r -- "$1: $_t_passed passed, $_t_failed failed"
  return $(( _t_failed > 0 ))
}
