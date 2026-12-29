// Copyright (C) 2026 Toit contributors.
// Use of this source code is governed by a Zero-Clause BSD license that can
// be found in the tests/TESTS_LICENSE file.

import cli
import cli.completion_ show *
import cli.test show *
import expect show *

/**
Tests option handling for CommandGroup, including:
- options on the commands_ wrapper (available to subcommands, rejected on default),
- shared options on the CommandGroup itself (available to both subcommands and default),
- UI options and ancestor options preserved when falling back to default,
- check validation, help output, and completion for CommandGroup options.
*/

main:
  test-commands-option-accessible-from-subcommand
  test-commands-option-accessible-with-value
  test-ui-option-with-custom-cli
  test-shared-options-preserved-on-default
  test-ui-options-preserved-on-default
  test-commands-only-options-not-dropped-on-default
  test-independent-options-on-commands-and-default
  test-required-options-scoping
  test-nested-command-group-preserves-ancestor-options
  test-command-group-packed-short-options
  test-command-group-check
  test-command-group-help-with-shared-options
  test-command-group-completion-preserves-shared-options

test-commands-option-accessible-from-subcommand:
  sub-invoked := false

  commands-cmd := cli.Command "commands"
      --options=[
        cli.Option "sdk-dir" --help="Path to the SDK.",
      ]

  sub := cli.Command "run"
      --help="Run a file."
      --run=:: | invocation/cli.Invocation |
        sub-invoked = true
        sdk-dir := invocation["sdk-dir"]
        expect-null sdk-dir
  commands-cmd.add sub

  root := cli.CommandGroup "app"
      --default=(cli.Command "default"
          --rest=[cli.Option "source" --required]
          --run=:: unreachable)
      --commands=commands-cmd

  root.run ["run"]
  expect sub-invoked

test-commands-option-accessible-with-value:
  captured-value := null

  commands-cmd := cli.Command "commands"
      --options=[
        cli.Option "sdk-dir" --help="Path to the SDK.",
      ]

  sub := cli.Command "run"
      --help="Run a file."
      --run=:: | invocation/cli.Invocation |
        captured-value = invocation["sdk-dir"]
  commands-cmd.add sub

  root := cli.CommandGroup "app"
      --default=(cli.Command "default"
          --rest=[cli.Option "source" --required]
          --run=:: unreachable)
      --commands=commands-cmd

  root.run ["--sdk-dir", "/my/sdk", "run"]
  expect-equals "/my/sdk" captured-value

test-ui-option-with-custom-cli:
  captured-format := null
  commands-cmd := cli.Command "commands"
  commands-cmd.add
      cli.Command "run"
          --run=:: | invocation/cli.Invocation |
            captured-format = invocation["output-format"]

  root := cli.CommandGroup "app"
      --default=(cli.Command "default"
          --rest=[cli.Option "source" --required]
          --run=:: unreachable)
      --commands=commands-cmd

  root.run ["--output-format", "json", "run"]
      --cli=(cli.Cli "app" --ui=(cli.Ui.human --level=cli.Ui.SILENT-LEVEL))
      --add-ui-help
  expect-equals "json" captured-format

