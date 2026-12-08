type adapter = {
  tool: Session.tool,
  collect: (string, Cache.t, ~onSessions: array<Session.t> => unit=?) => promise<array<Session.t>>,
}

let registry = [
  {
    tool: Claude,
    collect: (home, cache, ~onSessions=?) => Claude.collectClaude(~onSessions?, home, cache),
  },
  {
    tool: Codex,
    collect: (home, cache, ~onSessions=?) => Codex.collectCodex(~onSessions?, home, cache),
  },
  {
    tool: Amp,
    collect: (home, cache, ~onSessions=?) => Amp.collectAmp(~onSessions?, home, cache),
  },
  {
    tool: OpenCode,
    collect: (home, cache, ~onSessions as _=?) => OpenCode.collectOpenCode(home, cache),
  },
  {tool: Kimi, collect: (home, cache, ~onSessions as _=?) => Kimi.collectKimi(home, cache)},
  {
    tool: Copilot,
    collect: (home, cache, ~onSessions=?) => Copilot.collectCopilot(~onSessions?, home, cache),
  },
  {tool: Junie, collect: (home, cache, ~onSessions as _=?) => Junie.collectJunie(home, cache)},
  {
    tool: Pi,
    collect: (home, cache, ~onSessions=?) => Pi.collectPi(~onSessions?, home, cache),
  },
  {
    tool: Antigravity,
    collect: (home, _cache, ~onSessions as _=?) => Antigravity.collectAntigravity(home),
  },
  {tool: Gemini, collect: (home, _cache, ~onSessions as _=?) => Gemini.collectGemini(home)},
  {tool: Vibe, collect: (home, _cache, ~onSessions as _=?) => Vibe.collectVibe(home)},
  {tool: Kilo, collect: (home, _cache, ~onSessions as _=?) => SqliteAgents.collectKilo(home)},
  {tool: Hermes, collect: (home, _cache, ~onSessions as _=?) => SqliteAgents.collectHermes(home)},
  {tool: Devin, collect: (home, _cache, ~onSessions as _=?) => SqliteAgents.collectDevin(home)},
  {
    tool: Pool,
    collect: (home, cache, ~onSessions=?) => Pool.collectPool(~onSessions?, home, cache),
  },
]

// One failing adapter must never take down the whole listing.
// Keep `onSessions` optional and last so older benchmark callers invoking
// `collectOne(home, cache, adapter)` remain ABI-compatible.
let collectOne = async (home, cache, adapter, ~onSessions=_ => ()) => {
  let emitted = ref(false)
  let emit = sessions => {
    if sessions->Array.length > 0 {
      emitted.contents = true
      onSessions(sessions)
    }
  }
  switch await adapter.collect(home, cache, ~onSessions=emit) {
  | sessions =>
    if !emitted.contents && sessions->Array.length > 0 {
      onSessions(sessions)
    }
    sessions
  | exception _ =>
    Diagnostics.warn(`Warning: ${Session.toolName(adapter.tool)} adapter failed`)
    []
  }
}

let collectSessionsFromHome = async (~onSessions=_ => (), home) => {
  ScanControl.start()
  let cache = await Cache.loadCache(home)
  let groups = await AdapterUtil.all(
    registry->Array.map(async adapter => {
      await collectOne(home, cache, adapter, ~onSessions)
    }),
  )
  await Cache.saveCache(cache)
  groups->Array.flat
}
