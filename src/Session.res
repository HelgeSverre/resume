type tool =
  | Claude
  | Codex
  | Junie
  | Pi
  | Amp
  | OpenCode
  | Kimi
  | Copilot
  | Antigravity
  | Gemini
  | Vibe
  | Kilo
  | Hermes
  | Devin
  | Pool

type t = {
  id: string,
  tool: tool,
  title: string,
  messageCount: int,
  updatedAtMs: float,
  cwd: option<string>,
  path: string,
  preview: string,
  resumeArgs?: array<string>,
}

@send external replaceAll: (string, string, string) => string = "replaceAll"
@send external toLowerCase: string => string = "toLowerCase"
@send external includes: (string, string) => bool = "includes"
@send external split: (string, string) => array<string> = "split"
@send external trim: string => string = "trim"
@new external makeDate: float => 'date = "Date"
@send external getFullYear: 'date => int = "getFullYear"
@send external getMonth: 'date => int = "getMonth"
@send external getDate: 'date => int = "getDate"
@send external getHours: 'date => int = "getHours"
@send external getMinutes: 'date => int = "getMinutes"
@send external getSeconds: 'date => int = "getSeconds"

let isSafeShellWord: string => bool = %raw(`value => /^[A-Za-z0-9_./:-]+$/.test(value)`)

let toolToString = tool =>
  switch tool {
  | Claude => "Claude"
  | Codex => "Codex"
  | Junie => "Junie"
  | Pi => "Pi"
  | Amp => "Amp"
  | OpenCode => "OpenCode"
  | Kimi => "Kimi"
  | Copilot => "Copilot"
  | Antigravity => "Antigravity"
  | Gemini => "Gemini"
  | Vibe => "Vibe"
  | Kilo => "Kilo"
  | Hermes => "Hermes"
  | Pool => "Poolside"
  | Devin => "Devin"
  }

let toolName = tool =>
  switch tool {
  | Pool => "pool"
  | other => toolToString(other)->toLowerCase
  }

let toolFromName = name =>
  switch name {
  | "claude" => Some(Claude)
  | "codex" => Some(Codex)
  | "junie" => Some(Junie)
  | "pi" => Some(Pi)
  | "amp" => Some(Amp)
  | "opencode" => Some(OpenCode)
  | "kimi" => Some(Kimi)
  | "copilot" => Some(Copilot)
  | "antigravity" => Some(Antigravity)
  | "gemini" => Some(Gemini)
  | "vibe" => Some(Vibe)
  | "kilo" => Some(Kilo)
  | "hermes" => Some(Hermes)
  | "pool" => Some(Pool)
  | "devin" => Some(Devin)
  | _ => None
  }

let shellQuote = value => {
  let safe = replaceAll(value, "'", "'\\''")
  switch isSafeShellWord(value) {
  | true => value
  | false => "'" ++ safe ++ "'"
  }
}

type launchSpec = {executable: string, args: array<string>, cwd: option<string>}

let launchSpec = (session: t): launchSpec => {
  let extraArgs = session.resumeArgs->Option.getOr([])
  let (executable, args) = switch session.tool {
  | Claude => ("claude", Array.concat(["--resume", session.id], extraArgs))
  | Codex => ("codex", Array.concat(Array.concat(["resume"], extraArgs), [session.id]))
  | Junie => ("junie", Array.concat(["--resume", "--session-id", session.id], extraArgs))
  | Pi => ("pi", Array.concat(["--session", session.id], extraArgs))
  | Amp => ("amp", Array.concat(["threads", "continue", session.id], extraArgs))
  | OpenCode => ("opencode", Array.concat(["--session", session.id], extraArgs))
  | Kimi => ("kimi", Array.concat(["--session", session.id], extraArgs))
  | Copilot => ("copilot", Array.concat(["--resume", session.id], extraArgs))
  | Antigravity => ("agy", Array.concat(["--conversation", session.id], extraArgs))
  | Gemini => ("gemini", Array.concat(["--session-file", session.path], extraArgs))
  | Vibe => ("vibe", Array.concat(["--resume", session.id], extraArgs))
  | Kilo => ("kilo", Array.concat(["--session", session.id], extraArgs))
  | Hermes => ("hermes", Array.concat(["--resume", session.id], extraArgs))
  | Pool => ("pool", Array.concat(["--resume", session.id], extraArgs))
  | Devin => ("devin", Array.concat(["--resume", session.id], extraArgs))
  }
  {executable, args, cwd: session.cwd}
}

let resumeCommand = (session: t) => {
  let spec = launchSpec(session)
  Array.concat([shellQuote(spec.executable)], spec.args->Array.map(shellQuote))->Array.join(" ")
}