test-shared-options-preserved-on-default:
  captured-sdk-dir := null
  captured-was-provided := false
  captured-defines := null
  captured-opt := null
  captured-source := null
  sub-sdk-dir := null

  default-cmd := cli.Command "default"
      --options=[
        cli.OptionInt "optimization-level" --short-name="O" --default=1,
      ]
      --rest=[
        cli.Option "source",
      ]
      --run=:: | invocation/cli.Invocation |
        captured-sdk-dir = invocation["sdk-dir"]
        captured-was-provided = invocation.parameters.was-provided "sdk-dir"
        captured-defines = invocation["define"]
        captured-opt = invocation["optimization-level"]
        captured-source = invocation["source"]

  commands-cmd := cli.Command "commands"
  commands-cmd.add
      cli.Command "run"
          --run=:: | invocation/cli.Invocation |
            sub-sdk-dir = invocation["sdk-dir"]

  root := cli.CommandGroup "app"
      --options=[
        cli.Option "sdk-dir" --default="default-sdk" --help="Path to the SDK.",
        cli.Option "define" --short-name="D" --multi --help="Define a key.",
      ]
      --default=default-cmd
      --commands=commands-cmd

  // Default value when not provided.
  root.run ["foo.toit"]
  expect-equals "default-sdk" captured-sdk-dir
  expect-not captured-was-provided
  expect-list-equals [] captured-defines
  expect-equals 1 captured-opt
  expect-equals "foo.toit" captured-source

  // Shared option before positional arg (--opt=value, --opt value, snake_case).
  root.run ["--sdk-dir=/my/sdk", "foo.toit"]
  expect-equals "/my/sdk" captured-sdk-dir
  expect captured-was-provided
  expect-equals "foo.toit" captured-source

  root.run ["--sdk-dir", "/my/sdk2", "foo.toit"]
  expect-equals "/my/sdk2" captured-sdk-dir
  expect captured-was-provided

  root.run ["--sdk_dir=/my/sdk3", "foo.toit"]
  expect-equals "/my/sdk3" captured-sdk-dir
  expect captured-was-provided

  // Shared option before --.
  root.run ["--sdk-dir=/my/sdk", "--", "run"]
  expect-equals "/my/sdk" captured-sdk-dir
  expect-equals "run" captured-source

  // Shared option combined with default-only option in both orders.
  root.run ["--sdk-dir=/my/sdk", "-O", "2", "foo.toit"]
  expect-equals "/my/sdk" captured-sdk-dir
  expect-equals 2 captured-opt
  expect-equals "foo.toit" captured-source

  root.run ["-O", "3", "--sdk-dir=/my/sdk", "foo.toit"]
  expect-equals "/my/sdk" captured-sdk-dir
  expect-equals 3 captured-opt
  expect-equals "foo.toit" captured-source

  // Multi-option on CommandGroup must not be duplicated on replay.
  root.run ["-D", "a", "-D", "b", "foo.toit"]
  expect-list-equals ["a", "b"] captured-defines
  expect-equals "foo.toit" captured-source

  // Shared option with no positional arguments (falls through at end of args).
  root.run ["--sdk-dir=/my/sdk"]
  expect-equals "/my/sdk" captured-sdk-dir
  expect-null captured-source

  // Shared option also reaches subcommands.
  root.run ["--sdk-dir=/sub/sdk", "run"]
  expect-equals "/sub/sdk" sub-sdk-dir

  // Missing argument for a shared option reports an error.
  expect-abort "Option --sdk-dir requires an argument.": | app/cli.Cli |
    root.run ["--sdk-dir"] --cli=app

test-ui-options-preserved-on-default:
  captured-verbose := null
  captured-level := null
  captured-format := null
  captured-source := null

  default-cmd := cli.Command "default"
      --rest=[cli.Option "source" --required]
      --run=:: | invocation/cli.Invocation |
        captured-verbose = invocation["verbose"]
        captured-level = invocation["verbosity-level"]
        captured-format = invocation["output-format"]
        captured-source = invocation["source"]

  commands-cmd := cli.Command "commands"
  commands-cmd.add (cli.Command "run" --run=:: unreachable)

  root := cli.CommandGroup "app"
      --default=default-cmd
      --commands=commands-cmd

  // UI options added via --add-ui-help with a custom CLI.
  ui := cli.Ui.human --level=cli.Ui.SILENT-LEVEL
  root.run ["--verbose", "--verbosity-level=debug", "--output-format", "json", "foo.toit"]
      --cli=(cli.Cli "app" --ui=ui)
      --add-ui-help
  expect-equals true captured-verbose
  expect-equals "debug" captured-level
  expect-equals "json" captured-format
  expect-equals "foo.toit" captured-source

  // Defaults are also available when UI options are not passed.
  root.run ["bar.toit"]
      --cli=(cli.Cli "app" --ui=ui)
      --add-ui-help
  expect-equals false captured-verbose
  expect-equals "info" captured-level
  expect-equals "human" captured-format
  expect-equals "bar.toit" captured-source

