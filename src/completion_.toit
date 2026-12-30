// Copyright (C) 2026 Toit contributors.
// Use of this source code is governed by an MIT-style license that can be
// found in the package's LICENSE file.

import .cli
import .utils_

/**
The directive indicating default shell behavior.
*/
DIRECTIVE-DEFAULT_ ::= 0

/**
The directive indicating that the shell should not fall back to file completion.
*/
DIRECTIVE-NO-FILE-COMPLETION_ ::= 1

/**
The directive indicating that the shell should fall back to file completion.
*/
DIRECTIVE-FILE-COMPLETION_ ::= 4

/**
The directive indicating that the shell should fall back to directory-only completion.
*/
DIRECTIVE-DIRECTORY-COMPLETION_ ::= 8

/**
A completion candidate with a value and an optional description.
*/
class CompletionCandidate_:
  value/string
  description/string?

  constructor .value --.description=null:

  to-string -> string:
    if description: return "$value\t$description"
    return value

  stringify -> string:
    return to-string

/**
The result of a completion request.

Contains a list of $candidates and a $directive that tells the shell
  how to handle the results.
*/
class CompletionResult_:
  candidates/List
  directive/int
  extensions/List?  // List of extension strings like [".txt", ".json"], or null.

  constructor .candidates --.directive=DIRECTIVE-DEFAULT_ --.extensions=null:

/**
The maximum time a completion request may take.

Completion requests run while the user is waiting for the shell to
  react to a tab-press, and shells don't interrupt slow completion
  commands. If a completion callback misbehaves (for example by hanging
  on a network operation), this limit bounds how long the user's prompt
  is blocked.
*/
COMPLETION-TIMEOUT-MS_ ::= 5_000

/**
Computes completion candidates like $complete_, but guards against
  misbehaving completion callbacks.

Returns null if the computation throws or takes longer than
  $timeout-ms. The caller should then exit with a non-zero exit code,
  which the generated completion scripts treat as "no completions".
*/
complete-with-timeout_ root/Command arguments/List --timeout-ms/int=COMPLETION-TIMEOUT-MS_ -> CompletionResult_?:
  result/CompletionResult_? := null
  catch:
    with-timeout --ms=timeout-ms:
      result = complete_ root arguments
  return result

