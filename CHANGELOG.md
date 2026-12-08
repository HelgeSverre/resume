# Changelog

## 1.2.0

- Add `Home` and `End` keys to jump to the first or last available conversation.
- Stream file-based sessions newest-first in batches and keep the most recent conversation selected at the top until you navigate into the list.
- Preserve Claude Code permission modes (`--dangerously-skip-permissions` / `--permission-mode <mode>`) and Codex non-default `--sandbox` / `--ask-for-approval` flags in copied and launched resume commands.
- Harden async pool failure draining and per-scan cancellation signal handling.

## 1.1.1

- Preserve Claude's current folder when a later message omits it, and keep its activity timestamp monotonic.
- Update Vibe activity times when only the message log changes.
- Fix Unicode search deletion and title truncation.
- Sanitize terminal-bound TSV fallback output and refresh affected cached metadata.

## 1.1.0

- Include the progressive loading, session launch, compatibility, and performance improvements from `1.1.0-rc.1` below.
- Fix Codex sessions showing and launching in their original worktree after moving to another directory.
- Prevent out-of-order Codex records from moving activity timestamps backwards.
- Refresh cached Codex metadata automatically after upgrading.
- Validate npm trusted publishing and match the saved `resume.yaml` workflow configuration.

## 1.1.0-rc.1

- Open the picker immediately and load sessions progressively with bounded async I/O.
- Resume the selected session after closing the viewer with Alt+Enter or Ctrl+R.
- Support Poolside's `pool` CLI and improve Pi and OpenCode JSON/SQLite compatibility.
- Stream large Claude and Codex histories; fix Gemini replay and session titles.
- Isolate malformed adapter data, coordinate concurrent cache writers, and support cancellation.
- Sanitize terminal output and handle Unicode display widths and ambiguous session IDs.
- Move developer scripts and demo fixtures to ReScript.
- Publish tagged releases through GitHub Actions with npm trusted publishing.

Measured against a frozen local history snapshot: warm scan 729 ms → 504 ms,
warm peak RSS 1887 MiB → 319 MiB. See `docs/performance.md` for methodology,
sample limits, and cold scan results.