test-commands-only-options-not-dropped-on-default:
  default-cmd := cli.Command "default"
      --options=[
        cli.OptionInt "opt" --short-name="O" --default=1,
      ]
      --rest=[cli.Option "source"]
      --run=:: | invocation/cli.Invocation |
        // Should not have commands-only option in parameters.
        expect-throw "No option named 'cmd-only'":
          invocation["cmd-only"]

  commands-cmd := cli.Command "commands"
      --options=[
        cli.Flag "cmd-only" --short-name="c",
        cli.Option "cmd-val",
      ]
  sub-cmd-only := null
  commands-cmd.add
      cli.Command "run"
          --run=:: | invocation/cli.Invocation |
            sub-cmd-only = invocation["cmd-only"]

  root := cli.CommandGroup "app"
      --options=[cli.Option "sdk-dir"]
      --default=default-cmd
      --commands=commands-cmd

  // Works on subcommand.
  root.run ["--cmd-only", "run"]
  expect-equals true sub-cmd-only

  // Not present in default's invocation when not passed.
  root.run ["foo.toit"]

  // Rejected when falling back to default via positional arg.
  expect-abort "Unknown option: --cmd-only": | app/cli.Cli |
    root.run ["--cmd-only", "foo.toit"] --cli=app

  // Rejected when combined with a shared option.
  expect-abort "Unknown option: --cmd-only": | app/cli.Cli |
    root.run ["--sdk-dir=/x", "--cmd-only", "foo.toit"] --cli=app

  // Rejected when falling back via --.
  expect-abort "Unknown option: --cmd-only": | app/cli.Cli |
    root.run ["--cmd-only", "--", "foo.toit"] --cli=app

  // Rejected when falling back at end of arguments.
  expect-abort "Unknown option: --cmd-only": | app/cli.Cli |
    root.run ["--cmd-only"] --cli=app

  // Rejected when falling back via default-only option.
  expect-abort "Unknown option: --cmd-only": | app/cli.Cli |
    root.run ["--cmd-only", "-O", "2", "foo.toit"] --cli=app

  // Rejected for short commands-only option too.
  expect-abort "Unknown option: -c": | app/cli.Cli |
    root.run ["-c", "foo.toit"] --cli=app

  // Rejected for value-taking commands-only option too.
  expect-abort "Unknown option: --cmd-val": | app/cli.Cli |
    root.run ["--cmd-val=hello", "foo.toit"] --cli=app

test-independent-options-on-commands-and-default:
  // commands_ and default_ can independently declare options with the same name.
  sub-mode := null
  default-mode := null
  default-source := null

  default-cmd := cli.Command "default"
      --options=[
        cli.OptionInt "mode" --short-name="m" --default=0,
      ]
      --rest=[cli.Option "source" --required]
      --run=:: | invocation/cli.Invocation |
        default-mode = invocation["mode"]
        default-source = invocation["source"]

  commands-cmd := cli.Command "commands"
      --options=[
        cli.Flag "mode" --short-name="m",
      ]
  commands-cmd.add
      cli.Command "sub"
          --run=:: | invocation/cli.Invocation |
            sub-mode = invocation["mode"]

  root := cli.CommandGroup "app"
      --default=default-cmd
      --commands=commands-cmd

  root.run ["-m", "sub"]
  expect-equals true sub-mode

  root.run ["-m", "3", "foo.toit"]
  expect-equals 3 default-mode
  expect-equals "foo.toit" default-source

test-required-options-scoping:
  default-ran := false
  sub-ran := false

  default-cmd := cli.Command "default"
      --rest=[cli.Option "source" --required]
      --run=:: default-ran = true

  commands-cmd := cli.Command "commands"
      --options=[
        cli.Option "cmd-req" --required,
      ]
  commands-cmd.add
      cli.Command "sub"
          --run=:: sub-ran = true

  root := cli.CommandGroup "app"
      --options=[
        cli.Option "shared-req" --required,
      ]
      --default=default-cmd
      --commands=commands-cmd

  // Shared required option is required on default.
  expect-abort "Required option shared-req is missing.": | app/cli.Cli |
    root.run ["foo.toit"] --cli=app

  // commands_-only required option is NOT required on default.
  default-ran = false
  root.run ["--shared-req=ok", "foo.toit"]
  expect default-ran

  // commands_-only required option IS required on subcommands.
  expect-abort "Required option cmd-req is missing.": | app/cli.Cli |
    root.run ["--shared-req=ok", "sub"] --cli=app

  sub-ran = false
  root.run ["--shared-req=ok", "--cmd-req=ok", "sub"]
  expect sub-ran