/**
Computes completion candidates for the given $arguments.

Walks the command tree starting from $root, determines the completion
  context, and returns appropriate candidates.

The $arguments is the list of words the user has typed so far (everything
  before the cursor, split by the shell).
*/
complete_ root/Command arguments/List -> CompletionResult_:
  // Track the current command and accumulated options from all ancestor commands.
  current-command := root
  is-root := true
  all-named-options := {:}  // Map from kebab-name to Option.
  all-short-options := {:}  // Map from short-name to Option.
  seen-options := {:}  // Map from option name to list of values.

  pre-group-named-options := {:}
  pre-group-short-options := {:}

  add-options-for-command_ current-command all-named-options all-short-options

  // Whether we are completing after "help" at root level. In help mode
  // only subcommand names are completed (no options or rest args), since
  // "help" only navigates the command tree.
  in-help-mode := false

  past-dashdash := false
  // The option that is expecting a value (the previous arg was a non-flag option).
  pending-option/Option? := null
  // How many positional (rest) arguments have been consumed so far.
  positional-index := 0

  // Process all arguments except the last one (which is the word being completed).
  args-to-process := arguments.is-empty ? [] : arguments[..arguments.size - 1]

  args-to-process.size.repeat: | index/int |
    arg/string := args-to-process[index]

    if past-dashdash:
      // After --, everything is a rest argument. Track positional index
      // and record the value under its owning rest option's name.
      rest-option := rest-option-for-index_ current-command positional-index
      if rest-option:
        (seen-options.get rest-option.name --init=:[]).add arg
      positional-index++
      continue.repeat

    if pending-option:
      // This argument is the value for the previous option.
      (seen-options.get pending-option.name --init=:[]).add arg
      pending-option = null
      continue.repeat

    if arg == "--":
      if current-command is CommandGroup:
        // Switch to the default command before entering rest mode.
        group := current-command as CommandGroup
        current-command = group.default_
        is-root = false
        positional-index = 0
        all-named-options = pre-group-named-options.map: | _ value | value
        all-short-options = pre-group-short-options.map: | _ value | value
        group.options_.do: | option/Option |
          all-named-options[option.name] = option
          if option.short-name: all-short-options[option.short-name] = option
        add-options-for-command_ current-command all-named-options all-short-options
      if not current-command.dash-dash-is-rest_:
        past-dashdash = true
        continue.repeat
      // Treat "--" as a regular rest argument.
      rest-option := rest-option-for-index_ current-command positional-index
      if rest-option:
        (seen-options.get rest-option.name --init=:[]).add arg
      positional-index++
      if current-command.rest-stops-options_: past-dashdash = true
      continue.repeat

    if arg.starts-with "--":
      split := arg.index-of "="
      name := (split < 0) ? arg[2..] : arg[2..split]
      if name.starts-with "no-": name = name[3..]
      kebab-name := to-kebab name
      option := all-named-options.get kebab-name
      if option:
        if split >= 0:
          // --option=value: option is fully provided.
          value := arg[split + 1..]
          (seen-options.get option.name --init=:[]).add value
        else if option.is-flag:
          (seen-options.get option.name --init=:[]).add "true"
        else:
          // Next argument is the value.
          pending-option = option
      continue.repeat

    if arg.starts-with "-" and arg != "-":
      // Parse short options. They can be packed (-abc) and short names
      // can be multi-character, so we search for matching prefixes like
      // the parser does.
      for i := 1; i < arg.size; :
        option-length := 1
        option/Option? := null
        while i + option-length <= arg.size:
          if i + option-length < arg.size and not arg[i + option-length]:
            // Inside of a multi-byte character.
            option-length++
            continue
          short-name := arg[i..i + option-length]
          option = all-short-options.get short-name
          if option: break
          option-length++
        if not option:
          // Unknown short option; stop parsing this arg.
          break
        i += option-length
        if option.is-flag:
          if not option.is-multi:
            (seen-options.get option.name --init=:[]).add "true"
        else:
          if i < arg.size:
            // Value is the rest of the argument (e.g., -oValue).
            value := arg[i..]
            (seen-options.get option.name --init=:[]).add value
          else:
            // Next argument is the value.
            pending-option = option
          break
      continue.repeat

    // Not an option — try to descend into a subcommand.
    if not current-command.run-callback_:
      subcommand := current-command.find-subcommand_ arg
      if subcommand:
        if subcommand is CommandGroup:
          pre-group-named-options = all-named-options.map: | _ value | value
          pre-group-short-options = all-short-options.map: | _ value | value
        current-command = subcommand
        is-root = false
        positional-index = 0
        // In help mode, don't accumulate subcommand options since
        // help only navigates the tree and doesn't use them.
        if not in-help-mode:
          add-options-for-command_ current-command all-named-options all-short-options
      else if is-root and arg == "help":
        // "help" is a synthetic command at root level. Enter help
        // mode which only completes subcommand names.
        in-help-mode = true
        all-named-options.clear
        all-short-options.clear
      else if current-command is CommandGroup:
        // CommandGroup: no matching subcommand — switch to default command.
        group := current-command as CommandGroup
        current-command = group.default_
        is-root = false
        positional-index = 0
        all-named-options = pre-group-named-options.map: | _ value | value
        all-short-options = pre-group-short-options.map: | _ value | value
        group.options_.do: | option/Option |
          all-named-options[option.name] = option
          if option.short-name: all-short-options[option.short-name] = option
        add-options-for-command_ current-command all-named-options all-short-options
        // Record this arg as the first rest argument.
        rest-option := rest-option-for-index_ current-command positional-index
        if rest-option:
          (seen-options.get rest-option.name --init=:[]).add arg
        positional-index++
        if current-command.rest-stops-options_: past-dashdash = true
    else:
      // It's a positional/rest argument. Record its value under its
      // owning rest option's name so that completion callbacks can
      // see earlier rest arguments via context.seen-options.
      rest-option := rest-option-for-index_ current-command positional-index
      if rest-option:
        (seen-options.get rest-option.name --init=:[]).add arg
      positional-index++
      if current-command.rest-stops-options_: past-dashdash = true

  // Now determine what to complete for the last argument (the word being typed).
  current-word := arguments.is-empty ? "" : arguments.last

  // In help mode, only complete subcommand names. No options or rest args.
  if in-help-mode:
    candidates := []
    if not current-command.run-callback_:
      current-command.subcommands_.do: | sub/Command |
        if sub.is-hidden_: continue.do
        if sub.name.starts-with current-word:
          candidates.add (CompletionCandidate_ sub.name --description=sub.short-help)
        sub.aliases_.do: | alias/string |
          if alias.starts-with current-word:
            candidates.add (CompletionCandidate_ alias --description=sub.short-help)
    return CompletionResult_ candidates --directive=DIRECTIVE-NO-FILE-COMPLETION_

  // If we were expecting a value for an option, complete that option's values.
  if pending-option:
    context := CompletionContext.private_
        --option=pending-option
        --command=current-command
        --seen-options=seen-options
        --prefix=current-word
    completions := pending-option.complete context
    directive := pending-option.completion-directive
    if not directive:
      directive = has-completer_ pending-option
          ? DIRECTIVE-NO-FILE-COMPLETION_
          : DIRECTIVE-FILE-COMPLETION_
    return CompletionResult_
        completions.map: to-candidate_ it
        --directive=directive
        --extensions=pending-option.completion-extensions

  // After --, only rest arguments (no option completions).
  if past-dashdash:
    return complete-rest_ current-command seen-options current-word --positional-index=positional-index

  // Completing an option value with --option=prefix.
  if current-word.starts-with "--" and (current-word.index-of "=") >= 0:
    split := current-word.index-of "="
    option-name := current-word[2..split]
    if option-name.starts-with "no-": option-name = option-name[3..]
    prefix := current-word[split + 1..]
    kebab-name := to-kebab option-name
    option := all-named-options.get kebab-name
    if option:
      context := CompletionContext.private_
          --option=option
          --command=current-command
          --seen-options=seen-options
          --prefix=prefix
      completions := option.complete context
      // Prepend the --option= part to each candidate.
      option-prefix := current-word[..split + 1]
      candidates := completions.map: | c/CompletionCandidate |
        CompletionCandidate_ "$option-prefix$c.value" --description=c.description
      directive := option.completion-directive
      if not directive:
        directive = has-completer_ option
            ? DIRECTIVE-NO-FILE-COMPLETION_
            : DIRECTIVE-FILE-COMPLETION_
      return CompletionResult_ candidates --directive=directive --extensions=option.completion-extensions
    return CompletionResult_ [] --directive=DIRECTIVE-DEFAULT_

  // Completing an option name.
  if current-word.starts-with "-":
    return complete-option-names_ current-command all-named-options seen-options current-word

  // Completing a subcommand or rest argument.
  if current-command is CommandGroup:
    // CommandGroup: suggest both subcommands and the default command's rest.
    group := current-command as CommandGroup
    return complete-subcommands-and-rest_ current-command group.default_ all-named-options seen-options current-word --is-root=is-root
  if not current-command.run-callback_:
    return complete-subcommands_ current-command all-named-options seen-options current-word --is-root=is-root
  else:
    return complete-rest_ current-command seen-options current-word --positional-index=positional-index

