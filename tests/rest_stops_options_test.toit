// Copyright (C) 2026 Toit contributors.
// Use of this source code is governed by a Zero-Clause BSD license that can
// be found in the tests/TESTS_LICENSE file.

import cli
import cli.completion_ show *
import cli.test show *
import expect show *

main:
  test-rest-stops-options
  test-rest-stops-options-with-dash-dash
  test-rest-stops-options-with-dash-dash-is-rest
  test-rest-stops-options-in-command-group
  test-rest-stops-options-completion

test-rest-stops-options:
  captured-sdk-dir := null
  captured-verbose := false
  captured-source := null
  captured-args := null

  cmd := cli.Command "app"
      --options=[
        cli.Option "sdk-dir" --short-name="s",
        cli.Flag "verbose" --short-name="v" --default=false,
      ]
      --rest=[
        cli.Option "source" --required,
        cli.Option "arg" --multi,
      ]
      --rest-stops-options
      --run=:: | invocation/cli.Invocation |
        captured-sdk-dir = invocation["sdk-dir"]
        captured-verbose = invocation["verbose"]
        captured-source = invocation["source"]
        captured-args = invocation["arg"]

  // Options before first rest arg are parsed; everything after is rest.
  cmd.run ["--sdk-dir=x", "-v", "foo.toit", "--flag", "-x", "--sdk-dir=y", "--help", "-h", "--", "arg"]
  expect-equals "x" captured-sdk-dir
  expect captured-verbose
  expect-equals "foo.toit" captured-source
  expect-list-equals ["--flag", "-x", "--sdk-dir=y", "--help", "-h", "--", "arg"] captured-args

  // No leading options; flags after source belong to rest.
  cmd.run ["foo.toit", "--verbose", "--flag"]
  expect-null captured-sdk-dir
  expect-not captured-verbose
  expect-equals "foo.toit" captured-source
  expect-list-equals ["--verbose", "--flag"] captured-args

  // Unknown option before first rest arg is still an error.
  expect-abort "Unknown option: --unknown": | app/cli.Cli |
    cmd.run ["--unknown", "foo.toit"] --cli=app

  // Missing option value before first rest arg is still an error.
  expect-abort "Option --sdk-dir requires an argument.": | app/cli.Cli |
    cmd.run ["--sdk-dir"] --cli=app

test-rest-stops-options-with-dash-dash:
  captured-sdk-dir := null
  captured-source := null
  captured-args := null

  cmd := cli.Command "app"
      --options=[
        cli.Option "sdk-dir",
      ]
      --rest=[
        cli.Option "source" --required,
        cli.Option "arg" --multi,
      ]
      --rest-stops-options
      --run=:: | invocation/cli.Invocation |
        captured-sdk-dir = invocation["sdk-dir"]
        captured-source = invocation["source"]
        captured-args = invocation["arg"]

  // Explicit -- before first rest arg is consumed and allows rest starting with '-'.
  cmd.run ["--sdk-dir=x", "--", "--weird.toit", "--flag", "--", "arg"]
  expect-equals "x" captured-sdk-dir
  expect-equals "--weird.toit" captured-source
  expect-list-equals ["--flag", "--", "arg"] captured-args

test-rest-stops-options-with-dash-dash-is-rest:
  captured-sdk-dir := null
  captured-args := null

  cmd := cli.Command "app"
      --options=[
        cli.Option "sdk-dir",
      ]
      --rest=[
        cli.Option "arg" --multi,
      ]
      --dash-dash-is-rest
      --rest-stops-options
      --run=:: | invocation/cli.Invocation |
        captured-sdk-dir = invocation["sdk-dir"]
        captured-args = invocation["arg"]

  // With both flags, '--' is the first rest arg and stops option parsing.
  cmd.run ["--sdk-dir=x", "--", "--sdk-dir=y", "--flag"]
  expect-equals "x" captured-sdk-dir
  expect-list-equals ["--", "--sdk-dir=y", "--flag"] captured-args