test-nested-command-group-preserves-ancestor-options:
  captured-global := null
  captured-global-provided := false
  captured-tags := null
  captured-shared := null
  captured-file := null

  inner-default := cli.Command "inner-default"
      --rest=[cli.Option "file" --required]
      --run=:: | invocation/cli.Invocation |
        captured-global = invocation["global"]
        captured-global-provided = invocation.parameters.was-provided "global"
        captured-tags = invocation["tag"]
        captured-shared = invocation["tool-shared"]
        captured-file = invocation["file"]

  inner-commands := cli.Command "inner-commands"
      --options=[cli.Flag "cmds-only"]
  inner-commands.add (cli.Command "start" --run=:: unreachable)

  inner-group := cli.CommandGroup "tool"
      --options=[cli.Option "tool-shared"]
      --default=inner-default
      --commands=inner-commands

  outer := cli.Command "app"
      --options=[
        cli.Option "global" --default="g-def",
        cli.Option "tag" --multi,
      ]
  outer.add inner-group

  // Outer option before group + group shared option.
  outer.run ["--global=g1", "tool", "--tool-shared=s1", "foo.toit"]
  expect-equals "g1" captured-global
  expect captured-global-provided
  expect-equals "s1" captured-shared
  expect-equals "foo.toit" captured-file

  // Outer option provided after entering the CommandGroup.
  outer.run ["tool", "--global=g2", "foo.toit"]
  expect-equals "g2" captured-global
  expect captured-global-provided
  expect-null captured-shared

  // Outer multi-option across outer + inner group must not be duplicated.
  outer.run ["--tag=a", "tool", "--tag=b", "foo.toit"]
  expect-list-equals ["a", "b"] captured-tags

  // Duplicate outer option across outer + inner group is still caught.
  expect-abort "Option was provided multiple times: global": | app/cli.Cli |
    outer.run ["--global=g1", "tool", "--global=g2", "foo.toit"] --cli=app

  // commands_-only option in nested CommandGroup is rejected on default.
  expect-abort "Unknown option: --cmds-only": | app/cli.Cli |
    outer.run ["--global=g1", "tool", "--cmds-only", "foo.toit"] --cli=app

test-command-group-packed-short-options:
  captured-a := false
  captured-b := false
  captured-source := null

  default-cmd := cli.Command "default"
      --options=[cli.Flag "beta" --short-name="b"]
      --rest=[cli.Option "source" --required]
      --run=:: | invocation/cli.Invocation |
        captured-a = invocation["alpha"]
        captured-b = invocation["beta"]
        captured-source = invocation["source"]

  commands-cmd := cli.Command "commands"
      --options=[cli.Flag "gamma" --short-name="g"]
  commands-cmd.add (cli.Command "sub" --run=:: unreachable)

  root := cli.CommandGroup "app"
      --options=[cli.Flag "alpha" --short-name="a"]
      --default=default-cmd
      --commands=commands-cmd

  // Packed short options combining shared (-a) and default (-b) flags.
  root.run ["-ab", "foo.toit"]
  expect captured-a
  expect captured-b
  expect-equals "foo.toit" captured-source

  // Packed short options combining commands_-only (-g) and default (-b) fails.
  expect-abort "Unknown option: -g": | app/cli.Cli |
    root.run ["-gb", "foo.toit"] --cli=app

