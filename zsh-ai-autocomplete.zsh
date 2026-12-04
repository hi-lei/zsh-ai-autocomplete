# zsh-ai-autocomplete: type a request after `#`, press Tab, and a suggested command appears in grey.
# https://github.com/hi-lei/zsh-ai-autocomplete

[[ -o interactive ]] || return 0
(( ${+_ZAC_LOADED} )) && return 0

autoload -Uz is-at-least add-zsh-hook add-zle-hook-widget
if ! is-at-least 5.9; then
  print -u2 -r -- "zsh-ai-autocomplete: needs zsh 5.9 or later; this is $ZSH_VERSION"
  return 0
fi
zmodload zsh/system zsh/datetime || return 0
typeset -g _ZAC_LOADED=1

() {
  local file
  for file in ${1:A:h}/lib/*.zsh; do
    builtin source $file
  done
} ${(%):-%x}

# A held suggestion sits in the line as `# command`; Enter on it must do nothing. The option is required, so
# there is no setting to leave it off, and it is put back at every prompt (_zac_rebind).
setopt interactive_comments

zle -N _zac_tab
zle -N _zac_confirm
zle -N _zac_enter
zle -N _zac_dismiss
zle -N _zac_answer
# The same widgets under public names, for users who bind their own keys.
zle -N zac-ask _zac_tab
zle -N zac-confirm _zac_confirm
zle -N zac-dismiss _zac_dismiss

add-zle-hook-widget line-pre-redraw _zac_sync
add-zle-hook-widget line-init _zac_line_start
add-zle-hook-widget line-finish _zac_line_end
add-zsh-hook preexec _zac_preexec
add-zsh-hook precmd _zac_precmd
add-zsh-hook precmd _zac_rebind
_zac_bind
_zac_secret_flags_load
_zac_register_completion

# Shown once, at the first prompt after the plugin is first loaded, until the scan has been run. It is printed from
# a prompt hook, not during startup, so it cannot disturb a prompt theme that draws early.
_zac_first_notice() {
  add-zsh-hook -d precmd _zac_first_notice
  _zac_register_completion
  local dir
  _zac_data_dir; dir=$REPLY
  [[ -e $dir/history-imported || -e $dir/notice-shown ]] && return 0
  [[ -d $dir ]] || ( umask 077; command mkdir -p -- $dir ) || return 0
  ( umask 077; : > $dir/notice-shown )
  print -P -r -- "%F{8}zsh-ai-autocomplete: run zac scan once. It checks your shell history for secrets and teaches the plugin your commands, on this machine only; nothing is sent.%f"
}
add-zsh-hook precmd _zac_first_notice
