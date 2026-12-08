# Application state machines

Audit date: 2026-11-06. This inventory describes runtime control states, including
states represented by booleans, callbacks, mutable records and filesystem objects.
Source references are relative to the repository root. Issue groups below are
local issue records; no GitHub issues have been created.

## CLI orchestration — `src/Main.res`, `src/Cli.res`

States: parsing, reporting, scanning, picking, draining, copying, launching, done.
Invariant: restore terminal and drain scan work before launching a child; a launch
uses argv rather than interpreting the displayed shell command.

| From | Event / guard | To / effect |
|---|---|---|
| parsing | invalid arguments | done, exit 2 |
| parsing | help/version | reporting → done |
| parsing | JSON/copy/non-TTY | scanning → reporting/copying → done |
| parsing | pick with terminal | picking, start scan |
| picking | cancel/copy/run | draining: cancel scan, terminate workers, await scan |
| draining | action | done/copying/launching |
| copying | clipboard failure | print command anyway → done |
| launching | outcome | done with mapped exit code |

## Scan generation and adapter isolation — `src/ScanControl.res`, `src/Adapters.res`

States: active, aborted; each start replaces the global controller.
Invariant: abort is monotonic for a particular signal; adapters report failure as
an empty group and a warning. Groups stream before cache persistence finishes.

| From | Event | To |
|---|---|---|
| active | cancel | aborted |
| active/aborted | start | fresh active controller |
| adapter pending | success | publish group |
| adapter pending | rejection | warn, publish empty group |
| all groups settled | save cache | scan complete |

The CLI starts only one scan. Overlapping public collector calls are not isolated:
starting a second scan replaces the signal consulted by old continuations. This
is a confirmed module-level limitation, not a demonstrated CLI bug; callers must
serialize scans. Cancellation tests cover late SQLite creation and lock waits.

## Bounded scheduling — `src/AsyncPool.res`

States: scheduling, stopping, draining, succeeded, failed. Up to eight tasks own
unique indices; successful results retain input order. Cancellation stops taking
new work and returns completed results. Failure stops taking new work, drains all
in-flight work and rejects with the first observed exception.

| From | Event | To / effect |
|---|---|---|
| scheduling | slot available and continuation allowed | claim next index |
| scheduling | continuation denied | draining |
| scheduling | task rejects | stopping → draining; retain first error |
| draining | all workers complete, error present | failed |
| scheduling/draining | all workers complete, no error | succeeded |

### Issue SM-1 — medium impact — fixed

Previously `Promise.all` rejected before sibling workers stopped. A failed file
collector could report completion to `Adapters.collectOne`, while siblings still
claimed queued files and mutated its shared cache. This violated completion and
cache-save ordering even though adapter failures were caught. Repro:
`npm run build && node --test lib/es6/test/AsyncPool_test.mjs` failed before the
fix with zero completed siblings where seven were required. The test queues 20
items, rejects one of the first eight, verifies all seven siblings finish before
rejection, and verifies no queued tasks start afterward. Related scheduling and
failure-draining fixes are grouped here. No automatic retry is added; a later
scan can retry failed files.

## Cache entries and persistence — `src/Cache.res`

Entry states: absent, valid hit, invalid decode/stale metadata, refreshing, dirty.
Lock states: absent, incomplete, owned-live, owned-dead, held, released.
Write states: idle, waiting, merging, temporary-written, committed, failed.
Invariant: disk writes merge under a lock; only dirty local entries overwrite the
latest disk snapshot; only confirmed missing files are evicted. Permission errors
must preserve cached data. Atomic rename exposes complete JSON. Release checks
the owner token. Cancellation before writing prevents persistence; cancellation
after a temporary write starts still permits rename and cleanup.