test-command-group-check:
  // Shared option conflicting with default option.
  root := cli.CommandGroup "app"
      --options=[cli.Option "sdk-dir"]
      --default=(cli.Command "default"
          --options=[cli.Option "sdk-dir"]
          --run=:: null)
      --commands=(cli.Command "commands"
          --subcommands=[cli.Command "sub" --run=:: null])
  expect-throw "Ambiguous option of 'app': --sdk-dir conflicts with global option.":
    root.check --invoked-command="app"

  // Shared option conflicting with commands_ option.
  root = cli.CommandGroup "app"
      --options=[cli.Option "sdk-dir"]
      --default=(cli.Command "default" --run=:: null)
      --commands=(cli.Command "commands"
          --options=[cli.Option "sdk-dir"]
          --subcommands=[cli.Command "sub" --run=:: null])
  expect-throw "Ambiguous option of 'app': --sdk-dir conflicts with global option.":
    root.check --invoked-command="app"

  // Shared option conflicting with subcommand option.
  root = cli.CommandGroup "app"
      --options=[cli.Option "sdk-dir"]
      --default=(cli.Command "default" --run=:: null)
      --commands=(cli.Command "commands"
          --subcommands=[
            cli.Command "sub" --options=[cli.Option "sdk-dir"] --run=:: null,
          ])
  expect-throw "Ambiguous option of 'app sub': --sdk-dir conflicts with global option.":
    root.check --invoked-command="app"

  // Independent same-named options on default_ and commands_ are valid.
  root = cli.CommandGroup "app"
      --options=[cli.Option "sdk-dir"]
      --default=(cli.Command "default"
          --options=[cli.Flag "mode"]
          --rest=[cli.Option "source" --required]
          --run=:: null)
      --commands=(cli.Command "commands"
          --options=[cli.Option "mode"]
          --subcommands=[cli.Command "sub" --run=:: null])
  root.check --invoked-command="app"

  // Invalid rest ordering on default_ is caught by check.
  root = cli.CommandGroup "app"
      --default=(cli.Command "default"
          --rest=[cli.Option "a" --multi, cli.Option "b"]
          --run=:: null)
      --commands=(cli.Command "commands"
          --subcommands=[cli.Command "sub" --run=:: null])
  expect-throw "Multi-option 'a' of 'app' must be the last rest argument.":
    root.check --invoked-command="app"

test-command-group-help-with-shared-options:
  root := cli.CommandGroup "app"
      --help="A test application."
      --options=[
        cli.Option "sdk-dir" --help="Path to the SDK.",
      ]
      --examples=[
        cli.Example "Run with custom SDK:" --arguments="--sdk-dir=/sdk foo.toit",
      ]
      --default=(cli.Command "default"
          --rest=[cli.Option "source" --required]
          --run=:: null)
      --commands=(cli.Command "commands"
          --subcommands=[cli.Command "run" --help="Run a file." --run=:: null])

  root.check --invoked-command="app"
  help := root.help --invoked-command="app"
  expect (help.contains "Options:\n      --sdk-dir string  Path to the SDK.")
  expect (help.contains "app [<options>] [--] <source>")

test-command-group-completion-preserves-shared-options:
  inner-default := cli.Command "default"
      --options=[cli.Flag "default-only" --help="Default option."]
      --rest=[cli.Option "source", cli.Option "arg" --multi]
      --run=:: null
  inner-commands := cli.Command "commands"
      --options=[cli.Flag "cmd-only" --help="Commands option."]
  inner-commands.add (cli.Command "run" --help="Run." --run=:: null)

  group := cli.CommandGroup "tool"
      --options=[cli.Option "sdk-dir" --help="SDK directory."]
      --default=inner-default
      --commands=inner-commands

  outer := cli.Command "app"
      --options=[cli.Flag "outer-opt" --help="Outer option."]
  outer.add group

  // After entering default (via non-subcommand arg), shared + outer + default
  // options are completed, while commands_-only options are excluded.
  result := complete_ outer ["tool", "foo.toit", "--"]
  values := result.candidates.map: it.value
  expect (values.contains "--sdk-dir")
  expect (values.contains "--outer-opt")
  expect (values.contains "--default-only")
  expect-not (values.contains "--cmd-only")