let copyCommand = (session: t) =>
  switch session.cwd {
  | Some(cwd) => "cd " ++ shellQuote(cwd) ++ " && " ++ resumeCommand(session)
  | None => resumeCommand(session)
  }

let searchableText = session =>
  [
    toolName(session.tool),
    session.id,
    session.title,
    switch session.cwd {
    | Some(cwd) => cwd
    | None => ""
    },
    session.preview,
  ]
  ->Array.join(" ")
  ->toLowerCase

let matchesQuery = (session, query) => {
  let haystack = searchableText(session)
  query
  ->toLowerCase
  ->trim
  ->split(" ")
  ->Array.filter(token => token != "")
  ->Array.every(token => includes(haystack, token))
}

let timeAgo = (~nowMs, ~thenMs) => {
  let rawSeconds = Float.toInt((nowMs -. thenMs) /. 1000.)
  let seconds = if rawSeconds < 0 {
    0
  } else {
    rawSeconds
  }

  if seconds < 60 {
    Int.toString(seconds) ++ "s ago"
  } else if seconds < 3600 {
    Int.toString(seconds / 60) ++ "m ago"
  } else if seconds < 86400 {
    Int.toString(seconds / 3600) ++ "h ago"
  } else {
    Int.toString(seconds / 86400) ++ "d ago"
  }
}

let pad2 = value =>
  if value < 10 {
    "0" ++ Int.toString(value)
  } else {
    Int.toString(value)
  }

let exactTimestamp = timestampMs => {
  let date = makeDate(timestampMs)
  Int.toString(getFullYear(date)) ++
  "-" ++
  pad2(getMonth(date) + 1) ++
  "-" ++
  pad2(getDate(date)) ++
  " " ++
  pad2(getHours(date)) ++
  ":" ++
  pad2(getMinutes(date)) ++
  ":" ++
  pad2(getSeconds(date))
}

let encodeTool = tool => JSON.Encode.string(toolName(tool))

module D = JsonCombinators.Json.Decode

// Decode a tool from its cli name, failing the whole decode on an unknown name.
let toolDecoder = D.string->D.flatMap(name =>
  switch toolFromName(name) {
  | Some(tool) => D.custom(_ => tool)
  | None => D.custom(json => D.Error.expected("a known tool name", json))
  }
)

let encode = (session: t): JSON.t => {
  let fields = [
    ("id", JSON.Encode.string(session.id)),
    ("tool", encodeTool(session.tool)),
    ("title", JSON.Encode.string(session.title)),
    ("messageCount", JSON.Encode.float(Int.toFloat(session.messageCount))),
    ("updatedAtMs", JSON.Encode.float(session.updatedAtMs)),
    (
      "cwd",
      switch session.cwd {
      | Some(cwd) => JSON.Encode.string(cwd)
      | None => JSON.Encode.null
      },
    ),
    ("path", JSON.Encode.string(session.path)),
    ("preview", JSON.Encode.string(session.preview)),
  ]
  switch session.resumeArgs {
  | Some(args) if args->Array.length > 0 =>
    fields->Array.push(("resumeArgs", JSON.Encode.array(args->Array.map(JSON.Encode.string))))
  | _ => ()
  }
  JSON.Encode.object(Dict.fromArray(fields))
}

let decoder = D.object(field => {
  let id = field.required("id", D.string)
  let tool = field.required("tool", toolDecoder)
  let title = field.optional("title", D.string)->Option.getOr("")
  let messageCount = field.optional("messageCount", D.float)->Option.mapOr(0, Float.toInt)
  let updatedAtMs = field.optional("updatedAtMs", D.float)->Option.getOr(0.0)
  // `option` so an explicit `cwd: null` decodes to None (optional alone rejects null).
  let cwd = field.optional("cwd", D.option(D.string))->Option.getOr(None)
  let path = field.optional("path", D.string)->Option.getOr("")
  let preview = field.optional("preview", D.string)->Option.getOr("")
  switch field.optional("resumeArgs", D.option(D.array(D.string)))->Option.getOr(None) {
  | Some(resumeArgs) if resumeArgs->Array.length > 0 => {
      id,
      tool,
      title,
      messageCount,
      updatedAtMs,
      cwd,
      path,
      preview,
      resumeArgs,
    }
  | _ => {
      id,
      tool,
      title,
      messageCount,
      updatedAtMs,
      cwd,
      path,
      preview,
    }
  }
})

let decode = (json: JSON.t): option<t> => JsonUtil.decode(json, decoder)

let encodeOption = value =>
  switch value {
  | Some(session) => encode(session)
  | None => JSON.Encode.null
  }

let decodeOption = json =>
  if json == JSON.Null {
    Some(None)
  } else {
    decode(json)->Option.map(session => Some(session))
  }
