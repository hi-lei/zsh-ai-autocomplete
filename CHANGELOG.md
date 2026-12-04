# Changelog

## Unreleased

The first version.

- Ask with Tab on a `# request` line; the answer shows in grey under the line. `draft # request` sends the draft
  as the start of the command, and a lone `#` asks for a fix of the last failed command.
- Ctrl + Enter or Ctrl + J confirms: the suggestion goes into the line, and Enter runs it. A suggestion that
  changes something arrives commented out. `ZAC_RUN=read-only` is an opt-in that runs a read-only suggestion on
  confirm.
- A suggestion with placeholders arrives with the first one selected; typing replaces it and the confirm key
  moves to the next.
- Commands are recorded as templates and slot values, with secrets replaced by labelled placeholders, and used
  to answer later requests. Kubernetes requests are sent with the local kubectl context names.
- `zac scan` reads the shell history once, reports the secrets it finds, and builds the plugin's own cleaned
  copy. `zac show` prints what a request would send, `zac log` shows what earlier ones did, and `zac forget`
  deletes the records.
- `install.sh` sets the plugin up and can remove what it added.
- An independent review before publication led to: wider secret masking, a cleaned request text, risky commands
  with placeholders held as risky, nothing running on confirm by default, and a plain statement in the README
  and SECURITY.md of what the read-only rules can and cannot do.
- A bug found in real use, before publication: counting recorded commands evaluated them, so a command
  substitution inside a past command could run when a request was built. Fixed; `test/inert.test.zsh` feeds
  booby-trapped text through the code that reads stored text.
- A second independent review led to: answers with a line break, control or hidden characters are refused; a
  placeholder is quoted when it lands in the line, since a bare one is a redirection; only a name starting with a
  letter is a placeholder; `interactive_comments` is always kept on; a line that names a secret tool anywhere is
  not recorded; quoted command lines and JSON with escaped quotes are cleaned; `zac log` shows control characters
  visibly and no longer prints nothing when few requests are logged.
- A third independent review led to: a placeholder next to a quote or backslash, or inside a command
  substitution, no longer lands as a live redirection (the command arrives commented out); a key with a known
  prefix is masked inside a longer word; `install.sh` refuses a startup file whose block has no end marker; a
  request that is not about Kubernetes is sent only the context names it mentions.
- `install.sh` stores a Keychain key whole: the prompt of `security` kept only the first 128 characters of a longer key, which the service then rejected.