/**
Adds the options of the given $command to the option maps.
*/
add-options-for-command_ command/Command named-options/Map short-options/Map:
  command.options_.do: | option/Option |
    named-options[option.name] = option
    if option.short-name: short-options[option.short-name] = option
  if command is CommandGroup:
    group := command as CommandGroup
    group.commands_.options_.do: | option/Option |
      named-options[option.name] = option
      if option.short-name: short-options[option.short-name] = option

/**
Completes option names for the given $current-word.
*/
complete-option-names_ command/Command all-named-options/Map seen-options/Map current-word/string -> CompletionResult_:
  candidates := []

  all-named-options.do: | name/string option/Option |
    if option.is-hidden: continue.do
    // Skip already-provided non-multi options.
    if (seen-options.contains name) and not option.is-multi: continue.do

    long-name := "--$name"
    if long-name.starts-with current-word:
      candidates.add (CompletionCandidate_ long-name --description=option.help)

    // Suggest --no-name for flags.
    if option.is-flag:
      no-name := "--no-$name"
      if no-name.starts-with current-word:
        candidates.add (CompletionCandidate_ no-name --description=option.help)

    if option.short-name:
      short := "-$option.short-name"
      if short.starts-with current-word:
        candidates.add (CompletionCandidate_ short --description=option.help)

  // Also suggest --help / -h if those names are not already in use.
  has-help-option := all-named-options.contains "help"
  has-h-short := all-named-options.any: | _ option/Option | option.short-name == "h"
  if not has-help-option and "--help".starts-with current-word:
    candidates.add (CompletionCandidate_ "--help" --description="Show help for this command.")
  if not has-h-short and "-h".starts-with current-word:
    candidates.add (CompletionCandidate_ "-h" --description="Show help for this command.")

  return CompletionResult_ candidates --directive=DIRECTIVE-NO-FILE-COMPLETION_