test-rest-stops-options-in-command-group:
  default-sdk-dir := null
  default-verbose := false
  default-source := null
  default-args := null
  sub-sdk-dir := null
  sub-flag := false

  default-cmd := cli.Command "default"
      --rest=[
        cli.Option "source" --required,
        cli.Option "arg" --multi,
      ]
      --rest-stops-options
      --run=:: | invocation/cli.Invocation |
        default-sdk-dir = invocation["sdk-dir"]
        default-verbose = invocation["verbose"]
        default-source = invocation["source"]
        default-args = invocation["arg"]

  commands-cmd := cli.Command "commands"
      --options=[
        cli.Flag "cmd-only",
      ]
  commands-cmd.add
      cli.Command "run"
          --options=[
            cli.Flag "flag",
          ]
          --run=:: | invocation/cli.Invocation |
            sub-sdk-dir = invocation["sdk-dir"]
            sub-flag = invocation["flag"]

  root := cli.CommandGroup "toit"
      --help="The Toit tool."
      --options=[
        cli.Option "sdk-dir",
      ]
      --default=default-cmd
      --commands=commands-cmd

  // Core toit use case: leading shared + UI options preserved, all trailing args go to program.
  ui := cli.Ui.human --level=cli.Ui.SILENT-LEVEL
  root.run ["--sdk-dir=x", "--verbose", "foo.toit", "--flag", "--sdk-dir=y", "--help", "--", "arg"]
      --cli=(cli.Cli "toit" --ui=ui)
      --add-ui-help
  expect-equals "x" default-sdk-dir
  expect default-verbose
  expect-equals "foo.toit" default-source
  expect-list-equals ["--flag", "--sdk-dir=y", "--help", "--", "arg"] default-args

  // Explicit -- before a file named like a subcommand.
  root.run ["--sdk-dir=x", "--", "run", "--flag"]
      --cli=(cli.Cli "toit" --ui=ui)
      --add-ui-help
  expect-equals "x" default-sdk-dir
  expect-not default-verbose
  expect-equals "run" default-source
  expect-list-equals ["--flag"] default-args

  // --help after source file goes to the program, not to toit help.
  default-source = null
  default-args = null
  root.run ["foo.toit", "--help"] --cli=(cli.Cli "toit" --ui=ui) --add-ui-help
  expect-equals "foo.toit" default-source
  expect-list-equals ["--help"] default-args

  // --help before source file still shows CommandGroup help.
  default-source = null
  test-ui := TestUi
  root.run ["--help"] --cli=(cli.Cli "toit" --ui=test-ui) --invoked-command="toit"
  expect-null default-source
  expect ((test-ui.stdout + test-ui.stderr).contains "The Toit tool.")

  // Named subcommand still receives shared options and its own options.
  root.run ["--sdk-dir=x", "run", "--flag"] --cli=(cli.Cli "toit" --ui=ui) --add-ui-help
  expect-equals "x" sub-sdk-dir
  expect sub-flag

  // commands_-only option before source file is rejected, not dropped.
  expect-abort "Unknown option: --cmd-only": | app/cli.Cli |
    root.run ["--cmd-only", "foo.toit", "--flag"] --cli=app

test-rest-stops-options-completion:
  default-cmd := cli.Command "default"
      --options=[cli.Flag "opt" --help="Default option."]
      --rest=[
        cli.OptionEnum "source" ["main.toit", "test.toit"],
        cli.OptionEnum "arg" ["alpha", "beta"] --multi,
      ]
      --rest-stops-options
      --run=:: null

  commands-cmd := cli.Command "commands"
  commands-cmd.add (cli.Command "run" --help="Run." --run=:: null)

  root := cli.CommandGroup "toit"
      --options=[cli.Option "sdk-dir" --help="SDK directory."]
      --default=default-cmd
      --commands=commands-cmd

  // Before any rest argument, options are completed.
  result := complete_ root ["-"]
  values := result.candidates.map: it.value
  expect (values.contains "--sdk-dir")
  expect (values.contains "--help")

  // After first rest argument, options are NOT completed (even when starting with '-').
  result = complete_ root ["main.toit", "-"]
  values = result.candidates.map: it.value
  expect-not (values.contains "--sdk-dir")
  expect-not (values.contains "--opt")
  expect-not (values.contains "--help")

  // Subsequent rest completions still work even after flag-like rest args.
  result = complete_ root ["main.toit", "--flag", ""]
  values = result.candidates.map: it.value
  expect (values.contains "alpha")
  expect (values.contains "beta")

  // Standalone command with --rest-stops-options behaves the same way.
  result = complete_ default-cmd ["main.toit", "-"]
  values = result.candidates.map: it.value
  expect-not (values.contains "--opt")
  expect-not (values.contains "--help")
