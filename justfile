# @template/justfile

# Tip:
# - Alias `j` to `just`: `just alias_just`

# These recipes use features that require a recent version of Just.
set minimum-version := '1.58.0'

# Set the default shell on Windows to `bash` (installed with Git).
[windows]
set shell := ['C:\Program Files\Git\bin\bash.exe', '-cu']

# Set the default script interpreter on Windows for `[script]` recipes.
[windows]
set script-interpreter := ['C:\Program Files\Git\bin\sh.exe', '-eu']

# Don't print comments.
set ignore-comments

# Be quiet.
set quiet

# Enable unstable features.
set unstable

# Values can be lists of strings, not only strings.
set lists

# Skip evaluating unused variables.
set lazy

# Use the `?` sigil to prefix a command.
# A prefixed command that exits with 1 stops the current recipe, but not the other recipes.
set guards

# Import common recipes.
import '.just/utils.just'

# Import recipes for this project.
import '.just/_main.just'

# List the recipes when called without parameters.
_:
	just --list