/**
Completes subcommand names for the given $current-word.

Also includes option names since they can be interleaved with subcommands.
Only suggests "help" when $is-root is true, matching the parser behavior.
Only suggests option names when $current-word starts with "-".
*/
complete-subcommands_ command/Command all-named-options/Map seen-options/Map current-word/string --is-root/bool -> CompletionResult_:
  candidates := []

  command.subcommands_.do: | sub/Command |
    if sub.is-hidden_: continue.do
    if sub.name.starts-with current-word:
      candidates.add (CompletionCandidate_ sub.name --description=sub.short-help)
    sub.aliases_.do: | alias/string |
      if alias.starts-with current-word:
        candidates.add (CompletionCandidate_ alias --description=sub.short-help)

  // Only suggest "help" at the root level, matching the parser.
  if is-root and "help".starts-with current-word:
    candidates.add (CompletionCandidate_ "help" --description="Show help for a command.")

  // Only include option names when the user is typing an option (starts with "-").
  if current-word.starts-with "-":
    all-named-options.do: | name/string option/Option |
      if option.is-hidden: continue.do
      if (seen-options.contains name) and not option.is-multi: continue.do
      long-name := "--$name"
      if long-name.starts-with current-word:
        candidates.add (CompletionCandidate_ long-name --description=option.help)

    // Also suggest --help / -h if those names are not already in use.
    has-help-option := all-named-options.contains "help"
    has-h-short := all-named-options.any: | _ option/Option | option.short-name == "h"
    if not has-help-option and "--help".starts-with current-word:
      candidates.add (CompletionCandidate_ "--help" --description="Show help for this command.")
    if not has-h-short and "-h".starts-with current-word:
      candidates.add (CompletionCandidate_ "-h" --description="Show help for this command.")

  return CompletionResult_ candidates --directive=DIRECTIVE-NO-FILE-COMPLETION_

