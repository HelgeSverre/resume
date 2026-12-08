// Bounded task scheduling shared by file collectors and cache maintenance.
@val external promiseAll: array<promise<'a>> => promise<array<'a>> = "Promise.all"

let map = async (~shouldContinue=() => true, items: array<'a>, fn: 'a => promise<'b>): array<
  'b,
> => {
  let results: array<option<'b>> = Array.make(~length=items->Array.length, None)
  let next = ref(0)
  let failure = ref(None)
  let worker = async () => {
    while next.contents < items->Array.length && failure.contents == None && shouldContinue() {
      let index = next.contents
      next.contents = index + 1
      switch items->Array.get(index) {
      | Some(item) =>
        try {results[index] = Some(await fn(item))} catch {
        | error =>
          if failure.contents == None {
            failure.contents = Some(error)
          }
        }
      | None => ()
      }
    }
  }
  let _ = await promiseAll(
    Array.make(~length=min(8, items->Array.length), ())->Array.map(_ => worker()),
  )
  switch failure.contents {
  | Some(error) => throw(error)
  | None => results->Array.filterMap(value => value)
  }
}
