type parsed = {
  id: string,
  messageCount: int,
  updatedAtMs: float,
  cwd: option<string>,
  path: string,
  preview: string,
  resumeArgs: option<array<string>>,
}

type indexEntry = {
  title: string,
  updatedAtMs: float,
}

let encodeParsed = (p: parsed): JSON.t => {
  let fields = [
    ("id", JsonUtil.string(p.id)),
    ("messageCount", JsonUtil.int(p.messageCount)),
    ("updatedAtMs", JsonUtil.float(p.updatedAtMs)),
    ("cwd", JsonUtil.nullableString(p.cwd)),
    ("path", JsonUtil.string(p.path)),
    ("preview", JsonUtil.string(p.preview)),
  ]
  switch p.resumeArgs {
  | Some(args) if args->Array.length > 0 =>
    fields->Array.push(("resumeArgs", JSON.Encode.array(args->Array.map(JSON.Encode.string))))
  | _ => ()
  }
  JsonUtil.object(fields)
}

module D = JsonCombinators.Json.Decode

let parsedDecoder = D.object(field => {
  id: field.required("id", D.string),
  messageCount: field.optional("messageCount", D.float)->Option.mapOr(0, Float.toInt),
  updatedAtMs: field.optional("updatedAtMs", D.float)->Option.getOr(0.0),
  cwd: field.optional("cwd", D.option(D.string))->Option.getOr(None),
  path: field.optional("path", D.string)->Option.getOr(""),
  preview: field.optional("preview", D.string)->Option.getOr(""),
  resumeArgs: switch field.optional("resumeArgs", D.option(D.array(D.string)))->Option.getOr(None) {
  | Some(args) if args->Array.length > 0 => Some(args)
  | _ => None
  },
})

let decodeParsed = json => JsonUtil.decode(json, parsedDecoder)

let rolloutId = path =>
  NodePath.basename(path, ".jsonl")->String.replaceRegExp(/^.*-([0-9a-f]{8}-[0-9a-f-]{27})$/i, "$1")

let resumeArgsForPolicies = (~sandboxPolicy, ~approvalPolicy) => {
  let args = []
  switch sandboxPolicy {
  | Some(("danger-full-access" | "read-only") as mode) =>
    args->Array.push("--sandbox")
    args->Array.push(mode)
  | _ => ()
  }
  switch approvalPolicy {
  | Some("never") =>
    args->Array.push("--ask-for-approval")
    args->Array.push("never")
  | _ => ()
  }
  args->Array.length > 0 ? Some(args) : None
}

let parseCodexFile = async path => {
  let id = ref(None)
  let cwd = ref(None)
  let messageCount = ref(0)
  let updatedAtMs = ref(0.0)
  let preview = ref("")
  let approvalPolicy = ref(None)
  let sandboxPolicy = ref(None)

  await JsonLines.forEach(path, json => {
    let timestamp = JsonUtil.msAt(json, ["timestamp"])
    if timestamp > 0.0 {
      updatedAtMs.contents = Math.max(updatedAtMs.contents, timestamp)
    }
    switch JsonUtil.stringAt(json, ["type"]) {
    | Some("session_meta") if id.contents == None =>
      id.contents = JsonUtil.stringAt(json, ["payload", "id"])
      cwd.contents = JsonUtil.stringAt(json, ["payload", "cwd"])
    | Some("turn_context") =>
      // A resumed session can move between worktrees. session_meta retains its
      // original directory; turn_context describes the current turn instead.
      switch JsonUtil.stringAt(json, ["payload", "cwd"])->Option.flatMap(JsonUtil.nonEmpty) {
      | Some(current) => cwd.contents = Some(current)
      | None => ()
      }
      switch JsonUtil.stringAt(json, ["payload", "approval_policy"])->Option.flatMap(
        JsonUtil.nonEmpty,
      ) {
      | Some(policy) => approvalPolicy.contents = Some(policy)
      | None => ()
      }
      switch JsonUtil.stringAt(json, ["payload", "sandbox_policy", "type"])
      ->Option.orElse(JsonUtil.stringAt(json, ["payload", "sandbox_policy"]))
      ->Option.flatMap(JsonUtil.nonEmpty) {
      | Some(policy) => sandboxPolicy.contents = Some(policy)
      | None => ()
      }
    | Some("response_item") =>
      switch JsonUtil.stringAt(json, ["payload", "role"]) {
      | Some("user") | Some("assistant") =>
        messageCount.contents = messageCount.contents + 1
        preview.contents = JsonUtil.textAt(json, ["payload", "content"])->JsonUtil.preview
      | _ => ()
      }
    | _ => ()
    }
  })

  {
    id: id.contents->Option.getOr(rolloutId(path)),
    messageCount: messageCount.contents,
    updatedAtMs: updatedAtMs.contents,
    cwd: cwd.contents,
    path,
    preview: preview.contents,
    resumeArgs: resumeArgsForPolicies(
      ~sandboxPolicy=sandboxPolicy.contents,
      ~approvalPolicy=approvalPolicy.contents,
    ),
  }
}