/**
Completes both named subcommands and the default command's rest arguments
  for a $CommandGroup.

The subcommand candidates come from $command, and the rest
  directive/extensions come from $default-command.
*/
complete-subcommands-and-rest_ command/Command default-command/Command all-named-options/Map seen-options/Map current-word/string --is-root/bool -> CompletionResult_:
  candidates := []

  command.subcommands_.do: | sub/Command |
    if sub.is-hidden_: continue.do
    if sub.name.starts-with current-word:
      candidates.add (CompletionCandidate_ sub.name --description=sub.short-help)
    sub.aliases_.do: | alias/string |
      if alias.starts-with current-word:
        candidates.add (CompletionCandidate_ alias --description=sub.short-help)

  if is-root and "help".starts-with current-word:
    candidates.add (CompletionCandidate_ "help" --description="Show help for a command.")

  if current-word.starts-with "-":
    all-named-options.do: | name/string option/Option |
      if option.is-hidden: continue.do
      if (seen-options.contains name) and not option.is-multi: continue.do
      long-name := "--$name"
      if long-name.starts-with current-word:
        candidates.add (CompletionCandidate_ long-name --description=option.help)

    has-help-option := all-named-options.contains "help"
    has-h-short := all-named-options.any: | _ option/Option | option.short-name == "h"
    if not has-help-option and "--help".starts-with current-word:
      candidates.add (CompletionCandidate_ "--help" --description="Show help for this command.")
    if not has-h-short and "-h".starts-with current-word:
      candidates.add (CompletionCandidate_ "-h" --description="Show help for this command.")

  // Add rest completions from the default command.
  rest-result := complete-rest_ default-command seen-options current-word
  candidates.add-all rest-result.candidates
  return CompletionResult_ candidates --directive=rest-result.directive --extensions=rest-result.extensions

/**
Completes rest arguments.

Returns file completion directive since rest arguments are often file paths.
*/
complete-rest_ command/Command seen-options/Map current-word/string --positional-index/int=0 -> CompletionResult_:
  // If there are rest options with completion callbacks, use them.
  // Skip rest options that have already been consumed by earlier positional args.
  // Multi options absorb all remaining positionals, so we stop skipping once we
  // reach a multi option.
  skip := positional-index
  command.rest_.do: | option/Option |
    if skip > 0 and not option.is-multi:
      skip--
      continue.do
    context := CompletionContext.private_
        --option=option
        --command=command
        --seen-options=seen-options
        --prefix=current-word
    completions := option.complete context
    directive := option.completion-directive
    if not directive:
      directive = has-completer_ option
          ? DIRECTIVE-NO-FILE-COMPLETION_
          : DIRECTIVE-FILE-COMPLETION_
    if not completions.is-empty or directive != DIRECTIVE-DEFAULT_:
      candidates := completions.map: to-candidate_ it
      return CompletionResult_ candidates --directive=directive --extensions=option.completion-extensions

  return CompletionResult_ [] --directive=DIRECTIVE-FILE-COMPLETION_

/**
Returns the rest $Option that owns the positional at the given $positional-index
  in $command, or null if there is no such rest option.

Mirrors the parser's consumption order: each non-multi rest option consumes
  one positional slot, and a multi rest option absorbs all remaining
  positionals.
*/
rest-option-for-index_ command/Command positional-index/int -> Option?:
  skip := positional-index
  command.rest_.do: | option/Option |
    if option.is-multi: return option
    if skip == 0: return option
    skip--
  return null

/**
Whether the given $option has meaningful completion support.

An option has a completer if it has a custom completion callback or
  if it provides built-in completion values (like enum values).
Options without either (like plain string/int options) don't have a
  completer, and should fall back to file completion.
*/
has-completer_ option/Option -> bool:
  return option.completion-callback_ != null
      or not option.options-for-completion.is-empty

/**
Converts a public $CompletionCandidate to an internal $CompletionCandidate_.
*/
to-candidate_ candidate/CompletionCandidate -> CompletionCandidate_:
  return CompletionCandidate_ candidate.value --description=candidate.description
