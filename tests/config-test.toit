// Copyright (C) 2023 Toitware ApS.
// Use of this source code is governed by a Zero-Clause BSD license that can
// be found in the tests/LICENSE file.

import expect show *
import cli.config as cfg
import cli.utils_ show with-tmp-directory
import host.directory
import host.file
import system

main:
  test-config
  test-parallel
  test-replace

test-config:
  with-tmp-directory: | tmp-dir |
    config-file := "$tmp-dir/config"
    config := cfg.Config --app-name="test" --path=config-file --data={:}

    // All `get` commands return 'null' if the value doesn't exist yet.
    expect-null (config.get "foo")
    expect-null (config.get "foo.bar")
    expect-null (config.get "foo.bar.baz")

    // Initial a non existing value with the `--init` function.
    // Note that the key is split on dots, and intermediate maps
    // are created.
    initial := config.get "foo.bar.baz" --init=: "qux"
    expect-equals "qux" initial
    expect (config.get "foo") is Map
    expect (config.get "foo.bar") is Map
    expect-equals "qux" (config.get "foo.bar.baz")

    // Overwrite the value with an operator.
    config["foo.bar.baz"] = "quux"
    expect-equals "quux" (config.get "foo.bar.baz")

    // Create a new value with the operator.
    config["foo.bar.gee"] = 499
    expect-equals 499 (config.get "foo.bar.gee")

    config["foo.bar.gee"] = 500

    config.write

    // Read the config back in.
    config2 := cfg.Config --app-name="test" --path=config-file --init=: unreachable

    expect-structural-equals config.data config2.data

/** Tests that a program can read the configuration while another one writes it. */
test-parallel:
  // On Windows an existing file can't be replaced atomically.
  if system.platform == system.PLATFORM-WINDOWS: return

  with-tmp-directory: | tmp-dir |
    config-file := "$tmp-dir/config"
    done-file := "$tmp-dir/done"
    value := "value" * 10_000
    (cfg.Config --app-name="test" --path=config-file --data={"key": value}).write

    spawn::
      config := cfg.Config --app-name="test" --path=config-file --init=: unreachable
      500.repeat: config.write
      file.write-contents "" --path=done-file

    while not file.is-file done-file:
      config := cfg.Config --app-name="test" --path=config-file --init=: unreachable
      expect-equals value (config.get "key")

test-replace:
  if system.platform == system.PLATFORM-WINDOWS: return

  with-tmp-directory: | tmp-dir |
    config-file := "$tmp-dir/config"
    config := cfg.Config --app-name="test" --path=config-file --data={"key": 1}
    config.write

    // The permissions stay the same.
    file.chmod config-file 0b110_000_000
    config["key"] = 2
    config.write
    expect-equals 0b110_000_000 (file.stat config-file)[file.ST-MODE]
    expect-equals "{\"key\":2}" (file.read-contents config-file).to-string

    // Symbolic links stay links.
    link := "$tmp-dir/link"
    file.link --source=link --target=config-file
    config["key"] = 3
    config.write link
    expect-equals file.SYMBOLIC-LINK (file.stat link --no-follow-links)[file.ST-TYPE]
    expect-equals "{\"key\":3}" (file.read-contents config-file).to-string

    // No temporary files are left.
    names := {}
    stream := directory.DirectoryStream tmp-dir
    while name := stream.next: names.add name
    stream.close
    expect-equals 2 names.size
