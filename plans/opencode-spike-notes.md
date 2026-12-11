# OpenCode API Spike Notes (Task 0)

Verified live against `opencode 1.17.18` (`opencode serve`, isolated
`XDG_CONFIG_HOME`/`XDG_DATA_HOME`, port 4099) on 2026-12-11.
The installed binary is authoritative where it differs from the published
OpenAPI document (which describes a newer V2 surface).

## Server + auth

- Spawn: `opencode serve --hostname 127.0.0.1 --port 0`; stdout/stderr
  line on ready: `opencode server listening on http://127.0.0.1:<port>`.
- With `OPENCODE_SERVER_PASSWORD` set, unauthenticated requests → 401.
  `Authorization: Basic base64("opencode:<password>")` → 200. Confirmed.
- All responses use an envelope: `{"data": ...}` (lists also carry
  `cursor`). Errors: `{"_tag":"InvalidRequestError","message": "... at [\"model\"][\"variant\"]","kind":"Payload"}`.

## Models — `GET /api/model?types=chat`

```json
{"location": {...}, "data": [{
  "id": "muse-ember-1.1-free", "providerID": "opencode",
  "name": "Muse Ember 1.1 Free",
  "capabilities": {"tools": true, "input": ["text"], "output": ["text"]},
  "variants": [],
  "cost": [{"input": 0, "output": 0, "cache": {"read": 0, "write": 0}}],
  "status": "active", "enabled": true,
  "limit": {"context": 256000, "output": 64000}
}]}
```

- No `modelID` field in this build — `id` is the model id.
- Isolated catalog (59 free Zen models): every `variants` list empty.
  Variants (reasoning levels) come from the user's connected providers.
- Location scoping: `?location[directory]=<abs path>` (deepObject) or
  omit for server default location. Location is echoed in the response.

## Sessions

- Create: `POST /api/session {"title": "...", "location": {"directory": "/abs/path"}}`
  → 200 `{"data": {"id": "ses_...", "projectID": "...", "title": "...", "location": {...}, ...}}`.
  A second session with a different `location.directory` on the same
  server also succeeds (projectID `global` for non-project dirs).
- Switch model: `POST /api/session/{id}/model {"model": {"id": "<model-id>", "providerID": "<provider>"}}`
  → 204. Rules: field is `id` (`modelID` → 400 Missing key `["model"]["id"]`);
  `variant` must be a string when present (`null` → 400 "Expected string, got null
  at [\"model\"][\"variant\"]") — omit the key entirely for the default variant.
- Prompt: `POST /api/session/{id}/prompt {"prompt": {"text": "..."}}` → 200,
  admitted asynchronously:
  `{"data": {"admittedSeq": 2, "id": "msg_...", "sessionID": "ses_...", "prompt": {"text": "..."}, "delivery": "steer", "timeCreated": ...}}`.
  NOTE: the published OpenAPI shows a flat `{text, files, ...}` body; this
  binary wants the `prompt` wrapper. Proxy should try the wrapper first and
  fall back to the flat shape on a 400 naming `prompt` (forward-compat).

## Messages — `GET /api/session/{id}/message`

`{"data": [...], "cursor": {...}}`, newest first. Item shapes observed:

```json
{"id": "msg_...", "time": {"created": 1796994865957}, "text": "Reply with exactly: OK", "type": "user"}
{"id": "msg_...", "time": {...}, "type": "model-switched", "model": {"id": "muse-ember-1.1-free", "providerID": "opencode"}}
{"id": "msg_...", "time": {"created": ..., "completed": ...}, "type": "assistant",
 "agent": "build",
 "model": {"id": "subq-savant-1.4-free", "providerID": "opencode", "variant": "default"},
 "content": [], "snapshot": {"start": "..."}, "finish": "error",
 "error": {"type": "unknown", "message": "Provider request failed with HTTP 429: ..."}}
```

Assistant `content` parts were empty in the captured error case; render
parts defensively by `type` (text/reasoning/tool per OpenAPI
`Session.Message.AssistantContent`) and refetch messages on step/idle
events as ground truth.

## Events — `GET /api/event` (SSE)

Each payload: `{"id": "evt_...", "type": "...", "data": {...},
"durable": {"aggregateID": "ses_...", "seq": n, "version": 1},
"location": {"directory": "..."}}`. `data.sessionID` demuxes sessions.

Captured in order for one prompt: `server.connected`,
`session.next.prompt.admitted`, `session.next.prompted`,
`session.next.step.started`, `session.next.step.failed`.
Successful text/reasoning/tool delta events were NOT captured: the Zen
free tier returned HTTP 429 (`FreeUsageLimitError`) for both models tried.
Per the OpenAPI V2Event union, expect `session.next.text.delta` /
`session.text.delta` style families — handle both prefixes, ignore
unknown types, and refetch on step end.

## Environment gotchas (this machine)

- Default XDG dirs: server start fails (`Database is not empty and has no
  session table`; global `opencode.json` keys `plugins/websearch/warming/
  policies/providers` rejected by this binary). Isolated dirs work. The
  app must surface server-start failures with the log tail (Task 2/6 do).
