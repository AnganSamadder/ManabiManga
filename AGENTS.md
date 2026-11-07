# Repository layout

The Git root contains the shared Xcode workspace and Makefile. The native app, Xcode project, tests, app documentation, and app-specific scripts live under `ios/`.

Run `git rev-parse --show-toplevel` before constructing repository-relative paths. Earlier branches may still have the former flat app layout; inspect the checkout before choosing build paths.

# Build and validation

Use `make help` at the repository root for build and test entry points. Commands in `ios/README.md` run from `ios/`. Read `ios/docs/validation.md` when changing reader lookup, highlights, dictionary behavior, or private corpus validation.

Keep private manga PDFs, page images, and full extracted text outside Git. The bundled dictionary and its provenance are intentional versioned resources.

# Concurrent sessions

Inspect `git status` before changing files and preserve unrelated edits. Use a separate branch and worktree for independent work. Coordinate shared Git metadata or layout changes with sessions using linked worktrees. Commit local work before rebasing an older branch onto a migrated layout.

# User-facing communication

Apply an unslop self-edit to commentary and final responses. Lead with the concrete result or current state, use plain language, and keep explanations as short as the task allows. Preserve exact code, commands, logs, quotations, and citations.
