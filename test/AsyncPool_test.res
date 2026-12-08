open TestSupport

@val external schedule: (unit => unit, int) => unit = "setTimeout"
let wait = ms => Promise.make((resolve, _) => schedule(() => resolve(), ms))

test("pool failure drains active tasks and stops queued tasks", async _ => {
  let started = ref(0)
  let finished = ref(0)
  let failed = ref(false)
  try {
    let _ = await AsyncPool.map(
      Array.make(~length=20, ())->Array.mapWithIndex((_, i) => i),
      async i => {
        started.contents = started.contents + 1
        if i == 0 {
          await wait(1)
          throw(Failure("task failed"))
        }
        await wait(20)
        finished.contents = finished.contents + 1
        i
      },
    )
  } catch {
  | _ => failed.contents = true
  }
  ok(failed.contents)
  equal(finished.contents, 7)
  equal(started.contents, 8)
  await wait(30)
  equal(started.contents, 8)
})
