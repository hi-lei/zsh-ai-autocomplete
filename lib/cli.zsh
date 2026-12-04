# The `zac` command: the tools for checking and controlling what the plugin does.

typeset -g _ZAC_USAGE="usage: zac <command>

  scan      check the shell history for secrets and build the plugin's cleaned copy
            zac scan [--history FILE] [--lines COUNT] [--yes] [--clean-history replace|delete]
  show      print exactly what a request would send, and send nothing
            zac show '# pods not running in prod'
  log       show recent requests: what was sent, the answer, what you did
            zac log [COUNT]
  forget    delete everything the plugin has recorded
  help      this text"

zac() {
  emulate -L zsh
  local command=${1:-help}
  (( $# )) && shift
  case $command in
    (scan) _zac_scan "$@" ;;
    (show) _zac_show "$@" ;;
    (log) _zac_log_show "$@" ;;
    (forget) _zac_forget "$@" ;;
    (help|-h|--help) print -r -- $_ZAC_USAGE ;;
    (*) print -u2 -r -- "zac: unknown command: $command"; print -u2 -r -- $_ZAC_USAGE; return 2 ;;
  esac
}

# Tab after `zac ` offers the commands, when the completion system is loaded.
_zac_complete() {
  (( CURRENT == 2 )) && compadd scan show log forget help
}
_zac_register_completion() {
  (( $+functions[compdef] )) && compdef _zac_complete zac
  return 0
}
