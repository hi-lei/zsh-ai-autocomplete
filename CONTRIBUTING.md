# Contributing

Issues and pull requests are welcome.

## Before you open a pull request

- Run `make test`. It needs zsh 5.9 or later and python3. The tests beside zsh-autosuggestions and
  zsh-syntax-highlighting are skipped when those are not installed in Homebrew's usual place; set
  `ZAC_TEST_AUTOSUGGESTIONS`, `ZAC_TEST_HIGHLIGHTING` and `ZAC_TEST_POWERLEVEL10K` to point at them elsewhere.
- A fix comes with a test that fails without it.
- Tests never call a real model. `test/fake-curl` stands in for curl.

## The safety list

`lib/safety.zsh` decides whether a suggestion goes into the line as it is or commented out, and, with the opt-in
`ZAC_RUN=read-only`, whether it runs on confirm. A command belongs on the read-only list only when no option or
argument can make it change, delete, send or install anything. When some options do, add a check for them and a
test for each. When in doubt, leave it off: a held command costs the user one edit. The list is known to be
incomplete in this respect (see SECURITY.md); a fix that closes one of those gaps is welcome.

## Layout

| File | What it does |
| --- | --- |
| `lib/cli.zsh` | The `zac` command |
| `lib/json.zsh` | Building and reading JSON |
| `lib/request.zsh` | Decides whether a line is a request |
| `lib/safety.zsh` | Judges whether a suggestion only reads |
| `lib/tools.zsh` | What is known about each command: flags that carry a secret, tools never recorded |
| `lib/redact.zsh` | Replaces secrets with labelled placeholders |
| `lib/scan.zsh` | The security scan over the shell history |
| `lib/log.zsh` | The local log of requests |
| `lib/template.zsh` | Turns a command into a template and slot values |
| `lib/store.zsh` | Records commands, templates, values and request/answer pairs |
| `lib/context.zsh` | Picks what the model is told |
| `lib/model.zsh` | Builds the request and reads the answer |
| `lib/widgets.zsh` | Keys, the preview, and the hooks |

## Adding a command to the tables

Read the command's man page or help text. In `lib/tools.zsh`, list the flags that take a secret. In
`lib/safety.zsh`, list only what cannot change, delete, send or install anything. Add a test for each entry in
`test/redact.test.zsh` and `test/safety.test.zsh`. The plugin itself never runs `--help` on a user's machine.