let collectCodex = async (~onSessions=_ => (), home, cache) => {
  let codexDir = NodePath.join(home, ".codex")
  let indexPath = NodePath.join(codexDir, "session_index.jsonl")
  let index = Dict.make()

  if await NodeFs.exists(indexPath) {
    let rows = await AdapterUtil.readIndex(indexPath)
    rows->Array.forEach(row => {
      switch JsonUtil.stringAt(row, ["id"]) {
      | Some(id) =>
        index->Dict.set(
          id,
          {
            title: JsonUtil.stringAt(row, ["thread_name"])->Option.getOr(id),
            updatedAtMs: JsonUtil.msAt(row, ["updated_at"]),
          },
        )
      | None => ()
      }
    })
  }

  let sessionFiles = Array.concat(
    await AdapterUtil.walkFiles(NodePath.join(codexDir, "sessions"), path =>
      path->String.endsWith(".jsonl")
    ),
    await AdapterUtil.walkFiles(NodePath.join(codexDir, "archived_sessions"), path =>
      path->String.endsWith(".jsonl")
    ),
  )
  let orderedFiles = await AdapterUtil.sortFilesNewestFirst(sessionFiles)

  let byId: Dict.t<Session.t> = Dict.make()
  let parsedTimes: Dict.t<float> = Dict.make()
  let pendingBatch = []
  let flush = () => {
    if pendingBatch->Array.length > 0 {
      onSessions(pendingBatch->Array.copy)
      let _ = pendingBatch->Array.splice(~start=0, ~remove=pendingBatch->Array.length, ~insert=[])
    }
  }

  let _ = await AdapterUtil.mapBounded(orderedFiles, async ((path, statInfo)) => {
    try {
      let parsed = await Cache.cachedValue(
        cache,
        ~namespace="codex-file-v4",
        ~statInfo?,
        path,
        ~encode=encodeParsed,
        ~decode=decodeParsed,
        parseCodexFile,
      )
      let indexed = index->Dict.get(parsed.id)

      let title = switch indexed {
      | Some(entry) => entry.title
      | None => JsonUtil.compact(Some(parsed.preview), ~fallback=parsed.id)
      }

      let updatedAtMs = switch indexed {
      | Some(entry) => Math.max(parsed.updatedAtMs, entry.updatedAtMs)
      | None => parsed.updatedAtMs
      }

      let candidate = switch parsed.resumeArgs {
      | Some(resumeArgs) => {
          Session.id: parsed.id,
          tool: Codex,
          title,
          messageCount: parsed.messageCount,
          updatedAtMs,
          cwd: parsed.cwd,
          path: parsed.path,
          preview: parsed.preview,
          resumeArgs,
        }
      | None => {
          Session.id: parsed.id,
          tool: Codex,
          title,
          messageCount: parsed.messageCount,
          updatedAtMs,
          cwd: parsed.cwd,
          path: parsed.path,
          preview: parsed.preview,
        }
      }
      // Index timestamps apply to both copies; compare their own transcript
      // timestamps so an index rename cannot mask a newer active rollout.
      switch parsedTimes->Dict.get(parsed.id) {
      | Some(existing) if existing >= parsed.updatedAtMs => ()
      | _ =>
        parsedTimes->Dict.set(parsed.id, parsed.updatedAtMs)
        byId->Dict.set(parsed.id, candidate)
        pendingBatch->Array.push(candidate)
        if pendingBatch->Array.length >= AdapterUtil.streamBatchSize {
          flush()
        }
      }
    } catch {
    | _ => Diagnostics.warn("Warning: skipped an unreadable Codex session")
    }
  })

  index
  ->Dict.keysToArray
  ->Array.forEach(id => {
    if byId->Dict.get(id) == None {
      let entry = index->Dict.get(id)->Option.getOr({title: id, updatedAtMs: 0.0})
      let session = {
        Session.id,
        tool: Codex,
        title: entry.title,
        messageCount: 0,
        updatedAtMs: entry.updatedAtMs,
        cwd: None,
        path: indexPath,
        preview: "",
      }
      byId->Dict.set(id, session)
      pendingBatch->Array.push(session)
    }
  })
  flush()

  byId->Dict.valuesToArray
}
