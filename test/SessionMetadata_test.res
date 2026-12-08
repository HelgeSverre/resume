open TestSupport

test("Codex resumed sessions show the current turn directory", async context => {
  let home = await fixture(context, "resume-codex-cwd-")
  let path = NodePath.join(home, "rollout.jsonl")
  await writeFile(
    path,
    "{\"type\":\"session_meta\",\"timestamp\":\"2026-01-01T00:00:00Z\",\"payload\":{\"id\":\"resumed\",\"cwd\":\"/old-project\"}}\n" ++ "{\"type\":\"turn_context\",\"timestamp\":\"2026-11-06T12:00:00Z\",\"payload\":{\"cwd\":\"/current-project\"}}\n",
  )
  equal((await Codex.parseCodexFile(path)).cwd, Some("/current-project"))
})

test("Codex updated time cannot move backwards with out-of-order records", async context => {
  let home = await fixture(context, "resume-codex-updated-")
  let path = NodePath.join(home, "rollout.jsonl")
  await writeFile(
    path,
    "{\"type\":\"session_meta\",\"timestamp\":\"2026-11-06T12:00:00Z\",\"payload\":{\"id\":\"resumed\"}}\n" ++ "{\"type\":\"response_item\",\"timestamp\":\"2026-01-01T00:00:00Z\",\"payload\":{\"role\":\"assistant\",\"content\":\"delayed record\"}}\n",
  )
  equal(
    (await Codex.parseCodexFile(path)).updatedAtMs,
    JsonUtil.msFromString("2026-11-06T12:00:00Z"),
  )
})

test("Codex refreshes cached metadata from the previous parser", async context => {
  let home = await fixture(context, "resume-codex-metadata-cache-")
  let directory = NodePath.joinMany([home, ".codex", "sessions"])
  await mkdir(directory)
  let path = NodePath.join(directory, "rollout.jsonl")
  await writeFile(
    path,
    "{\"type\":\"session_meta\",\"timestamp\":\"2026-01-01T00:00:00Z\",\"payload\":{\"id\":\"resumed\",\"cwd\":\"/old-project\"}}\n" ++ "{\"type\":\"turn_context\",\"timestamp\":\"2026-11-06T12:00:00Z\",\"payload\":{\"cwd\":\"/current-project\"}}\n",
  )
  let cache = await Cache.loadCache(home)
  let _ = await Cache.cachedValue(
    cache,
    ~namespace="codex-file-v2",
    path,
    ~encode=Codex.encodeParsed,
    ~decode=Codex.decodeParsed,
    async _ => {
      Codex.id: "resumed",
      cwd: Some("/old-project"),
      messageCount: 0,
      updatedAtMs: 0.,
      preview: "",
      path,
      resumeArgs: None,
    },
  )
  let sessions = await Codex.collectCodex(home, cache)
  equal(sessions->Array.length, 1)
  let session = sessions[0]->Option.getOrThrow
  equal(session.cwd, Some("/current-project"))
})

test(
  "Codex ignores empty turn directories without losing the latest valid folder",
  async context => {
    let home = await fixture(context, "resume-codex-empty-cwd-")
    let path = NodePath.join(home, "rollout.jsonl")
    await writeFile(
      path,
      "{\"type\":\"session_meta\",\"payload\":{\"id\":\"resumed\",\"cwd\":\"/old-project\"}}\n" ++
      "{\"type\":\"turn_context\",\"payload\":{\"cwd\":\"/current-project\"}}\n" ++
      "{\"type\":\"turn_context\",\"payload\":{\"cwd\":\"   \"}}\n" ++ "{\"type\":\"turn_context\",\"payload\":{}}\n",
    )
    equal((await Codex.parseCodexFile(path)).cwd, Some("/current-project"))
  },
)

test("Claude preserves bypassPermissions and explicit permission modes", async context => {
  let home = await fixture(context, "resume-claude-perm-")
  let bypassPath = NodePath.join(home, "bypass.jsonl")
  await writeFile(
    bypassPath,
    "{\"type\":\"user\",\"sessionId\":\"bypass-id\",\"cwd\":\"/repo\",\"permissionMode\":\"bypassPermissions\",\"message\":{\"content\":\"hi\"}}\n",
  )
  let bypass = await Claude.parseClaudeFile(bypassPath)
  equal(
    Session.copyCommand(bypass),
    "cd /repo && claude --resume bypass-id --dangerously-skip-permissions",
  )

  let switchedPath = NodePath.join(home, "switched.jsonl")
  await writeFile(
    switchedPath,
    "{\"type\":\"permission-mode\",\"permissionMode\":\"plan\"}\n" ++ "{\"type\":\"user\",\"sessionId\":\"switch-id\",\"permissionMode\":\"auto\",\"message\":{\"content\":\"hi\"}}\n",
  )
  let switched = await Claude.parseClaudeFile(switchedPath)
  equal(Session.copyCommand(switched), "claude --resume switch-id --permission-mode auto")

  let defaultPath = NodePath.join(home, "default.jsonl")
  await writeFile(
    defaultPath,
    "{\"type\":\"permission-mode\",\"permissionMode\":\"default\"}\n" ++ "{\"type\":\"user\",\"sessionId\":\"default-id\",\"message\":{\"content\":\"hi\"}}\n",
  )
  let defaultSession = await Claude.parseClaudeFile(defaultPath)
  equal(Session.copyCommand(defaultSession), "claude --resume default-id")
  equal(defaultSession.resumeArgs, None)
})

test("Codex preserves non-default sandbox and approval policies", async context => {
  let home = await fixture(context, "resume-codex-perm-")
  let directory = NodePath.joinMany([home, ".codex", "sessions"])
  await mkdir(directory)

  let dangerPath = NodePath.join(directory, "danger.jsonl")
  await writeFile(
    dangerPath,
    "{\"type\":\"session_meta\",\"payload\":{\"id\":\"danger-id\",\"cwd\":\"/repo\"}}\n" ++ "{\"type\":\"turn_context\",\"payload\":{\"approval_policy\":\"never\",\"sandbox_policy\":{\"type\":\"danger-full-access\"}}}\n",
  )

  let defaultPath = NodePath.join(directory, "default.jsonl")
  await writeFile(
    defaultPath,
    "{\"type\":\"session_meta\",\"payload\":{\"id\":\"default-id\",\"cwd\":\"/repo\"}}\n" ++ "{\"type\":\"turn_context\",\"payload\":{\"approval_policy\":\"on-request\",\"sandbox_policy\":{\"type\":\"workspace-write\"}}}\n",
  )

  let sessions = await Codex.collectCodex(home, await Cache.loadCache(home))
  let danger = sessions->Array.find(s => s.id == "danger-id")->Option.getOrThrow
  let defaultSession = sessions->Array.find(s => s.id == "default-id")->Option.getOrThrow

  equal(
    Session.copyCommand(danger),
    "cd /repo && codex resume --sandbox danger-full-access --ask-for-approval never danger-id",
  )
  equal(Session.copyCommand(defaultSession), "cd /repo && codex resume default-id")
  equal(defaultSession.resumeArgs, None)
})
