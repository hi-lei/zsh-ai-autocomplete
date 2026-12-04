# zsh-ai-autocomplete

Ask for a shell command in plain words, right on the command line.

Type a request after `#`, press **Tab**, and the suggested command appears in grey under your line. **Ctrl +
Enter** puts it in your line, and your own **Enter** runs it. Nothing a model wrote runs on a single key press.

![Asking for commands in plain words: two run, one has placeholders filled in by jumping between them, one that deletes is held back](docs/demo.gif)

The recording shows real answers from a model, on made-up cluster and host names. The badge in the corner is the
key being pressed. Ctrl + J does everything Ctrl + Enter does, in every terminal.

```
❯ # files larger than 100MB changed this week                       [Tab]
  ⤷ find . -type f -size +100M -mtime -7   [Ctrl + Enter]

❯ find . -type f -size +100M -mtime -7                              [Enter]
```

Confirming puts the command in your line and Enter runs it: two steps, so nothing runs before you have seen
it there. With the opt-in `ZAC_RUN=read-only`, confirming a command that only reads runs it at once.

A command that needs a secret arrives with a placeholder for you to fill in:

```
❯ # list the models from the api at api.example.test                [Tab]
  ⤷ curl -H 'Authorization: <token>' https://api.example.test/v1/models   [Ctrl + Enter to fill in]
```

