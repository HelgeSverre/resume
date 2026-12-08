let resumeArgsForMode = mode =>
  switch mode {
  | Some("bypassPermissions") => Some(["--dangerously-skip-permissions"])
  | Some(("acceptEdits" | "auto" | "dontAsk" | "plan" | "manual") as mode) =>
    Some(["--permission-mode", mode])
  | _ => None
  }

let parseClaudeFile = async path => {
  let id = ref(None)
  let generatedTitle = ref(None)
  let promptTitle = ref(None)
  let customTitle = ref(None)
  let messageCount = ref(0)
  let updatedAtMs = ref(0.0)
  let preview = ref("")
  let firstCwd = ref(None)
  let lastMessageCwd = ref(None)
  let permissionMode = ref(None)

  await JsonLines.forEach(path, json => {
    let timestamp = JsonUtil.msAt(json, ["timestamp"])
    if timestamp > 0.0 {
      updatedAtMs.contents = Math.max(updatedAtMs.contents, timestamp)
    }
    if id.contents == None {
      id.contents = JsonUtil.stringAt(json, ["sessionId"])
    }
    if firstCwd.contents == None {
      firstCwd.contents = JsonUtil.stringAt(json, ["cwd"])
    }
    switch JsonUtil.stringAt(json, ["type"]) {
    | Some("permission-mode") =>
      switch JsonUtil.stringAt(json, ["permissionMode"])->Option.flatMap(JsonUtil.nonEmpty) {
      | Some(mode) => permissionMode.contents = Some(mode)
      | None => ()
      }
    | Some("custom-title") =>
      switch JsonUtil.stringAt(json, ["customTitle"])->Option.flatMap(JsonUtil.nonEmpty) {
      | Some(title) => customTitle.contents = Some(title)
      | None => ()
      }
    | Some("ai-title") =>
      generatedTitle.contents =
        JsonUtil.stringAt(json, ["aiTitle"])->Option.flatMap(JsonUtil.nonEmpty)
    | Some("last-prompt") =>
      promptTitle.contents =
        JsonUtil.stringAt(json, ["lastPrompt"])->Option.flatMap(JsonUtil.nonEmpty)
    | Some("user") | Some("assistant") =>
      switch JsonUtil.stringAt(json, ["permissionMode"])->Option.flatMap(JsonUtil.nonEmpty) {
      | Some(mode) => permissionMode.contents = Some(mode)
      | None => ()
      }
      let isMeta =
        json
        ->JSON.Decode.object
        ->Option.flatMap(obj => obj->Dict.get("isMeta"))
        ->Option.flatMap(JSON.Decode.bool)
        ->Option.getOr(false)
      if !isMeta {
        messageCount.contents = messageCount.contents + 1
        preview.contents = JsonUtil.textAt(json, ["message", "content"])->JsonUtil.preview
        switch JsonUtil.stringAt(json, ["cwd"])->Option.flatMap(JsonUtil.nonEmpty) {
        | Some(cwd) => lastMessageCwd.contents = Some(cwd)
        | None => ()
        }
      }
    | _ => ()
    }
  })

  let id = id.contents->Option.getOr(NodePath.basename(path, ".jsonl"))
  let title =
    customTitle.contents
    ->Option.orElse(generatedTitle.contents)
    ->Option.orElse(promptTitle.contents)
    ->Option.getOr("")
  let cwd = lastMessageCwd.contents->Option.orElse(firstCwd.contents)
  let title = JsonUtil.compact(Some(title == "" ? preview.contents : title), ~fallback=id)

  switch resumeArgsForMode(permissionMode.contents) {
  | Some(resumeArgs) => {
      Session.id,
      tool: Claude,
      title,
      messageCount: messageCount.contents,
      updatedAtMs: updatedAtMs.contents,
      cwd,
      path,
      preview: preview.contents,
      resumeArgs,
    }
  | None => {
      Session.id,
      tool: Claude,
      title,
      messageCount: messageCount.contents,
      updatedAtMs: updatedAtMs.contents,
      cwd,
      path,
      preview: preview.contents,
    }
  }
}

let collectClaude = async (~onSessions=_ => (), home, cache) => {
  await AdapterUtil.collectCachedSessions(
    ~root=NodePath.joinMany([home, ".claude", "projects"]),
    ~matches=path => path->String.endsWith(".jsonl") && !NodePath.hasSegment(path, "subagents"),
    ~namespace="claude-session-v5",
    ~parse=parseClaudeFile,
    ~onSessions,
    cache,
  )
}
