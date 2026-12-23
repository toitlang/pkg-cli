// Copyright (C) 2026 Toit contributors.
// Use of this source code is governed by a Zero-Clause BSD license that can
// be found in the tests/LICENSE file.

import expect show *
import .completion_shell

main:
  if not has-command_ "tmux":
    print "tmux not found, skipping zsh completion tests."
    return

  if not has-command_ "zsh":
    print ""
    print "=== Skipping zsh tests (zsh not installed) ==="
    return

  with-tmp-dir: | tmpdir |
    binary := setup-test-binary_ tmpdir
    test-zsh binary tmpdir

  print ""
  print "All zsh completion tests passed!"

test-zsh binary/string tmpdir/string:
  print ""
  print "=== Testing zsh completion ==="
  tmux := Tmux (next-session-name_) --shell-cmd=["zsh", "-f"]
  try:
    tmux.send-line "autoload -U compinit && compinit -u && echo ready"
    tmux.wait-for "ready"
    tmux.send-line "source <($binary completion zsh) && echo sourced"
    tmux.wait-for "sourced"

    // Subcommand completion.
    tmux.send-keys ["$binary ", "Tab"]
    tmux.wait-for "deploy"
    content := tmux.capture
    expect (content.contains "status")
    tmux.cancel

    // Enum value completion.
    tmux.send-keys ["$binary deploy --channel ", "Tab"]
    tmux.wait-for "stable"
    content = tmux.capture
    expect (content.contains "beta")
    tmux.cancel

    // Values that contain a ':'.
    tmux.send-keys ["$binary deploy --address ", "Tab"]
    tmux.wait-for "11:22:33:44"
    tmux.cancel

    tmux.send-keys ["$binary deploy --address=aa", "Tab"]
    tmux.wait-for "--address=aa:bb:cc:dd"
    tmux.cancel

    // Device completion with descriptions.
    tmux.send-keys ["$binary deploy --device ", "Tab"]
    tmux.wait-for "Living Room Sensor"
    tmux.cancel

    // OptionPath: file option falls back to file completion.
    tmux.send-line "cd $tmpdir && echo cd-done"
    tmux.wait-for "cd-done"
    tmux.send-keys ["$binary deploy --firmware xfirm", "Tab"]
    tmux.wait-for "xfirmware.bin"
    tmux.cancel

    // OptionPath --directory: falls back to directory-only completion.
    tmux.send-keys ["$binary deploy --output-dir xrel", "Tab"]
    tmux.wait-for "xreleases"
    tmux.cancel

    // OptionPath --extensions: only .toml and .yaml files should complete.
    tmux.send-keys ["$binary deploy --config xconfig.", "Tab"]
    tmux.wait-for "xconfig.toml"
    content = tmux.capture
    expect (content.contains "xconfig.yaml")
    expect (not content.contains "xconfig.txt")
    tmux.cancel

    // OptionPath --extensions: directories must still be suggested so the
    //   user can navigate into them.
    tmux.send-keys ["$binary deploy --config xsub", "Tab"]
    tmux.wait-for "xsubdir"
    tmux.cancel

    // Completion must also work when the binary is invoked via a relative
    //   path (e.g. ./fleet) rather than the absolute path baked into the
    //   completion script. Re-source with a relative path so that
    //   compdef registers "./fleet" as a bind name.
    tmux.send-line "source <(./fleet completion zsh) && echo re-sourced"
    tmux.wait-for "re-sourced"
    tmux.send-keys ["./fleet deploy --channel ", "Tab"]
    tmux.wait-for "stable"
    content = tmux.capture
    expect (content.contains "beta")
    tmux.cancel

    // Tilde expansion: the "lookup" command opens the file given as the
    //   first rest arg and offers fixed candidates for the second arg.
    //   When the file path uses ~, the shell must expand the tilde so
    //   the program can open the file.
    // Find an existing file in $HOME to avoid creating test artifacts.
    tmux.send-line "for f in .profile .bashrc .zshrc .zshenv .bash_profile .config; do test -e ~/\$f && echo tilde-found:\$f && break; done"
    tmux.wait-for "tilde-found:"
    tilde-file := ""
    lines := (tmux.capture).split "\n"
    lines.do: | line/string |
      if (line.trim.starts-with "tilde-found:") and tilde-file == "":
        tilde-file = ((line.trim).split ":").last

    expect (tilde-file != "")

    // Re-source with absolute path (original binary).
    tmux.send-line "source <($binary completion zsh) && echo re-sourced2"
    tmux.wait-for "re-sourced2"

    // Complete the entry arg using a tilde path for the file.
    // Two Tabs are needed: the first fills the common prefix "tilde-ok-",
    // and the second displays the candidate list.
    tmux.send-keys ["$binary lookup ~/$(tilde-file) ", "Tab", "Tab"]
    tmux.wait-for "tilde-ok-alpha"
    content = tmux.capture
    expect (content.contains "tilde-ok-bravo")
    expect (content.contains "tilde-ok-charlie")
    tmux.cancel

    print "  All zsh tests passed."
  finally:
    tmux.close