It works beside [zsh-autosuggestions](https://github.com/zsh-users/zsh-autosuggestions) and
zsh-syntax-highlighting, and does not need either. It is not affiliated with those projects.

Status: early. Developed and tested on macOS with zsh 5.9 or later. Nothing in the plugin is tied to macOS
except the installer's Keychain choice, but it has not been tested on Linux.

## Security comes first

A tool that sits on your command line and talks to a model can leak a password or run the wrong thing. This
plugin is built around not doing either, and it gives you the tools to check that for yourself.

**What it promises**

- **Nothing is sent until you ask.** A request goes out only when you press Tab on a `#` line. There is no
  background sending, no telemetry, and the only network call is to the endpoint you configured.
- **Nothing a model wrote runs on one key press.** A suggestion is grey text until you confirm it. Confirming
  puts it in your line; your own Enter runs it. A suggestion that changes something arrives commented out, so
  even a second Enter does not run it.
- **Your own command runs only when you press Enter on it.**
- **Secrets the plugin recognises are replaced before anything is stored or sent.** Passwords, tokens and keys
  become placeholders such as `<token>`. A suggestion that needs one arrives with the placeholder, and you fill it in yourself, so
  the model never sees the value.
- **Your shell history is never used directly.** A scan reads it once, on your machine, without any model, and
  builds the plugin's own cleaned copy. After that the history file is not read again.
- **Your API key stays out of sight.** It is not written to your startup file, not passed on a command line
  where other processes could read it, and not written to the log.
- **What it stores stays yours.** Records live in one folder, readable only by you, and one command deletes them.
- **Stored text is never executed.** Old commands are treated as data, and tests feed booby-trapped text
  through the code that reads them to keep it that way.

**Tools that let you check and control it**

| Tool | What it does for you |
| --- | --- |
| `zac scan` | Checks your shell history for secrets, on your machine, and shows where they are with every value masked |
| `zac scan --clean-history replace` | Replaces those secrets in the history file itself (or `delete` removes the lines), after asking and keeping a copy |
| `zac show '# …'` | Prints exactly what a request would send, and sends nothing |
| `zac log` | Shows what earlier requests sent, what came back, and what you did with it |
| `zac forget` | Deletes everything the plugin has recorded |
| `ZAC_SEND=request` | Sends only your request: no history, no recorded names |
| `ZAC_RUN=read-only` | Opt in: confirming runs a suggestion the rules recognise as read-only (see the limits below) |
| `ZAC_NEVER_RECORD='tool …'` | Adds commands whose lines are never recorded |

**What it cannot promise**

- **The read-only rules are not a security boundary.** The plugin has a hand-written list of commands that only
  read, such as `ls` and `kubectl get`. By default the list decides one thing: whether a suggestion arrives in
  your line as it is or commented out. An independent review found many ways for a command to pass the list and
  still write a file, send data or run something else: shell expansions inside an argument, options that take a
  program to run (`man -P`, `git -c`), flags hidden in a group (`sort -uo`), and more. So read what is in your
  line before you press Enter, as you would with a command copied from anywhere.
- **`ZAC_RUN=read-only` is an opt-in that trusts those rules.** With it, confirming a suggestion the rules accept
  runs it at once, saving one key press. A model that is wrong, or one you do not control, could then get a
  command run that does more than read. Whether that trade is worth it is your decision; we suggest it only
  with a model and provider you trust.
- Secrets are found by where they are and what they look like. A bare password typed as a plain argument to a
  command the plugin does not know can get through, and so can a secret in a place no rule covers. Treat the
  masking as a strong filter, not as proof that nothing sensitive is kept or sent.
- Names that are not secrets but may be confidential, such as cluster, host and namespace names, are sent when
  they match a request, because they are what makes the answer correct. Use `ZAC_SEND=request`
  or a model you host if that is not acceptable.
- Read a suggestion before you confirm it. The preview is one line; a long command is cut to fit it.
- This is early software. A security bug has already been found in real use and fixed; see
  [CHANGELOG.md](CHANGELOG.md).

The details are in [Safety](#safety), [The security scan](#the-security-scan) and
[Secrets and confidential names](#secrets-and-confidential-names). To report a security problem, see
[SECURITY.md](SECURITY.md).

## Keys

| Key | What happens |
| --- | --- |
| Tab on a line with `# request` | Asks the model. Tab again asks for a different answer |
| Ctrl + Enter, with a suggestion showing | Confirms it: the suggestion goes into your line (see [Safety](#safety)) |
| Ctrl + Enter, on a line with placeholders | Moves to the next placeholder and selects it; what you type replaces it |
| Ctrl + Enter, on any other line | Runs it, like Enter |
| Enter | Runs the line exactly as it is. On a line that is only `# request` with a suggestion showing, it confirms |
| Ctrl + J | The same as Ctrl + Enter, in every terminal |
| Esc, Ctrl + G, or typing | Removes the preview |

Tab anywhere else is your normal completion. The preview ends with the key that confirms it, in brackets:
`[Ctrl + Enter]` on a request-only line, where plain Enter does the same, and `[Ctrl + J]` beside a draft.

Most terminals send the same byte for Enter and Ctrl + Enter, so zsh cannot tell them apart. That is why Enter
confirms on a request-only line, where it would otherwise only run a comment, and why **Ctrl + J** does
everything Ctrl + Enter does: in such a terminal, use Ctrl + J to move between placeholders. Ctrl + Enter is told
apart where the terminal sends `CSI 13;5u` or `CSI 27;5;13~` for it. `ZAC_ENTER=line` stops Enter confirming.

## What you can type

| Line | Meaning |
| --- | --- |
| `# pods not running in prod` | Write the command |
| `kubectl --context # use prod and show checkout error logs` | Finish or fix my draft |
| `#` | Fix the last command, when it failed |
| `## a note`, or a line that starts with a space | A plain comment. Never sent |

## Safety

Confirming never runs anything by default. It puts the suggestion in your line, and how it arrives depends on
what the plugin's rules make of it:

| Suggestion | Arrives in your line |
| --- | --- |
| Read-only and complete: `kubectl get`, `logs`, `ls`, `cat`, `grep`, a plain `curl` GET, ... | As it is. Enter runs it |
| Read-only with a `<placeholder>` the model could not fill | As it is, with the first placeholder selected |
| Changes something: `delete`, `apply`, `rm`, `sudo`, writing to a file, `curl ... \| sh`, `git push`, ... | Commented out |
| Not recognised | Commented out |

The rules are best effort, not a security boundary: see [Security comes first](#security-comes-first).

A read-only command with something to fill in goes into your line as an ordinary command, with the first placeholder
selected and a note at the end:

```
kubectl --context shop-west-prod -n checkout logs "<pod>" | grep ERROR   # fill in <pod>
```

Type to replace the selected placeholder; Ctrl + Enter (or Ctrl + J) moves to the next one, and runs the line
once none is left. Enter runs the line as it stands at any time, filled in or not. That is your call.

The placeholder is put in quotes for a reason. To the shell a bare `<pod>` is not text but a redirection: read
from a file called `pod`, write to the word after it. In quotes, an unfilled placeholder is plain text and the
command simply fails. Where a placeholder cannot be quoted cleanly (next to a partial quote or a backslash, or
inside `$(…)`), the whole command arrives commented out instead.

A command that changes something goes in commented out, with or without placeholders, so a second press of
Enter cannot run it. Delete the leading `# ` to run it:

```
# rm -rf build   # not run: rm is not on the read-only list
```

The note at the end is a comment and is ignored when the command runs.

- The preview shows which it will be before you confirm.
- The check is a rule list in this plugin ([lib/safety.zsh](lib/safety.zsh)), not the model's opinion. The
  model can mark a command as risky, which only ever holds more.
- A pipeline is judged by its riskiest part.
- `ZAC_RUN=read-only` makes confirming run a read-only, complete suggestion at once. It is an opt-in.
- `ZAC_READ_ONLY_COMMANDS='mytool other'` adds your own read-only commands.

No rule list is complete. Read a suggestion before you confirm it.

## Install

```sh
git clone https://github.com/hi-lei/zsh-ai-autocomplete ~/.zsh/zsh-ai-autocomplete
~/.zsh/zsh-ai-autocomplete/install.sh
```

No oh-my-zsh or plugin manager is needed: plain zsh with a `~/.zshrc`, or none yet, is enough.

The installer asks for the endpoint, the model, and where your API key comes from (the macOS Keychain, an
environment variable, or a command). It shows the lines it will add to `~/.zshrc`, adds them only after you say
yes, keeps a dated copy of the old file, and offers one test request. The key itself is never written to the file.

It then offers the [security scan](#the-security-scan), which builds the plugin's own cleaned copy of your
history.

Run it again to change the settings. `install.sh --uninstall` removes what it added. `install.sh --help` lists
options for setting everything without questions.

To set it up by hand, add this near the end of `~/.zshrc`:

```sh
ZAC_BASE_URL=https://api.openai.com/v1   # any OpenAI-compatible endpoint
ZAC_MODEL=<model name>
ZAC_API_KEY_COMMAND='security find-generic-password -s my-llm-key -w'
source ~/.zsh/zsh-ai-autocomplete/zsh-ai-autocomplete.zsh
```

With oh-my-zsh you can instead clone into `$ZSH_CUSTOM/plugins/zsh-ai-autocomplete` and add it to
`plugins=(...)`; the three settings can go anywhere in `~/.zshrc`.

It needs `curl`, and `jq` or macOS's `plutil` to read the answer.

The plugin turns on zsh's `interactive_comments` option and keeps it on. A suggestion that is held sits in your
line behind `#`, and that is only harmless while zsh reads `#` as the start of a comment.

## Settings

| Variable | Default | Meaning |
| --- | --- | --- |
| `ZAC_BASE_URL` | `https://api.openai.com/v1` | The endpoint; `/chat/completions` is added |
| `ZAC_MODEL` | none, required | The model to ask |
| `ZAC_API_KEY` | none | The key |
| `ZAC_API_KEY_COMMAND` | none | A command that prints the key; used when the variable above is empty |
| `ZAC_TIMEOUT` | `6` | Seconds to wait for an answer |
| `ZAC_ENTER` | `suggestion` | `line` stops Enter confirming on a request-only line |
| `ZAC_LOCAL_NAMES` | `1` | `0` stops the plugin reading kubectl context names |
| `ZAC_SEND` | `all` | `request` sends only the request and draft |
| `ZAC_NEVER_RECORD` | none | More commands whose lines are never recorded |
| `ZAC_RUN` | `never` | `read-only` makes confirming run a suggestion the rules recognise as read-only |
| `ZAC_READ_ONLY_COMMANDS` | none | More commands to treat as read-only |
| `ZAC_HIGHLIGHT_STYLE` | `ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE`, then `fg=8` | The preview's colour |
| `ZAC_DATA_DIR` | `$XDG_DATA_HOME/zsh-ai-autocomplete`, or `~/.local/share/zsh-ai-autocomplete` | Where records are kept |
| `ZAC_CONFIRM_HINT` | `Ctrl + J` | The key named in the preview beside a draft; set it empty for no hints |
| `ZAC_LOG` | `1` | `0` turns the request log off |
| `ZAC_MIN_PREVIEW_MS` | `300` | A confirm key pressed sooner than this after a suggestion appears is ignored |
| `ZAC_CURL` | `curl` | The curl program to use. It receives the request and the key, so point it only at a curl you trust |
| `ZAC_NO_DEFAULT_KEYS` | unset | Set it to bind your own keys |
| `ZAC_NO_ESCAPE_KEY` | unset | Set it to leave Esc unbound |

To bind your own keys, use the widgets `zac-ask`, `zac-confirm` and `zac-dismiss`:

```sh
ZAC_NO_DEFAULT_KEYS=1
bindkey '^T' zac-ask
```

Binding Esc means a lone Esc acts after zsh's key timeout, and "Esc, pause, key" no longer works as Meta.

## The security scan

The plugin never works from your shell history directly. A scan reads it once, on your machine, and builds the
plugin's own cleaned copy. `install.sh` offers to run it; otherwise run it yourself:

```sh
zac scan
```

It reports where secrets sit in your history, with every value masked, and asks before storing anything:

```
zac scan: 8412 history lines checked on this machine. Nothing was sent anywhere.

14 lines hold what looks like a secret:
      4  password or token given to a flag         mysql -u root -p<password> shop
      3  token in a header                         curl -H 'Authorization: <token>' https://api.example.test/v1
      6  secret in an export                       export OPENAI_API_KEY=<value>
      1  credentials in a URL                      git clone https://<credentials>@git.example.test/a/b.git
```

- It does not change your history file. `zac scan --clean-history replace` (or `delete`) does, after asking,
  and keeps a private copy of the old file. Close other terminals first: an open shell can write old lines back.
- A flag that carried a key in your history is remembered, and its value is masked from then on whatever it
  looks like.
- Until the scan has run, the plugin learns only from commands you run after installing it.

## What it remembers, and what it sends

The plugin's own data lives in `~/.local/share/zsh-ai-autocomplete/`, readable only by you. It starts with
the cleaned copy from the scan and grows with each command you run: the command line with secrets replaced by
placeholders, the folder, the exit status and the duration. Command output is never recorded.

From commands that succeeded it keeps two things:

- **Templates**: the command with its values replaced by named slots, such as
  `kubectl --context {k8s.context} -n {k8s.namespace} logs svc/{k8s.service}`.
- **Values**: what filled each slot, how often, and what it was seen with. This is how "west prod" in a request
  becomes the real context name, and how a service brings its namespace along.

When you press Tab, the request is sent with: your draft, the folder's name, your last five commands, and the
templates, values and earlier commands that match the request's words. All of it comes from the cleaned copy.

For a request about Kubernetes, the names of your kubectl contexts are sent too. A request about something
else that uses a word from a context name, such as "west", is sent only the names with that word. They are read from kubeconfig
with `kubectl config get-contexts`; no cluster is contacted. The plugin orders that list itself (most request
words in the name, then the one you use most, then the one most like your current context), so the same request
picks the same cluster every time. Tab again moves to the next.

Every request is logged locally: what was sent, what came back, what was shown, and what you did with it.
`zac log` prints the recent ones; `ZAC_LOG=0` turns the log off. It never holds your API key.

To forget everything, run `zac forget`.

## Secrets and confidential names

A command line can hold a password or a key, and whatever is recorded can later be sent with a request. The plugin
deals with that in four ways.

**1. Secrets are replaced before anything is stored or sent.** Each becomes a labelled placeholder such as
`<token>` or `<password>`, for one of two reasons:

- *Where it is.* [lib/tools.zsh](lib/tools.zsh) lists, per command, the flags that carry a secret: `curl -u`,
  `mysql -p`, `redis-cli -a`, `zip -P`, `docker login -p`, `gh secret set -b` and more. So do flags, headers,
  variables and `name=value` pairs named like a secret (`--token`, `Authorization:`, `API_KEY=`,
  `--set db.password=`), credentials in URLs, and the flags the scan found in your own history. A value there is
  masked whatever it looks like.
- *What it is.* A key with a known prefix (`sk-`, `ghp_`, `AKIA`, `AIza`, `eyJ`, …) is masked wherever it
  appears, also inside a longer word such as `--pat=sk-…` or a quoted message. A whole word of 40 or more letters
  and digits, or of 20 or more mixing upper case, lower case and digits, is masked too; such a run inside a
  longer word is not.

The same is applied to the draft you type before `#`. The request you type after `#` is sent as you wrote it,
except for what looks like a secret: a word shaped like a key; what follows `password=`, `password:` or
`password is`; and a word after `password`, `token`, `key` or `bearer` that has a digit, mixed case or twelve or
more characters. A plain word straight after one of those, as in "password swordfish", is not caught.

A command in front of the real one does not hide it: `sudo mysql -p…`, `ssh host mysql -p…`,
`ssh host "mysql -p…"`, `bash -c '…'` and `docker exec db mysql -p…` are all masked as mysql. Secret-named
values in a JSON body are masked too.

**2. Some commands are never recorded at all:** lines that start with a space, and any line that names,
anywhere on it, `export` or its relatives, or `pass`, `op`, `bw`, `vault`, `gpg`, `security`, `sops`,
`ssh-keygen`, `openssl` and similar tools. "Anywhere" is deliberate: behind `sudo -u user`, in a pipeline, after
`ssh host`, or inside a quoted string. The cost is that a line which only mentions such a word is not recorded
either. Add your own with `ZAC_NEVER_RECORD='tool1 tool2'`.

**3. You can see exactly what would be sent, and what was.** This prints it and sends nothing; `zac log`
shows what earlier requests did send:

```sh
zac show '# pods not running in west prod'
```

**4. You can send less.** `ZAC_SEND=request` sends only your request and draft: no history, no
recorded values, no context names, no folder name. Answers are then less specific to your setup, and a lone `#`
cannot ask for a fix, since that needs your last command.

What is never sent: command output, file contents, environment variables, and your API key beyond the
authorization header of the request itself.

What this cannot do: removal is by pattern, so a secret in an unusual place, such as a bare password given as a
plain argument, can get through. Names that are not secrets but may be confidential (cluster, host, namespace and
branch names) are sent when they match a request, because they are what makes the answer correct. If that is not
acceptable for the model provider you use, set `ZAC_SEND=request` or use a model you host.

## When something fails

| Case | What you see |
| --- | --- |
| No key, no network, no answer in time, an unusable answer | One grey line saying why. Tab retries |
| The last command failed | Nothing by itself. Type `#` and press Tab for a fix |
| A mistyped command name | `#` + Tab corrects it locally, without the model |
| A suggestion you ran failed | It is not offered again for that request, and the command that then worked is remembered |

The plugin knows a command's exit status, not its error text. To give the model the error, paste it after `#`.

## Development

```sh
make test       # syntax check, unit tests, and tests that type into a real zsh through a pty
```

See [docs/SPEC.md](docs/SPEC.md) for the design and [CONTRIBUTING.md](CONTRIBUTING.md) to take part.

## Thanks

This plugin grew out of using [zsh-autosuggestions](https://github.com/zsh-users/zsh-autosuggestions) by Thiago
de Arruda, Eric Freese and its contributors. Reading how it shows a suggestion after the cursor, and how it
fetches one in the background without blocking typing, taught us how to do the same for a suggestion under the
line. No code from it is included here, and the two work side by side.

It is a separate project from [zsh-autocomplete](https://github.com/marlonrichert/zsh-autocomplete) by Marlon
Richert, which completes as you type and has a similar name.

## Licence

MIT. See [LICENSE](LICENSE).
