# Security

## Reporting a problem

Please report a security problem privately, not in a public issue: use "Report a vulnerability" under the
repository's Security tab on GitHub. Say what you did, what happened, and what you expected. You will get an
answer, and credit in the changelog if you want it.

## What counts

- Anything that sends data the README says is not sent.
- Anything that stores or sends a secret the README says is replaced.
- Anything that runs a command the user did not confirm, or runs text from history, the store or the model as
  code.
- Anything that exposes the API key.

## Known limits

These are known and documented. A report that one of them exists is not news; a report that the documentation
understates one is welcome.

- **The read-only rules can be passed by a command that does more than read.** Known ways include: a command
  substitution after `<` or `<<<`; zsh glob qualifiers and parameter flags that run code (`*(e:...:)`,
  `${(e)...}`); assignments inside an expansion (`${name::=value}`) and `printf -v`, which can change the plugin's
  own settings; options that name a program to run (`man -P`, `rg --pre`, `git -c core.fsmonitor=`,
  `git ls-remote --upload-pack=`); flags hidden in a group (`sort -uo`, `sed -Ei`); an unknown flag in front of
  the verb that swallows a harmless-looking word (`kubectl --flag get delete`); curl options that read or write
  local files (`--url-query k@file`, `-w '%output{file}'`, `--stderr file`, `--libcurl file`); a write hidden in
  an argument or a less common flag (`sed 's/a/b/w out'`, `less -O file`, `go env -w`, `pip list --log file`,
  `aws s3api get-object … file`); arithmetic in the old form (`$[name=1]`); and a command reached by path
  (`./ls`). The rules are
  a convenience. By default nothing runs on confirm, so the rules only decide whether a suggestion arrives in
  the line commented out. With the opt-in `ZAC_RUN=read-only`, a command that passes them runs on confirm.
- **Secret masking is by pattern and by a hand-written table.** It reduces what is stored and sent; it does not
  prove that nothing sensitive is. Known gaps include: a secret in a cookie (`curl -b 'session=…'`), a tool
  name written in capitals, an assignment in front of a tool inside a quoted remote command, and a secret in a
  request written in a form the README does not list.

## What the plugin relies on

- The model endpoint you configure receives your requests and the context described in the README. Choose one
  you trust with that.
- Secret detection is by pattern and by a hand-written table. It reduces what can leak; it cannot prove that
  nothing does.
- The records folder is protected by file permissions only. Anyone who can read your home folder as you can
  read it.
