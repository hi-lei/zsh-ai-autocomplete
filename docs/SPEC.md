# zsh-ai-autocomplete: design

This describes how the plugin behaves and why. The README is the user's guide; this is for people changing the
code.

## Goal

Type commands faster in a terminal, with help from a model when asked, without the user losing control of the
line or leaking what is on it. Scope: macOS, zsh 5.9 or later.

## Shape

- A zsh plugin in plain zsh. It needs `curl`, and `jq` or `plutil`. It works beside zsh-autosuggestions and
  zsh-syntax-highlighting and needs neither.
- The model is any OpenAI-compatible chat endpoint. The key comes from a variable or from a command that prints it.
- One command, `zac`, holds the tools: `scan`, `show`, `log`, `forget`.

## Rules the design holds to

1. Nothing is sent unless the user presses the ask key on a request line.
2. Nothing a model wrote runs on one key press. Confirming puts a suggestion in the line; the user's Enter runs it.
3. Enter runs the line as it stands and is never refused. The one case where Enter does something else is a
   line that is only a request with a suggestion showing: there it confirms, because most terminals send Enter
   for Ctrl + Enter and the line itself is a comment.
4. Text from history, from the plugin's files and from the model is data. It is never evaluated.
5. Secrets the plugin can recognise are replaced before anything is stored or sent.

## The flow

| Line | Key | Result |
| --- | --- | --- |
| `# request` | Tab | Asks. The answer shows in grey under the line; the line is untouched |
| `draft # request` | Tab | The same, with the draft sent as the start of the command |
| `#` alone | Tab | Asks for a fix of the last command, when it failed |
| Suggestion showing | Ctrl + Enter or Ctrl + J | Confirms: the suggestion goes into the line |
| Suggestion showing, line is only a request | Enter | Confirms too: most terminals send Enter for Ctrl + Enter |
| Line with placeholders | Ctrl + Enter or Ctrl + J | Selects the next placeholder; typing replaces it |
| Any line | Enter | Runs it |

A confirm key pressed within `ZAC_MIN_PREVIEW_MS` of the suggestion appearing is ignored: the user pressed it
for the line as it was.

## How a suggestion arrives in the line

`lib/safety.zsh` judges the suggestion with each placeholder standing for an ordinary word, and without any
trailing comment.

| Judgement | Arrives |
| --- | --- |
| Only reads, nothing to fill in | As it is |
| Only reads, has placeholders | With each bare placeholder put in quotes, the first one selected, and a note naming what to fill in; commented out when a placeholder cannot safely be quoted |
| Anything else, including what is not recognised | Commented out, with a note giving the reason |

With the opt-in `ZAC_RUN=read-only`, the first row runs on confirm.

A placeholder is `<name>` with a name that starts with a letter. It is quoted in the line because a bare one is a
redirection to the shell. An answer with a line break, a control character or a hidden character is refused: what
goes into the line must be one visible line. The plugin keeps `interactive_comments` on, since a held line is only
inert while `#` starts a comment.

The rules are a hand-written list and are known to be passable by commands that do more than read (see
`SECURITY.md`). That is why they do not decide whether something runs by default: they only decide whether a
suggestion arrives commented out.

## What the plugin remembers

- A hook after each command records the command line, folder, exit status and duration. Output is never recorded.
- `zac scan` reads the shell history once and feeds it through the same recorder. After that the history file is
  not read again.
- From commands that exited 0 it keeps **templates** (the command with values replaced by named slots, such as
  `{k8s.context}`) and **values** (what filled each shared slot, how often, and what it was seen with).
- A confirmed suggestion is watched: if it runs and fails, it is remembered as failed for that request, and the
  next command of the same tool that works is remembered as the answer.
- Every request is logged: what was sent, the answer, what was shown, what the user did.

Everything is tab-separated text in one folder. Files are created readable only by the user and are capped in
length.

## Secrets

`lib/redact.zsh` replaces a secret with a labelled placeholder (`<token>`, `<password>`, ...) for one of two
reasons:

- **Where it is.** `lib/tools.zsh` lists, per command, the flags that carry a secret. Flags, headers, variables
  and name=value pairs named like a secret count too, as do credentials in URLs and the flags the scan found
  carrying a key in the user's own history. A command in front of the real one (`sudo`, `ssh host`,
  `docker exec`) does not hide it.
- **What it is.** A key with a known prefix is replaced wherever it appears, also inside a longer word. A long
  run of letters and digits is replaced when it is a whole word.

Lines that start with a space, `export` and its relatives, and any line that runs a secret-handling tool are not
recorded at all. The request text has key-shaped words and values after words like `password` replaced.

This is a block-list. It reduces what is kept and sent; it cannot prove nothing sensitive is.

## What is sent with a request

The draft, the request, the folder's name, the last five commands, and the templates, values and earlier
commands that match the request's words. For a request about Kubernetes, the kubectl context names from
kubeconfig (for any other request, only the names that share a word with it), ordered by the plugin so the same request picks the same cluster every time.
`ZAC_SEND=request` sends the draft and request only.

## Errors

| Case | Behaviour |
| --- | --- |
| Asking fails | One grey line saying why; the line is untouched; Tab retries |
| A command fails | Nothing appears unasked; `#` then Tab asks for a fix |
| A mistyped command name | Corrected locally to the nearest real name, with no model call |

The plugin knows a command's exit status, not its error text.

## Not built

- Suggestions sent while typing, and a pick list of values.
- Flag-chain suggestions from a helper program.
- Support for fish and bash.
