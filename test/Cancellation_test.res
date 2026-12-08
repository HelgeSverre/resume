open TestSupport

@val external schedule: (unit => unit, int) => unit = "setTimeout"

let wait = milliseconds =>
  Promise.make((resolve, _reject) => schedule(() => resolve(), milliseconds))

let encode = JSON.Encode.string
let decode = JSON.Decode.string

test("a cancelled SQLite query creates no late worker", async _context => {
  ScanControl.start()
  let before = NodeSqlite.activeWorkerCount()
  ScanControl.cancel()
  let rows = await NodeSqlite.query("/does-not-exist/resume.db", "SELECT 1")
  let after = NodeSqlite.activeWorkerCount()
  ScanControl.start()
  equal(rows->Array.length, 0)
  equal(after, before)
})

test("cancelling while the cache lock is held does not wait for retries", async context => {
  let home = await fixture(context, "resume-cancel-")
  let file = NodePath.join(home, "session.json")
  await writeFile(file, "fixture")

  ScanControl.start()
  let cache = await Cache.loadCache(home)
  let _ = await Cache.cachedValue(cache, ~namespace="cancel", file, ~encode, ~decode, async _ =>
    "value"
  )

  let lock = NodePath.joinMany([home, ".cache", "resume", "sessions-cache-v2.json.lock"])
  await mkdir(lock)
  await writeFile(NodePath.join(lock, "owner"), Int.toString(NodeProcess.pid) ++ ":test")

  let started = Date.now()
  let pending = Cache.saveCache(cache)
  await wait(10)
  ScanControl.cancel()
  await pending
  let elapsed = Date.now() -. started
  ScanControl.start()

  // The old 100-attempt lock loop waited about 2.5 seconds even after a
  // picker closed. The cancellation-aware loop should finish on its next
  // 25ms retry boundary, leaving a generous margin for loaded CI hosts.
  ok(elapsed < 500.)
  equal(await NodeFs.exists(cache.path), false)
})

test("queued reads remain cancelled after a fresh scan starts", async _ => {
  ScanControl.start()
  // Occupy all slots without filesystem timing dependencies.
  for _ in 1 to 8 {
    await NodeFs.acquire()
  }
  let ran = ref(false)
  let pending = NodeFs.withReadSlot(async () => {ran.contents = true})
  ScanControl.cancel()
  ScanControl.start()
  for _ in 1 to 8 {
    NodeFs.release()
  }
  let rejected = ref(false)
  try {await pending} catch {
  | _ => rejected.contents = true
  }
  ok(rejected.contents)
  equal(ran.contents, false)
})

test("cancelled bounded pools do not schedule into a restarted scan", async _ => {
  ScanControl.start()
  let started = ref(0)
  let unblock = ref(() => ())
  let gate = Promise.make((resolve, _) => unblock.contents = resolve)
  let pending = AdapterUtil.mapBounded(Array.make(~length=24, 1), async _ => {
    started.contents = started.contents + 1
    await gate
  })
  await wait(1)
  ScanControl.cancel()
  ScanControl.start()
  unblock.contents()
  let results = await pending
  equal(started.contents, 8)
  equal(results->Array.length, 8)
})