| From | Event / guard | To / effect |
|---|---|---|
| entry hit | matching stat and successful decode | used, return cached value |
| absent/stale/invalid | successful load | dirty, record stat and encoded value |
| refreshing | load rejects | caller failure; no new value committed |
| idle | dirty or missing entries, active scan | waiting |
| waiting | mkdir succeeds | held; write owner token |
| waiting | contention | inspect stale owner, wait 25ms, retry up to 100 times |
| waiting | cancelled/exhausted | skip save, warning |
| incomplete | grace elapsed | eligible for recovery |
| owned-dead | dead PID verified | eligible for immediate recovery |
| held | active | reload disk, recheck missing keys, merge |
| merging | active and serializable | write unique temporary file → rename |
| write failure | exception | remove temporary file, release, warn |
| committed | completion | release |

Residual concurrency risk: stale-lock recovery has separate stat/read/unlink/rmdir
operations, not an atomic identity-checked delete. A replacement between the final
check and unlink could be affected. This is not promoted to a confirmed bug here:
no deterministic regression reproducing that interleaving has been established.

## SQLite workers — `src/node/NodeSqlite.res`

States: unstarted, registered, responded/failed, exited. Query settlement and worker
liveness are distinct: a message resolves results before exit removes the worker.
Invariant: settle at most once; active registry tracks workers until exit.

| From | Event | To / effect |
|---|---|---|
| unstarted | scan aborted | resolve empty, create no worker |
| unstarted | spawn succeeds | registered |
| registered | message | resolve rows once; warn on failed response |
| registered | error | warn, resolve empty once |
| registered/responded/failed | exit | unregister, resolve empty if unsettled |
| registry populated | cancelAll | snapshot and clear registry, await termination |

## Picker and mouse parser — `src/Tui.res`

Lifecycle: loading, ready, load-failed, closed. Selection state is the product of
query, agent filter, selection index, scroll offset, expansion and timestamp mode.
Invariant: rendering clamps selection/offset; selection submission requires an
existing visible row. Streaming merges preserve selected identity when possible.
Cleanup is idempotent and removes timers/listeners, restores terminal and globals.

