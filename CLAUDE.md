# Dotfiles

This repo bootstraps a reproducible macOS dev environment via `install.sh`.

The `dotfiles` skill (`.agents/skills/dotfiles/SKILL.md`, available to every agent from any folder) is the guide: what's where, how the stow links behave, how to apply a change to each tool, how to add a tool, and when to re-run the install. Read it before changing anything here.

The rule that must not be missed: if you install something the setup depends on (an LSP, formatter, CLI tool, runtime, app), record it in `Brewfile`, `install-npm.sh`, or a labelled section of `install.sh`, or the next fresh machine is silently broken.
