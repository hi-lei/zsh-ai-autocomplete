# What the plugin knows about common commands, written from their man pages and help text. One table per question:
# which flags carry a secret, which commands are never recorded, and (in safety.zsh and template.zsh) what only
# reads and which values have a meaning. A command that is not listed is treated with the general rules: secrets
# are found by name and by shape, and nothing unrecognised runs without the user.

# Flags whose value is a secret, per tool. `flag*` also matches the value joined to the flag (`-pVALUE`).
# `tool@word` applies only once that subcommand has appeared (`docker login -p`).
# Flags named like a secret (--token, --password, --api-key, ...) need no entry; they are caught by name.
typeset -gA _ZAC_SECRET_FLAGS=(
  curl '-u* --user -U* --proxy-user --oauth2-bearer --pass --proxy-pass --tlspassword --proxy-tlspassword -E --cert --proxy-cert'
  wget '--http-password --proxy-password --ftp-password'
  http '-a --auth'
  https '-a --auth'
  mysql '-p*'
  mysqldump '-p*'
  mysqladmin '-p*'
  mariadb '-p*'
  redis-cli '-a* --pass'
  mongosh '-p*'
  mongo '-p*'
  mongodump '-p*'
  mongorestore '-p*'
  sshpass '-p*'
  ldapsearch '-w*'
  ldapadd '-w*'
  ldapmodify '-w*'
  smbclient '-U*'
  lftp '-u*'
  sqlcmd '-P*'
  zip '-P*'
  unzip '-P*'
  7z '-p*'
  helm '--kube-token'
  argocd '--auth-token'
  npm '--otp'
  docker@login '-p*'
  podman@login '-p*'
  az@login '-p'
  gh@secret '-b --body'
)

# Tools whose command lines are about secrets or about the shell's own variables, and the plugin's own command.
# A line that names one of them anywhere is not recorded, and so nothing of it is ever sent.
typeset -ga _ZAC_NEVER_RECORD=(
  export typeset declare setenv unset
  pass gopass op bw lpass vault gpg gpg2 security doppler aws-vault chamber sops age
  ssh-add ssh-keygen openssl htpasswd keyring
  zac
)

# Words that run another command. The tool is what comes after them: `sudo mysql -p...` is mysql.
typeset -ga _ZAC_WRAPPERS=(sudo doas command builtin exec time nohup nice noglob env watch stdbuf caffeinate)