| From | Event | To / effect |
|---|---|---|
| loading/ready | receive group | merge/sort, refresh tools and visible list |
| loading | scan finishes with sessions | ready |
| loading | scan finishes empty | closed, cancel |
| loading | scan rejects | load-failed; picker remains cancellable |
| any open | query/filter change | reset selection and offset |
| any open | navigation/resize | clamp cursor and render |
| any open | enter/run with selected row | closed, copy/run action |
| any open | escape | closed, cancel |
| closed | late load callback | ignore |
| mouse idle | ESC[< | accumulating report |
| accumulating | M/m terminator or length >64 | idle; recognized wheel moves selection |

## Child process — `src/Launch.res`

States: spawning, attached, settled. Outcomes: Exited, Signaled, Failed.
Invariant: finish once, remove signal handlers on settlement. Parent consumes
SIGINT while attached; forwards SIGTERM/SIGHUP and awaits child closure.

| From | Event | To / effect |
|---|---|---|
| spawning | synchronous exception | settled Failed |
| spawning | spawn returns | attached, install handlers |
| attached | error | settled Failed |
| attached | close(code/signal/neither) | settled Exited/Signaled/Failed |
| settled | subsequent close/error | ignore |

## Parsing, selection and aggregation

`JsonLines` skips malformed records and propagates visitor exceptions.
Adapter parsers evolve partial metadata into `Session.t`; invalid records are
filtered at adapter boundaries. `SessionList` maps tool-qualified identity to the
newest record (later arrival wins timestamp ties). `Selection` transitions from
parsed query to exact matches, then prefix matches only if exact matches are
absent, yielding Found/Missing/Ambiguous. Tool-qualified IDs prevent cross-tool
collision. These are data reduction machines without background retries.

## Validation scope

SM-1 has a failing-before/passing-after regression. Existing cancellation,
cache-concurrency, picker, launch and parser tests exercise the other lifecycles.
This document records inspected contracts and explicitly separates demonstrated
failures from residual risks; it is not a proof of all filesystem interleavings.

## Follow-up audit — 2026-11-07

### Issue SM-2 — medium impact — fixed: cancelled work revived by restart

Evidence: `Cancellation_test` fills all eight `NodeFs` read slots, queues a task,
then calls cancel/start before releasing the slots. Before the fix, the task ran
and its promise resolved: the rejection assertion failed. `withReadSlot` checked
only the *current* controller after waiting, so it mistook a replacement scan's
active signal for its own authorization. It now captures its signal before the
wait and rejects if that signal was aborted. A second regression holds the first
eight bounded tasks behind a promise, cancels/restarts, then releases them and
asserts that the other sixteen never start. `AdapterUtil.mapBounded` now captures
the original signal too. These fixes belong together because both queued-work
machines previously treated cancellation as a reversible global boolean.

Impact: repeated scans in one process could execute cancelled queued work and
consume I/O or modify cache entries after restart. The CLI currently drains before
launching and does not offer an in-process rescan, so this is a shared-module bug
rather than evidence of an ordinary single-invocation CLI failure. Cache saving,
directory walking and SQLite creation still consult the current controller;
full overlapping-collector isolation remains outside the fixed contract.

### Shared read gate — `src/node/NodeFs.res`

States per request: new, queued, reserved, running, released; the gate stores an
active/reserved count and FIFO waiters. Invariant: at most eight slots are reserved;
a release transfers its reservation to a waiter without decrementing the count.
Exceptions and cancelled reservations release exactly once.

| From | Event / guard | To / effect |
|---|---|---|
| new | active <8 | reserved, increment active |
| new | active =8 | queued |
| queued | prior owner releases | reserved, count unchanged |
| reserved | original signal aborted | released, reject AbortError |
| reserved | original signal active | running |
| running | resolve/reject | released, transfer slot or decrement count |

### Stream decoder — `src/node/NodeFs.res`, `src/JsonLines.res`

States: accumulating, dropping oversized record, EOF, failed. Invariants: retained
record length is at most 64Mi characters; an oversized row cannot discard later
rows; a visitor exception propagates and destroys the stream. JSON decoding skips
malformed rows independently. BOM stripping applies to the first delivered row;
CR is removed from line endings. Decoder yields to input between chunks.

| From | Event | To / effect |
|---|---|---|
| accumulating | chunk without newline within limit | append tail |
| accumulating | newline within limit | deliver row, clear tail |
| accumulating | size exceeds limit | dropping, count skipped row, clear tail |
| dropping | newline | accumulating; discard oversized remainder |
| accumulating | EOF with tail | deliver final row, destroy stream |
| dropping | EOF | discard tail, destroy stream |
| any reading | stream/visitor exception | failed, destroy and propagate |

### Gemini replay — `src/adapters/Gemini.res`

State is metadata plus an ordered array of identified messages. Append with an
existing ID replaces that slot; snapshots replace the entire message array and
supply synthetic IDs for legacy anonymous records. Rewinds remove the target and
all following messages; an unknown target clears the array. These transitions
are input-driven and synchronous; there is no interleaving within a replay.

| Input | State change |
|---|---|
| raw identified message | insert or replace by ID |
| metadata / `$set` | update supplied metadata fields |
| snapshot messages | replace messages, preserve anonymous legacy records |
| `$rewindTo` known ID | retain prefix preceding ID |
| `$rewindTo` unknown ID | clear messages |

### OpenCode migration merge — `src/adapters/OpenCode.res`

Records from JSON and SQLite stores converge by session ID. Newer timestamps win;
equal timestamps prefer the later input. The authoritative record supplies the
resume target; title, cwd and preview can fall back to the other record. Nested
message pools share the global leaf read gate rather than reserving read slots
for whole session tasks, avoiding a parent/child slot deadlock.

| Existing state | Incoming | Result |
|---|---|---|
| absent | session | insert |
| present | newer/equal timestamp | incoming primary, existing metadata fallback |
| present | older timestamp | existing primary, incoming metadata fallback |

Follow-up validation: queued-read regression observed failing before the fix;
new cancellation regressions cover read reservation and pool scheduling across a
restart. No deterministic lock-reclamation failure has been established yet.
