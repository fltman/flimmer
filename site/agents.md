# Flimmer agent guide

> Local API of the Flimmer app on this Mac: http://127.0.0.1:9002 (version 1, under `/api/v1/`).
> Plain HTTP on 127.0.0.1 only. JSON in, JSON out. Follow this guide step by step.

Flimmer is a native macOS app for AI film production. A project has a canvas (an infinite
board of images, videos, sticky notes and frames), a storyboard, a shot list, a timeline,
a screenplay editor and production planning (schedule, call sheets). This API lets you, an
agent running on the same Mac, see and change what the user has open in Flimmer, inside the
user's own signed-in session: you never sign in and you never handle a password or token.

## Rules

1. **Every POST, PATCH and DELETE must send the header `X-Flimmer-Agent: 1`.** Without it you get 403.
2. Call the API at `http://127.0.0.1:9002` exactly (Host `127.0.0.1` or `localhost` with this port). Never send
   an `Origin` header; requests from web pages are refused.
3. **Never spend the user's money unasked.** Operations marked *paid* call AI services that cost
   money and are refused with 402 unless the body has `"allowPaid": true`. Only send that when the
   user explicitly asked for that generation. **`allowPaid` does not mean "whatever it costs":**
   when Flimmer does not know the price, the request is refused with 422 `unprocessable`, reason
   `unknown_price`, unless it also has `"allowUnknownPrice": true`. Send that only when the user
   has accepted a price nobody can say in advance, and send it every time: nothing is remembered
   for an agent, and what the user has ticked in Flimmer's own window does not count for you.
   An unknown price is found before anything runs: a batch with a paid step of unknown price
   is refused whole, before its first step.
4. If you get 409 `not_available`, Flimmer is not in a state to do it (nobody signed in, no project
   open, read-only project). Open a project with `projects.open`, or ask the user.
5. Canvas edits go through the user's undo history: tell the user they can undo them with ⌘Z
   while the canvas is in front (each mode has its own history).
6. Do not delete or overwrite anything the user did not ask you to change.
7. **Ask the user before `share.revoke`, every time.** Revoking a share link cannot be undone:
   the link stops working for the client who has it, and a new link has a new address. The
   call needs `"confirm"` with the link's id again, takes one link, and cannot be in a batch.
   No operation lists a link's address or its token, and none creates a link.
8. **Invite links are not for agents.** No operation creates, lists, revokes, opens or uses an
   invite link to a workspace (`flimmer://invite?…`; a Debug build's `flimmer-debug://`, its
   guest copy's `flimmer-guest://`), and none will: an invite gives a person
   a place in a workspace, so only the user makes one (Workspace Settings › Members ›
   Invite…) and only the person invited uses it, in Flimmer's own window. Never ask the user
   for such a link or its token, and do not open one for them.

## Quickstart

Run these in order. Each step says what to check.

1. Check that this is Flimmer, and see what it shows right now.
   ```sh
   curl -s http://127.0.0.1:9002/api/v1/status
   ```
   Verify: `app.name` is `"Flimmer"`. Always check this before you send any change: sibling apps
   (Glimmer, Jämmer) run the same kind of API on nearby ports, and a guessed port may reach one of them.
   Then verify `"signedIn": true`. If it is false, ask the user to sign in to Flimmer and stop.
2. List the projects of the open workspace.
   ```sh
   curl -s http://127.0.0.1:9002/api/v1/projects
   ```
   Verify: a `projects` array. Pick the `id` of the project the user means.
3. Open that project in the Flimmer window.
   ```sh
   curl -s -X POST -H 'X-Flimmer-Agent: 1' http://127.0.0.1:9002/api/v1/projects/PROJECT_ID/open
   ```
   Verify: `project.name` is the one you meant.
4. Put a sticky note on its canvas.
   ```sh
   curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' \
     -d '{"text":"Hello from your agent"}' http://127.0.0.1:9002/api/v1/canvas/notes
   ```
   Verify: the response has `node.id` and an `undo` request. The note is on the user's screen.
5. Take it away again (or leave it, if the user wants it).
   ```sh
   curl -s -X DELETE -H 'X-Flimmer-Agent: 1' http://127.0.0.1:9002/api/v1/canvas/nodes/NODE_ID
   ```
   Verify: `"deleted": "NODE_ID"`.

## Long-running jobs

An operation that takes long (a generation) does not make you wait: it answers **202** at once
with a job, which you then poll. The shape is the same in Glimmer, Flimmer and Jämmer:

```json
{"job":{"id":"job-7c0e…","kind":"image","status":"running","progress":0.4}}
```

- `status` is `queued`, `running`, `done`, `failed` or `canceled`; `progress` runs from 0 to 1.
- `done` jobs have a `result` object; `failed` jobs have `error` `{"code","message"}` (the codes below).
- Poll `GET /api/v1/jobs/{id}` about every 2 seconds until `status` is `done`, `failed` or `canceled`.
  An unknown or expired id answers 404.
- Cancel with `DELETE /api/v1/jobs/{id}` (with the `X-Flimmer-Agent: 1` header); it answers the job with status
  `canceled`. A job that has already finished, or whose work can no longer be stopped, answers 409
  `not_available` with the job's current state under `job`. A generation already with the AI service
  is canceled too: nothing that comes after becomes a result, and `result.mayHaveBeenCharged` says
  whether the service may still have charged for it.
- `GET /api/v1/status` lists the queued and running jobs under `jobs`.
- Finished jobs stay retrievable for 30 minutes, at most the 50 most recent; after that, 404.
  `GET /api/v1/jobs` (`jobs.list`) lists every job still kept, newest first, finished ones
  with their `result`: read a result there afterwards when you do not have its id.
- In a batch, a step that starts a job records it in its result (`status` 202, `result.job`) and the
  batch goes on without waiting for it.

## Conventions

- Send JSON bodies with `Content-Type: application/json`; bodies are capped at 1 MB.
- Unknown parameters are refused, by name, before anything is done: 400 `bad_request` for a body
  field or a query parameter the operation does not declare, and in a batch for any step (the
  whole batch is refused and no step runs). A 2xx answer means every parameter you sent was
  known and read. Every `params` schema in `GET /api/v1/operations` is closed
  (`"additionalProperties": false`).
- What that does NOT promise, because these places are open on purpose:
  - `rationale` is accepted everywhere and never acted on.
  - In the schema of `batch.run`, a step's `params` is a plain `object`: the schema cannot say
    which operation it belongs to. Flimmer still checks it against that operation's own closed
    schema before any step runs (see Batches), so an unknown parameter in a step is refused too.
  - The `calls` of the two sibling operations that only Debug builds have carry a sibling app's own
    tool arguments (`args`): the sibling checks them, Flimmer passes them on.
  - Flimmer's SERVER stores some fields as they come, so a misspelt key INSIDE one of them is
    kept, not refused. None of them can be sent through an operation of this API today; a
    program that also talks to the server directly should know them: a canvas node's `data`,
    an asset version's `metadata`, a script's `screenplayJson`, a `breakdown`, `storyClockData`,
    ComfyUI's `workflow` and `workflowJson`, the Copilot's `clientTools.*.parameters` and
    `toolResults.*.args` and `.result`, and the maps `voiceAssignments` and
    `restoreTracks.clipTracks` (any key; their values are checked). The server's README lists
    each with its route.
  - The agent API never deletes a project, and never will: there is no such operation, and
    `commands.run` does not offer one. A project is put in the trash by a person, in the app,
    and taken out of it by a person. `trash.list` lists the projects that are there (`projects`).
- `rationale` (a string: why you make the call) is accepted on every operation, in the body or
  the query and in a batch step, and is never acted on.
- Every response closes the connection (`Connection: close`).
- Errors look like `{"error":{"code":"…","message":"…","step":…,"reason":"…"}}`; `step` only appears for
  batches. `reason` is a stable snake_case word for the case when there is more than one:
  for `unprocessable` (below), for some 409s (`projects_loading`, `other_workspace`,
  `previous_save` …) and for a 404 of a project the user lost access to (`access_removed`,
  `project_trashed`, `no_access_or_gone`).
- When Flimmer's server refused, the error also has `serverCode`: the server's own stable
  code for the refusal (`not_found`, `read_only`, `validation_failed`, `provider_error` …),
  beside `code` and `message`, which are this API's own. The message has the server's own
  English words. The server's codes and what they mean are listed in its
  `docs/api-reference.md` ("Error codes").
- **When something that is not installed caused the error, it also has `requirement`**: the
  `id` of an entry in `GET /api/v1/requirements` (`needs_ffmpeg` and `missing_encoder`:
  `ffmpeg`; `comfyui_not_connected`: `comfyui`; `model_unavailable`: `ollama`; `model_missing`
  and `unknown_model`: the model's own entry, when it has one). Look the entry up and tell the
  user what is missing and how it is installed ("What Flimmer may need installed"); never
  install it yourself unasked.

| Status | Code | Meaning |
|---|---|---|
| 400 | `bad_request` | Malformed request, unknown or missing parameter, wrong type. |
| 402 | `paid_not_allowed` | A paid operation without `"allowPaid": true`. |
| 403 | `forbidden` | Missing `X-Flimmer-Agent: 1`, wrong Host, or an `Origin` header. |
| 404 | `not_found` | No such route, project, node, shot, script, command or job (405 for a known path with the wrong method), or the open project, when the user no longer has access to it (`reason`: `access_removed`, `project_trashed`, `no_access_or_gone`; with `projectId`, and `closed` once its window has closed). |
| 409 | `not_available` | Nobody signed in, no project open, or the project is read-only. |
| 422 | `unprocessable` | A valid request that cannot be carried out: nothing to do, or the target is in a state where the operation makes no sense. `error.reason` says which (`nothing_to_change`, `node_locked`, `no_text`, `track_locked`, `track_has_clips`, `overlaps`, `missing_key`). |
| 422 | `step_failed` | A batch step failed WHILE IT RAN; `error.step` is its index, and the steps before it have run. A step that is wrong before anything runs is 400. |
| 500 | `internal` | Something failed inside Flimmer or on its server. |

Every operation has a stable dotted name (`canvas.addNote`). `GET /api/v1/operations` lists them in
the shape Glimmer, Flimmer and Jämmer share:

```json
{"operations":[{"name":"canvas.updateNode","description":"Changes a node's text …",
  "params":{"type":"object","properties":{"id":{"type":"string","minLength":1,"x-in":"path"},"text":{"type":"string"}},
            "required":["id"],"additionalProperties":false},
  "paid":false,"undoable":true,"startsJob":false,"tier":"core","call":{"method":"PATCH","path":"/api/v1/canvas/nodes/{id}"},
  "requires":"openProject","batchable":true}]}
```

- `params` is a JSON Schema. A property marked `"x-in": "path"` fills the `{name}` segment of
  `call.path`, `"x-in": "query"` goes in the query string, and every other property goes in the
  JSON body.
- `call` says how to send it. Flimmer has no `/steps` endpoint: every operation has a `call`, and
  `POST /api/v1/batch` runs several in order.
- A *paid* operation also has `price` and `priceKnown`, in the shape all three apps use. A
  known price is `"price": {"amount": 0.04, "currency": "USD", "per": "image", "source": "…",
  "asOf": "2026-11-17"}` with `"priceKnown": true`; an unknown one is `"price": null,
  "priceKnown": false`. **A number without a currency is never a price**: do not read one as
  dollars. Flimmer's paid operations run on a model the request chooses, so the list has no one
  price for them (`"price": null, "priceKnown": false`); whether a request's price is known is
  decided when it is made, and its answer says it in the same shape (`generate.queue`).
- Flags: *paid* (costs money), *undoable* (⌘Z in Flimmer), *startsJob* (answers 202 with a job),
  *requires* (`signedIn` or `openProject`), *batchable* (allowed as a batch step) and *tier*
  (`core` or `advanced`, below).
- An assistant can turn each operation into a tool named `flimmer_<name>` with the dots as `_`
  (`flimmer_canvas_addNote`), keep a table back to the name, and pass `params` on unchanged.

### Core and advanced

Each operation has a `tier`: `"core"` for the 14 everyday ones, `"advanced"` for
the rest. An assistant that can offer only a few tools (Flimmer's own Copilot takes at most 64
sibling tools per request, from every app together) starts from the core operations and adds
the advanced ones only when the task needs them. The tier says nothing about rights: every
operation works the same way.
Core: `status.get`, `projects.list`, `projects.open`, `mode.set`, `canvas.get`, `canvas.addNote`, `canvas.updateNode`, `canvas.deleteNode`, `shots.list`, `shots.update`, `scenes.list`, `tracks.list`, `generate.queue`, `jobs.get`.

### Batches

`POST /api/v1/batch` runs operations in order. Each step names an operation in `op` (its name in
`/api/v1/operations`) and gives that operation's parameters in `params`, path parameters too.
`allowPaid` sits at the top and applies to every step:

```json
{"steps":[{"op":"mode.set","params":{"mode":"canvas"}},{"op":"canvas.updateNode","params":{"id":"NODE_ID","text":"New text"}}],"allowPaid":false}
```

A batch fails in one of two ways, and the status says which:

- **Found before anything runs: 400 `bad_request` (or 402, 404, 409 as for the operation alone),
  and NO step has run.** Every step is checked first: an unknown operation, an unknown or
  missing parameter, a wrong type, a step that is no object, a paid step without `"allowPaid": true`
  at the top. `error.step` is the index of the step at fault and `completed` is empty.
  For example a misspelt parameter in the second step:

  ```json
  {"completed":[],"error":{"code":"bad_request","message":"Step 1: unknown parameter \"txt\" … Nothing was run.","step":1}}
  ```

  Correct the step and send the whole batch again: nothing has to be undone.
- **A step failed while it ran: 422 `step_failed`.** The steps before it have run and are NOT
  undone (`completed`, each with its result); the step at `error.step` failed (`failed`, with the
  error the operation would have answered alone); the steps after it did not run. For example
  a second step whose node was deleted meanwhile:

  ```json
  {"completed":[{"index":0,"op":"mode.set","result":{"mode":"canvas"},"status":200}],
   "error":{"code":"step_failed","message":"Step 1 (canvas.updateNode) failed: … Steps before it ran and were not undone.","step":1},
   "failed":{"index":1,"op":"canvas.updateNode","status":404,"error":{"code":"not_found","message":"…"}}}
  ```

  Do not send the whole batch again: go on from the failed step, or undo what `completed` lists.

### Changes

- 2026-12-02: **Flimmer's window follows the Mac's language**: Swedish on a Mac that puts
  Swedish before English, English on every other Mac. Until now every copy started in Swedish.
  The agent API is English as before, whatever the window's language: titles, errors and this
  guide. What the user sees and the names Flimmer gives new things itself (an unnamed
  snapshot, a new track, the scene before a screenplay's first heading) are in the window's
  language, so read a window text or such a name as the user's words, never as a fixed value.
- 2026-12-02: **Every command's `title` in `commands.list` is now its English menu title,
  word for word.** The names are unchanged, and `commands.run` takes them as before. Twelve
  titles changed:
  - `snapSelectionToGrid`: "Snap Selection to Grid" is now "Snap to Grid" (the Arrange
    group's; `snapToGrid` in View has the same title, as the two menus do).
  - `portalFromSelection`: "Portal from Selection" is now "Create Portal from Selection".
  - `backToParent`: "Back to the Enclosing Canvas" is now "Back to the Parent Canvas".
  - `playAudioNode`: "Play Sound" is now "Play or Pause".
  - `timelineToStart`: "Go to Start" is now "To the Start".
  - `timelineToEnd`: "Go to End" is now "To the End".
  - `timelineSplit`: "Split at Playhead" is now "Split at the Playhead".
  - `timelineDeleteClips`: "Delete Clips" is now "Delete Selected Clips".
  - `timelineSnap`: "Snapping" is now "Snap to Edges".
  - `timelineAddSound`: "Add Sound…" is now "Add Sound".
  - `timelineVideoAudio`: "Sound from Video" is now "Sound from Video Takes".
  - `timelineRender`: "Render Movie…" is now "Render Video…".

  Four keep one title for both states, because their menu item changes with the state:
  `timelinePlay` ("Play or Pause"), `playAudioNode` ("Play or Pause": the audio node's
  menu says Pause while the node plays), `lock` ("Lock or Unlock") and `collapseGroup`
  ("Collapse or Expand Group").
- 2026-12-01: **Two commands have new titles, the same as in Flimmer's menus.** `history`
  ("History and Versions…") is now "Snapshots and Saved Canvases…", and `lookDev`
  ("Moodboards, Style and Palettes…") is now "Moodboards, Style References and Palettes…",
  in `commands.list`'s `title`. The names are unchanged, and `commands.run history` and
  `commands.run lookDev` work as before. In the window, the prompt bar's style menu is now
  Style Preset, a project's active style reference has its own button (Style Reference: …),
  a picture's saved versions are Image Versions and an item's history is Item History; none
  of these is an operation.
- 2026-11-30: **`providerKeys` in `status.get` names every provider a key can be added for.**
  In local mode: `openrouter`, `fal`, `openai`, `elevenlabs`, `anthropic`, `xai`, `google_ai`,
  `berget`, `grunden` and `hedra` (it named only the first four); against a server the same but
  `elevenlabs` (it named `fal`, `openai`, `openrouter` and `google_ai`). A caller that read the
  four names it knew needs no change; one that treated a missing name as "no key" now gets
  `false` for it instead.
- 2026-11-30: **Client links are gone from Flimmer's window.** They opened the discontinued web
  client, which nobody hosts. The command `share` ("Share with Client…") is no longer in the
  catalogue, so `commands.list` does not list it and `commands.run share` is 404. `share.list`
  and `share.revoke` stay, for taking old links back.
- 2026-11-30: **Creating a 3D world from a picture is not a paid action.** The server (or the
  helper on this Mac) builds the point cloud itself and sends nothing anywhere, so Flimmer
  shows no cost and asks no price question for it.
- 2026-11-30: **Screenplay text that waits for the user's choice can be kept as a branch or a
  new script.** `POST /api/v1/scripts/{id}/pending/branch` (`scripts.saveAsBranch`) saves
  the text that collided with the server's, or met a replaced document, as a new branch;
  `POST /api/v1/scripts/{id}/pending/new-script` (`scripts.saveAsNewScript`) saves it as
  a new script of the open project, also for a script the server no longer has. Each reads
  what it saved back and only then lets the text go on this Mac; a failed save or read-back
  keeps it unchanged (422 `read_back_failed`, or the server's error). 422 `nothing_waiting`
  when nothing of the script waits for a choice, `script_gone` for a branch of a deleted
  script. Neither discards anything; choosing between the two texts stays the user's, in
  Flimmer's sheet "Din text och serverns".
- 2026-11-30: **A cover made in Glimmer follows the project's typography**: the project's
  title graphic (an image node whose name or file name contains title, titel or logo, or
  that lies in a frame named so, the one nearest the canvas origin) is the title, in the
  lower third at 75 % of the width, and no text title is written as well; without one the
  title is bold text in a light or dark colour taken from the still. The waveform is a
  narrow band at the bottom (8 % of the height), half transparent, in the title graphic's
  colour. In Debug builds `siblings.coverRoundTrip` takes `titleNodeId` (404 for a node not
  on the open project's canvas, 422 `not_a_picture`) and answers `title` (`kind` graphic or
  text, `graphic` with `status`, `source`, `path`, `nodeId`, `layerId`, `frame`, `error`,
  and `color` for text).
- 2026-11-30: **A cover made in Glimmer has a still of the project behind it**, darkened, with
  the waveform and a bold title over it: the image node selected on the canvas, else the
  story's first still, else the project's picture (none keeps it black); its bytes come
  from the project's own server, and nothing in it is paid. A waveform that Jämmer still
  answers as silence after 10 s is left out (the step is `skipped`, with the reason)
  instead of drawn as a flat line. In Debug builds `siblings.coverRoundTrip` takes
  `backgroundNodeId` (404 for a node not on the open project's canvas, 422 `not_a_picture`)
  and answers `background` (`status` added or failed, `source`, `path`, `nodeId`,
  `layerId`, `opacity`, `error`).
- 2026-11-28: **Screenplay text that has not reached the server is kept on this Mac** and sent
  when the project opens again. `status.get`'s `scriptJournal` (`waiting`: `scriptId`, `name`,
  `state` sending, offline, waitingForChoice, scriptGone, readOnly or signedOut, `blocks`,
  `since`; `otherProjects`) and `scripts.get`'s `pending` (`scripts.list`: `pending` true or
  false) say what waits; `scripts.get`'s text is still the server's. Text that collides with
  the server's waits for the user, and the agent never discards it. A project closed because
  the access went says `closed.unsaved.screenplayKeptOnThisMac`.
- 2026-11-28: **A project the user loses access to closes.** Stop working on it and do not
  retry or recreate it. Tell the user what had not been saved (`closed.unsaved`) and that the
  window offers Exportera ändringarna…; the changes are kept on this Mac (`keptOnThisMac`).
  The server does not say whether a project is in the trash or the user was removed unless the
  app was told (`no_access_or_gone`). An operation on it answers 404 `not_found` with `reason`
  (`access_removed`, `project_trashed`, `no_access_or_gone`) and `projectId`; after the window
  closed, 409 `noProject` has `closed` (`projectId`, `name`, `reason`, `unsaved`,
  `keptOnThisMac`, `exportOffered`), and `status.get` has the same as `closedProject`, while
  its notice is there or until another project opens. A thing gone from a project the user
  still reaches is 404 as before, without a `reason`.
- 2026-11-28: **`shots.update`, `shots.move`, `shots.delete` and `scenes.reorder` come after the
  user's edits on their way.** They run on the project's queue of server calls, after the
  edits made in the window before them, and answer when theirs is done. Before, an agent's
  change of a shot the user had just changed could reach the server first and then be shown
  over by the user's older answer.
- 2026-11-28: **`media.get` carries the session to a Flimmer server.** A current Flimmer server
  serves its files (`/uploads`) only to a signed-in member who reaches them; `media.get` asks
  it with the app's session, so it answers as before. A file of the open project that the
  user cannot reach on the server is 404 `not_found`, as one the server does not have.
- 2026-11-28: **`project.exportPackage` saves the canvas first.** Before the package is made,
  every open window of the project sends its canvas changes at once (not after the window's
  two seconds), and a closed window's last save is waited for: a package exported right after
  `canvas.addNote`, `canvas.updateNode` or `canvas.deleteNode` has the change. When the server
  refused a node's change (it points at a file the user cannot reach) the job fails with
  `error.code` `not_available` and `(canvas_refused)` at the end of `error.message`, which names
  the node, and nothing is exported; `(canvas_not_saved)` when the changes could not be sent.
  The same holds for Arkiv › Exportera projekt… in the window. **`assets.delete` and
  `assets.restore` answer after the open project's missing files are read again:** `shots.list`
  and `canvas.get` say `fileMissing` at once.
- 2026-11-28: **Steps answer when their work has landed.** `projects.open` answers when the
  window has loaded everything (the shots of every scene, the prompt bar's models, the missing
  files, the canvas changes kept on this Mac, sent), not when the project alone is there; after
  20 seconds it is 409 `not_available` with reason `not_ready` and `notReady`, what is still
  loading, never a quiet success. Every operation on the open project waits the same way. A
  `project.importPackage` job is `done` only once the project list has been read again, and its
  `result` has `listed`: `projects.list` and `projects.open` have the new project at once.
  `commands.run` answers after what the command started: `refreshComments` after the pins are
  loaded, `newShot` after the shot is made.
- 2026-11-27: **The script's tools and the shot views' commands are in `commands.list`.**
  `commands` has the screenplay's eight tools (`screenplayWriter`, `screenplayDramaturg`,
  `screenplayRewrite`, `screenplayBreakdown`, `screenplayBranches`, `screenplayStructure`,
  `screenplayVersions`, `screenplayComments`): `commands.run` opens the tool's panel beside the
  open script and starts nothing; what is paid in a panel stays the user's click there. Off
  outside the screenplay view (`other_view`) or with no script open (`no_script`). It also has
  `newShot`, which makes a shot in the selected scene (or the first, made when there is none;
  `read_only` for a reader), and `projectTrash`, which opens the project's trash. `excluded`
  has `newScene` and `newStory` (`pending`: `scenes.create`, `stories.create`; they ask the
  user for a name) and `exportStoryboardPDF` (`pending`: `storyboard.exportPdf`). A sibling's
  `commands.run` of `newShot` is said in the window, as a new note is.
- 2026-11-27: **Errors follow one order: schema, then requirement (with `requirement`), then
  price.** A wrong parameter is 400 `bad_request` before anything else; then what is missing
  (409 `not_available` with `requirement` `signedIn` or `openProject`, 422 with `requirement`
  `providerKey` for a provider without a key); only then `paid_not_allowed` and
  `unknown_price`. `generate.queue` without a key answered `paid_not_allowed` first, and a
  wrong parameter (also `allowPaid` that is not a boolean) is now 400, not 402. In a batch
  a paid step without the batch's `allowPaid` says what it lacks before the price.
- 2026-11-27: **`projects.list` follows a switch of mode.** After Flimmer switches between a
  server and Work on This Mac, the workspaces and the project list are read again from the new
  side. `projects.list` used to keep giving the old side's projects; it now gives the new side's.
  While the new list is being read it is empty, and `projects.open` answers 409 (the list is
  loading): ask again in a moment. A project of the old side that was open is closed.
- 2026-11-27: **`projects.open` says when a project is on the other side after a switch of
  mode.** After Flimmer has switched from a server to Work on This Mac, a project from the
  server's list is not opened (its window used to try and fail with a generic error). The answer
  is now 409 `not_available` with reason `project_on_server`, and nothing is opened: ask the
  user, whose project list says "Projektet finns på servern, inte på den här Macen." with
  "Byt tillbaka till servern" when that can work. The reverse, a project from this Mac once
  Flimmer works with a server, would be reason `project_on_this_mac`.
- 2026-11-27: **`commands.list` says why, from one registry.** Flimmer's menus, ⌘K and this list
  are built from one command registry now. A command in `commands` that cannot run now has
  `available: false`, `reason` (English) and `reasonCode` (`no_project`, `read_only`,
  `other_view`, `no_selection`, …); `commands.run` asks again and answers 409 `not_available`
  with the same `reason`. `excluded` has every other command of the window with `reasonCode`:
  `operation` with the `operation` that does it (for example `timelineToStart`: `timeline.seek`),
  one of the rule's reasons (`view`, `pointer`, `audience`, `system`, …), or `pending` with the
  `pendingOperation` that will do it. Eight sheets are opened by commands.run now
  (`history`, `voiceover`, `radioPlay`, `scriptToAnimatic`, `suggestions`, `changes`,
  `chainOfTitle`, `world3D`): opening one costs nothing, and anything paid in it is still the
  user's click there; the reasons follow the rule that an agent reaches what the window does. `exportProjectPackage` and
  `importProjectPackage` name `project.exportPackage` and `project.importPackage`. Flimmer never
  plays, records or opens a window on another screen for an agent: what plays is
  `audience` and is never offered.
- 2026-11-27: **`timeline.seek` moves the playhead.** `POST /api/v1/timeline/seek` with exactly
  one of `seconds`, `timecode` (`HH:MM:SS:FF` in the project's frame rate) or `frame`, and
  `reveal` (default true). The playhead goes to the nearest whole frame within the timeline;
  the view does not change. It never starts playback, and while the timeline plays it is
  refused with 409 `not_available`, reason `playing`: Flimmer never moves the playhead for an
  agent during a performance. `status.get` has `timeline`: `{playhead, frame,
  timecode, playing}`, null without an open project. Not an undo step (view state).
- 2026-11-27: **`projects.open` is refused while Flimmer switches to Work on This Mac.** Between
  the switch from a server to Work on This Mac and the moment the helper on this Mac has signed
  the user in, nobody is signed in yet, and a project opened then could not keep its canvas
  changes on this Mac. `projects.open` now answers 409 `not_available` with reason
  `switching_mode` at once and opens nothing: ask again in a moment. The user's window waits the
  same way and says "Byter till den här Macen…" if it takes more than a moment.
- 2026-11-26: **`projects.open` waits for a closed window's last canvas save.** When a window of
  the project was closed with its last canvas save still on its way and the project is opened
  again, Flimmer now waits for that save to be answered (taken or refused) before it reads the
  canvas, so that the window never shows a canvas older than the server's. `projects.open`
  waits through it, without counting that time in its usual 20 seconds; meanwhile `status.get`
  has `opening` (`{"projectId", "waitingFor": "previous_save", "since"}`, null otherwise).
  After 60 seconds of it the answer is 409 `not_available` with reason `previous_save`: ask
  again in a moment. The user sees "Väntar på att förra sparningen blir klar…" with Stopp,
  which opens the project at once; nothing is thrown away either way.
- 2026-11-26: **A busy sibling is asked once more before it counts as not running.** When
  Glimmer or Jämmer took the connection but did not answer its status in time (it was building,
  transcribing, or the Mac was loaded), Flimmer asks the same port once more and waits up to
  3 seconds. `status.get`'s `siblings.<slug>.reachable` is false, and a sibling call says it is
  not running, only when that second try did not answer either; such a check can now take
  about 3 seconds longer before `checkedAt` changes. A sibling that has quit (nothing listens)
  is still not running at once.
- 2026-11-26: **`jobs.cancel` of a generation that is being sent cancels it.** A generation
  that Flimmer was sending to its server this very moment (it had no id there yet) used to answer
  409 `not_available` ("try again in a moment"). It is now canceled at once (`canceled`, with
  `result.mayHaveBeenCharged`), and Flimmer sends the server's cancel as soon as the server has
  the job. The other answers of `jobs.cancel` are unchanged.
- 2026-11-26: **`projects.open` can be refused while the user decides about unsaved canvas
  changes.** Switching away from a project in Flimmer's window first saves its canvas changes
  that the server has not taken; when that does not go through, the user is asked "Ändringarna
  kunde inte sparas" (Försök igen, Avbryt, Stäng ändå) before the project closes. While that
  question is showing, `projects.open` answers 422 `unprocessable` with reason `unsaved_canvas`
  and opens nothing: tell the user, and ask again when they have answered. A save that is only
  slow is waited for (at most 8 seconds) within the call's usual wait.
- 2026-11-25: **In Flimmer's window, what the user writes is kept, and a refused change says why
  where it happened.** A message, a comment or a reply stays in its field until the server has
  it; a prompt put in the prompt bar over typed text (by the Copilot, the history, a picture's
  prompt, a moodboard or a shot) offers "Ta tillbaka"; unsaved settings, radio play roles and
  screenplay tool results survive a switch of tab or panel. A shot change the server refuses
  goes back and says "Ändringen sparades inte: …" at the shot. The library's changes
  (references, names, states) are named undo steps in Produktion's history, since the library
  has no mode of its own: when you tell the user that a library change can be undone, say
  Produktion. No operation changes.
- 2026-11-25: **⌘Z in Flimmer undoes what is on the user's screen, and every step has a name.**
  A project window has one undo history per document: Canvas, Shots (the storyboard, the shot
  list and the timeline share it), Manus and Produktion, and the Edit menu and ⌘Z act on the
  mode in front. Your canvas edits are steps in the canvas's history, named as the board's
  menu names them ("Ny lapp", "Flytta", "Ta bort 2 objekt", "Ändra objekt" for a
  `canvas.updateNode`), and the user undoes them with ⌘Z while the canvas is in front. What
  you do to shots, the trash and a sibling's take is a step in the Shots history.
  `undoRegistered` in a sibling call's answer is true whenever a take was placed. When you
  tell the user that something can be undone, say in which mode. No operation changes.
- 2026-11-25: **In Flimmer's window, text requests no longer ask before every message.** The
  Copilot, the AI writer, the rewrite conversation and the tools whose answer is only text
  (rewrites, analyses, also of pictures, suggestions and the IP scan) show the user a notice
  the first time they send to a service, saying what is sent there, and then run without a
  dialog; at an unknown price they still need the user's tick for that service once. Pictures,
  video, voices, lip-sync, talking portraits, upscaling, 3D worlds, quick actions and a sibling
  app's paid operation still ask the user every time, and so does the Copilot's listening to
  a clip (`analyze_audio`): each call is shown to the user with the clip, the segment's length,
  where the sound goes and its price, and only a yes sends it; a no lets the Copilot go on
  and say that the user declined. A Flimmer server from before that (one whose
  `GET /api/auth/me` does not say `server.audioAnalysisAsks: true`) listens without asking,
  so with it the Copilot does not listen at all: each of its requests turns the listening off
  (`disableAudioAnalysis`), and its panel says that the server must be restarted or updated.
  "Fråga inte igen i den här sessionen"
  (Don't ask again in this session) is gone. Nothing changes for you: `allowPaid` and
  `allowUnknownPrice` hold as before, and what the user has been told or has ticked in the
  window never counts for an agent. No operation changes.
- 2026-11-20: **The example of `status.get` names no `elevenlabs` against a server.** The
  answer never did in server mode (ElevenLabs is offered only in local mode); the example,
  in server mode, named it as a provider without a key. No operation changes.
- 2026-11-20: **"How safe Work on This Mac's database is" says what was fixed since the
  measurement.** A damaged backup (cut short or changed on disk) is marked and never
  offered for restoring; a damaged data page is found when Flimmer starts (it reads every
  table), and Flimmer offers a restore instead of opening; a new shot and its default clip
  are written together; after a crash a backup is taken without waiting for a new change.
  No operation changes.
- 2026-11-20: **The server's container has its Node image by digest.** "Setting up a Flimmer
  server" names `node:26.13.1-trixie-slim` with its index digest, read today, and no longer
  says it is not read; its step 6 says what `server/Dockerfile.production` must name. In
  `GET /api/v1/requirements`, Node's entry has the image in `source.image`, `source.digest`
  and `source.platformDigests`.
- 2026-11-20: **New section: "Setting up a Flimmer server".** How to help a user set up a
  Flimmer server of their own, step by step with a check after each step: first the question
  whether they need to work together at all (when not: Work on This Mac, nothing to
  install, and the section ends there), then a Mac, a Linux computer or a VPS, the secrets,
  HTTPS with Caddy, the client's real address, the first administrator, backups and their
  restore, updating and going back, and connecting Flimmer. Its rules for an agent hold for
  every step. The same text is the server's `docs/SERVER-SETUP.md`. No operation changes.
  In `GET /api/v1/requirements`, Caddy's entry has its SHA-512 sums in `source.sha512`
  (they were in `sha256Note`).
- 2026-11-20: **An invite link's scheme follows the sort of build.** Only a release Flimmer
  registers and opens `flimmer://` links; a Debug build `flimmer-debug://` and its guest copy
  `flimmer-guest://`. A link of another sort is refused in Flimmer's window, with a line that
  says so. Nothing changes for an agent: invite links are still not for agents (rule 8).
- 2026-11-20: **What is missing is named: `requirement` in an error.** An error that passes
  on a refusal of Flimmer's server because something is not installed has
  `error.requirement`, the `id` of its entry in `GET /api/v1/requirements`, beside
  `serverCode`. The server's codes keep their names: `needs_ffmpeg`, `missing_encoder`,
  `unknown_model` and `comfyui_not_connected`. New server codes: `model_missing` (422) for a
  local model Ollama does not have, where it was `provider_error`, and `model_unavailable`
  (503, `requirement` `ollama`) when Ollama does not answer, where it was a connection error;
  both only where Ollama is used, which no release offers yet. A render's failure without ffmpeg is
  `needs_ffmpeg`, the code every other answer has for it; `ffmpeg_missing`, which a render
  said until now, is its alias while servers change (sent as `alias`) and will go.
- 2026-11-20: **What Flimmer may need installed: `GET /api/v1/requirements`.** New:
  `requirements.list` lists every third-party model, library and tool a feature needs that does
  not come with Flimmer.app (a Flimmer server's PostgreSQL, Node.js, ffmpeg and Caddy;
  Photoshop, ComfyUI, Docker as options), with its source, version, sum or Team ID, licence,
  steps, check, where it goes and how it is removed, in the shape Glimmer and Jämmer share;
  and that working on this Mac needs nothing installed. A release lists only what it can
  use. It only reads: no operation downloads or installs anything, and the guide's new
  section "What Flimmer may need installed" says what you may do with the steps.
- 2026-11-20: **Invite links, and no operation for them.** A workspace's owner or an
  administrator can make an invite link in Flimmer (Workspace Settings › Members ›
  Invite…) that lets one person join, as editor or viewer, once, within 7 days. The agent
  API has no operation for invite links and gets none (rule 8). For whoever reads
  Flimmer's server API directly: `POST/GET/DELETE /api/workspaces/:id/invites`,
  `POST /api/invites/preview` and `/accept`, and `inviteToken` in
  `POST /api/auth/register`; `GET /api/auth/me` says `server.invites: true`.
- 2026-11-19: **`GET /api/v1/status` never waits.** It answers within a fraction of a
  second also while Flimmer's window is busy: `fresh` is false when the status is the
  last one Flimmer had (made at `statusAt`). New: `siblings` (whether Glimmer and Jämmer
  answered at the last background check, with `port` and `checkedAt`) and `links` (the
  journal of working copies being edited in another app: `entries`, `broken`, `live`,
  `readAt`). Nothing in the answer is asked of a sibling or read from disk while you wait.
- 2026-11-19: **The server shows a workspace member only their projects, by id too.** For
  whoever reads Flimmer's server API directly: a workspace editor or viewer who is not a
  member of a project gets 404 for anything of it asked for by id (an asset, its versions
  and comments, a generation, an upscale or 3D job), as in the workspace's lists; a row of
  no project is seen by the one who made it and the workspace's owner and admins; credits
  and costs per person show an editor their own, and notifications are the recipient's.
  `GET /api/auth/me` says `server.workspaceScopedProjects: true`. Flimmer's own
  operations answer as before.
- 2026-11-19: **A screenplay's text follows its document.** On Flimmer's server a
  screenplay's stored text (`content`, what search, exports and the AI tools read) is now
  always the text of its document, worked out by the server; it is never written on its
  own. `scripts.list` and `scripts.get` answer as before. For
  whoever writes to the server's own API directly: `PATCH /api/scripts/:id` with `content`
  alone, for a screenplay that has a document, is refused with 409
  `content_follows_document` and nothing is changed (send `screenplayJson`, the document);
  a script import asks first in Flimmer and is written only after the user's yes.
- 2026-11-19: **Veo 3 with or without sound.** `generate.queue` takes `generateAudio`
  (boolean) for a video model whose sound can be turned off (Veo 3): `false` makes the clip
  without sound at $0.20 a second instead of $0.40. Absent, the prompt bar's **With Audio**
  is used, which is on unless the user turned it off. The answer's
  `reckoning.parameters.audio` and `total` follow it. Sent with any other model, or in the
  image mode, it is refused (400) and nothing runs.
- 2026-11-19: **Wan 2.5 now generates at the project's resolution; before it got fal's
  default 1080p.** Flimmer's server sends Wan 2.5 the step of fal's schema (`480p`, `720p`,
  `1080p`) that the size asked for is: the smallest at least its shorter side, so 1280 × 720
  and 720 × 1280 are 720p and 1024 × 1024 is 1080p. `generate.queue`'s price follows it:
  `reckoning.parameters.resolution` is `720p` and `unitPrice` 0.10 at 1280 × 720 (it was
  1080p and 0.15).
- 2026-11-19: **A price per megapixel is at most.** fal does not define a megapixel, so
  Flimmer counts 10^6 pixels and every started one (FLUX, Qwen and now SD 3.5 too), and what
  that comes to is the most the call can cost: the real price may be lower. `generate.queue`
  says so with `"bound": "atMost"` in `total` and in `reckoning`; a price per picture, second
  or clip has no `bound`. SD 3.5 Large at 1024 × 1024 is now at most $0.13 (two started
  megapixels), not $0.068; its page says nothing of rounding, so `reckoning` also has
  `"unrounded": 0.06815744`, the amount without rounding. `total`, sums and batches use the
  bound.
- 2026-11-19: **Prices read on the providers' own pages.** Flimmer's register now states
  the price of 20 of its 30 models from the provider's own price page, read word for word on
  2026-11-19, where the call itself fixes how much is billed (seconds, resolution, megapixels,
  characters, one picture or clip): fal's image and video models and lip sync, Hedra Character 3
  and ElevenLabs. Their `generate.queue` answers had `"price": null, "priceKnown": false` (or
  fal's list price) and now have the price with `source` the page's address, `asOf` its day,
  and `reckoning` (`{"rule", "parameters"}`) beside `total`. `per` may be `megapixel`, and a
  Kling clip's `total` is its first 5 s plus each second after them, without `quantity`.
  Priced by tokens, compute time or an estimate stays unknown (GPT Image, Google's image and
  Omni models, OpenRouter's, ESRGAN), and a batch with such a step is still refused whole.

- 2026-11-19: **A plan's take groups are written in one go.** On a Flimmer server that
  has it (`PUT /api/projects/:id/take-groups`, Flimmer's own server), `audio.applySiblingPlan`
  writes every take group of the plan in ONE transaction, and so do the user's ⌘Z and ⇧⌘Z of
  the plan and the take-back after `jobs.cancel`. When any one group was changed in Flimmer
  since, NOTHING is written (before, the groups written before it stood):
  `result.history.reason` is `stale` and the step leaves the user's history.
- 2026-11-19: **An overlap with a take of the same line says so.** In
  `audio.applySiblingPlan`'s `overlaps`, an entry whose `with` is another take of the
  line, in the take group the new take joins, has `"sameTakeGroup": true`: that overlap is
  expected (the takes of one line sit on top of each other, one heard). Other overlaps
  have no such field.
- 2026-11-19: **Speech made with a cloned voice is marked as such** (the series' rule 9).
  A clip made with one of the user's own cloned voices (a voice-over, a radio play's line,
  a take of such a clip, or a WAV whose LIST/INFO comment says so) has
  `"clonedVoice": {"voiceName", "provider", "model"}` in `selection.audioClip` of
  `GET /api/v1/status` (null when not), and a take of it in `audio.applySiblingPlan`'s
  `wouldCreate` and `created` has the same field. The mark cannot be removed. When Flimmer
  hands such a clip to Jämmer (the round trip, Redigera i Jämmer), the WAV's LIST/INFO
  comment (`ICMT`) is `Contains speech made with a cloned voice: <voiceName> (<provider>, <model>).`,
  Jämmer's own Overdub line; a WAV sent back with that line is marked in Flimmer.
- 2026-11-19: **Collapsed takes: a sibling's take joins its line's take group.** On a
  Flimmer server with take groups, `audio.applySiblingPlan` puts each take in one group with
  the whole chain of takes back to the root original; the new take is the active one and
  the only one heard, and every other take of the line is muted. `wouldMute` and `muted`
  also name the line's other takes that were heard (the group's previous active take may be
  another clip than `clipId`), and each take in `wouldCreate` and `created` has
  `takeGroupId` and `active`. ⌘Z gives the group back exactly; when the group was changed in
  Flimmer since, ⌘Z writes nothing (`result.history.reason`: `stale`). `selection.audioClip`
  in `GET /api/v1/status` has `takeGroupId`, `takeActive` and `takeCount`. On an older
  server nothing changes.
- 2026-11-19: **A canceled sibling plan leaves nothing, and says so.** `jobs.cancel` of an
  `audio.applySiblingPlan` job used to answer `canceled` with no `result` while clips and
  tracks the plan had already made stayed in the project, without an undo step. A cancel
  (or a failure) now takes back everything the plan made, the way ⌘Z does, before
  `jobs.cancel` answers; `result` says `"rolledBack": true`, `"nothingLeft"` and `"left"`
  (what could not be taken back, in the shape of a finished plan's `created`,
  `createdTracks`, `muted` and `setTracks`, all empty when nothing is left). Anything left
  is one undo step in Flimmer (`"leftUndoStep": true`). A redo (⇧⌘Z) of a plan also puts
  its new tracks back at the places they had.
- 2026-11-17: **A price's source is the provider's own list; the server's table is gone.**
  `price.source` in the answer of `generate.queue` was `"table"` (the server's fixed table,
  `"asOf": null`) for most models. That table had no source and no date, so its prices are no
  longer stated: a model's price is now what the provider's own list says (`"source":
  "fal-api"` or `"openrouter-api"`, `asOf` the day the list was read), the server operator's
  entry (`"source": "environment"`, `"asOf": null`), or unknown (`"price": null`,
  `"priceKnown": false`; send `allowUnknownPrice` to run it anyway). The shape is unchanged.
  Replicate and OpenAI's Sora are gone, and with them `replicate` in `providerKeys` of
  `status.get`; OpenAI's shut-down image models (`gpt-image-1`, `dall-e-3`) are no longer in
  the prompt bar's catalogue, and lip sync is offered.
- 2026-11-17: **A job's status is `canceled`, not `cancelled`.** The series' job statuses are
  `queued`, `running`, `done`, `failed` and `canceled` (American spelling). Flimmer wrote
  `cancelled` until now: in `jobs.get`, `jobs.cancel`, `status.get` and a batch step's job.
  If you read jobs from several of the apps, accept both spellings as the end of a job.
- 2026-11-17: **`projects.open` for a project in another workspace is 409, not 404.** A project
  the account can reach, but in another workspace than the one Flimmer's window shows, used to
  be 404 `not_found` ("No project with id …"). It is now 409 `not_available` with
  `error.reason` `other_workspace` and `workspace` (`{"id", "name"}`) beside `error`. Flimmer
  does not switch workspace for an agent: ask the user to switch, then send it again.
- 2026-11-17: **A price is an object with a currency, and a batch is refused before it starts.**
  The answer of `generate.queue` had `"price": 0.025` (a bare number) with `priceSource` and
  `priceAsOf` or `priceFetchedAt` beside it. It is now `"price": {"amount": 0.025, "currency":
  "USD", "per": "image", "source": "table", "asOf": null}` with `"priceKnown": true`, plus
  `quantity` and `total` (`{"amount", "currency"}`); `priceSource`, `priceAsOf` and
  `priceFetchedAt` are gone (they are `price.source` and `price.asOf`). An unknown price is
  still `"price": null, "priceKnown": false`. Never read a number without a currency as a price.
  In a batch, a paid step whose price Flimmer does not know used to fail when it ran, as 422
  `step_failed`, after the steps before it had run. The prices are now checked before anything
  runs: the batch is refused whole with 422 `unprocessable`, reason `unknown_price`,
  `error.step` and an empty `completed`.
- 2026-11-17: **An unknown price needs `allowUnknownPrice`.** `"allowPaid": true` used to run a
  generation whatever it cost. A paid request whose price Flimmer does not know is now refused
  with 422 `unprocessable`, reason `unknown_price`, unless the request (or the batch, at its
  top) also has `"allowUnknownPrice": true`. Paid operations have `price` and `priceKnown` in
  `GET /api/v1/operations`, and the answer of `generate.queue` has `price`, `priceKnown` and
  the price's `priceSource` with `priceAsOf` or `priceFetchedAt` when the server states them.
- 2026-11-17: **`serverCode` in an error that passes on the server's refusal.** Every error
  of Flimmer's server now has a stable code, and an error here that passes one on says it
  in `error.serverCode`. `code` and `message` are as before, and the message always has the
  server's own English words, never the text Flimmer shows the user for the code.
- 2026-11-17: **`commands.list` answers in English.** `title` and `group` were the Swedish menu
  texts ("Zooma för att visa allt", "Vy"); they are now fixed English names ("Zoom to Fit",
  "View") that do not follow the language Flimmer runs in. `name` is unchanged, and is what
  `commands.run` takes. Error messages are English throughout: the place to add a key
  ("Settings › Way of Working › AI Keys") and what the server answered are no longer given
  in the app's language, and the `projects_loading` message no longer begins "Projektet laddas".
  The same holds for why `generate.queue` cannot send and for the description of `tracks.add`'s
  `name` (its default is the name Flimmer gives a new track in the user's language).
- 2026-11-16: **`share.list` and `share.revoke`**: the open project's share links, listed by an
  `id` (never the link or its token) and revoked one at a time with `confirm`. Revoking cannot
  be undone and is shown to the user with who asked. There is no `share.create`.
- 2026-11-16: **`trash.list` has `projects`**: the whole projects in the trash of the open
  project's workspace that the user may see, with `name`, `deletedAt`, `deletedByName` and
  `contents`. Listed only: no operation puts a project in the trash or takes one out. A
  project that goes to the trash while it is the open one is closed in Flimmer; the
  operations that need an open project then answer 409 `not_available`.
- 2026-11-16: **`status.get` has `app.pid` and `app.port`** (integers) beside `app.bundleID`,
  and a guest copy of the Debug build answers `com.brattoo.flimmer.debug.guest`. `agentServer.port`
  is the same number and stays.
- 2026-11-16: **`canvas.get` says where a node's file is.** A node with a file has `url`,
  `mediaPath`, `mediaUrl`, and `fileMissing` (now always, true or false; it used to be there
  only when true) with `state` when it is missing: the same three address fields as an entry
  of a job's `media` list. Before this a canvas node had no address at all, so there was no
  way from a node to `media.get`. Nodes without a file are as before.
- 2026-11-16: **a malformed batch step is 400 `bad_request`** (it was 422 `step_failed`). 422
  `step_failed` now always means that at least the failing step was started and that the steps in
  `completed` have run; 400 always means that nothing ran. A caller that treated every 422 from a
  batch as "partly done" needs no change; one that looked for 422 to find a bad step must look for 400.
- 2026-11-16: **a finished job's `result` has `media`**, one list of objects
  `{url, mediaPath, mediaUrl}` in the order of `urls` (which stays). The two parallel lists
  `mediaPaths` and `mediaUrls` are gone.
- 2026-11-16: **`media.get` answers at most 64 MB at a time.** A larger file without `Range`, or a
  `Range` of more than 64 MB, is 422 `unprocessable` with `reason: "too_large"` and the file's size
  in the message (the limit was 2 GB). Fetch a large file in parts with `Range`.

## What Flimmer may need installed

**Work on This Mac (local mode) needs nothing installed.** Node.js 26.13.1, ffmpeg and ffprobe 8.1.3, Flimmer's server and its packages with PGlite 0.5.16, Sparkle 2.10.1 come with
Flimmer.app. System requirements, which are not installations: macOS 27.0, Apple silicon (arm64). Everything below is for a
Flimmer server (server mode, for working together; installed on the server's computer by the user,
never by Flimmer) and for options.

`GET /api/v1/requirements` (`requirements.list`) lists every entry in the shape Glimmer, Flimmer and
Jämmer share: `id`, `name`, `kind` (`model`, `library`, `plugin`, `tool`), `neededBy`, `required`,
`installed` and `installedVersion` (null when Flimmer cannot tell, as for anything on a server),
`sizeBytes`, `license` (`spdx`, `url`), `source` (`publisher`, `url`, `version` or, for a program
checked by its signature, `minVersion`, never both; `sha256`, `commit`, `digest` or `verify`
with `teamID` and the `codesign -dv` command, and `sha256Note` when there is no sum) and
`install` (`how`: `by_user` with `steps` and `check`, the command that shows it went right,
with the answer to expect). Flimmer adds `where`, `remove`, `modes` (`local`, `server`),
`on` (`server` or `mac`) and `debugOnly`. A field that is null has a note beside it saying why
(`urlNote`, `minVersionNote`, `verifyNote`, `sha256Note`). A release build lists only what a
release can use; entries marked `debugOnly` are listed only by a Debug build.

Rules, every time:

1. **The API never starts a download or an installation.** `requirements.list` only reads; no
   operation installs, fetches or removes anything.
2. **The steps of a `by_user` entry are the user's.** Show them, with the source and the licence,
   and run a step only after the user said yes to it.
3. **Never `curl … | sh`, never `sudo` without the reason the step gives, and never turn off
   Gatekeeper or remove the quarantine flag.**
4. Install the version the entry names (`minVersion`: at least that one), then run its
   `install.check` and compare the answer, the sum or the Team ID. Say so when it differs.
5. Paid services are not installed: the user adds a key in Flimmer's settings, and `providerKeys`
   in `GET /api/v1/status` says which have one.
6. Say the licence. A `by_user` entry may have a licence Flimmer itself could not ship (GPL, or no
   SPDX licence at all, like Docker Desktop's); Flimmer never packages it.

### `postgres-docker`: PostgreSQL 16 (Docker image)

- tool, required (server): server mode as a whole (accounts, workspaces, projects). Server mode only, and one of postgres-docker, postgres-app, postgres-distro is enough; the guide's way on Linux.
- Source: PostgreSQL Global Development Group (image: Docker Official Images), https://hub.docker.com/_/postgres, version 16.16-alpine.
- Image: `postgres:16.16-alpine@sha256:1d5b02d3a9941fbd52437db4107f8c52d6297dac553ca1e5c299ebb3756b4857`.
- An image is pinned by its registry digest (the index digest above), not by a file checksum.
- Not tried: PostgreSQL 17, PostgreSQL 18, not tried until the server's suite has run green against them.
- Licence: `PostgreSQL`, https://www.postgresql.org/about/licence/. The image also holds Alpine packages under their own licences.
- Install (by the user, each step only after their yes):
  - `Install docker-desktop (Mac) or docker-engine (Linux) first.`
  - `docker pull postgres:16.16-alpine@sha256:1d5b02d3a9941fbd52437db4107f8c52d6297dac553ca1e5c299ebb3756b4857`
  - `docker compose -f compose.production.yml up -d postgres`
- Check: `docker image inspect --format '{{index .RepoDigests 0}}' postgres:16.16-alpine   # → postgres@sha256:1d5b02d3a9941fbd52437db4107f8c52d6297dac553ca1e5c299ebb3756b4857; then: docker compose -f compose.production.yml exec postgres psql -U flimmer -tAc 'show server_version'   # → 16.16`
- Where: a Docker volume for /var/lib/postgresql/data; port 5432 bound to 127.0.0.1 only.
- Remove: docker compose -f compose.production.yml rm -s postgres; docker image rm postgres@sha256:1d5b02d3a9941fbd52437db4107f8c52d6297dac553ca1e5c299ebb3756b4857; the data volume only with docker volume rm <project>_postgres_data, and only when the data is to go.
- compose.production.yml is in the server's repository and publishes no port of the database; on a Mac with Docker Desktop, compose.mac.yml beside it publishes it on 127.0.0.1 only. The steps with checks are in the guide's section "Setting up a Flimmer server". The repository's docker-compose.yml is for development only (tag postgres:16-alpine without a digest, development passwords).

### `postgres-app`: Postgres.app (PostgreSQL 16 on a Mac, without Docker)

- tool, required (server): server mode as a whole (accounts, workspaces, projects). Server mode only, and one of postgres-docker, postgres-app, postgres-distro is enough.
- Source: Postgres.app (Jakob Egger and contributors), https://postgresapp.com/downloads.html, at least PostgreSQL 16 (Postgres.app 2.9.7, file Postgres-2.9.7-16.dmg, "PostgreSQL 16.16 / PostGIS 3.4.6 · Universal").
- Signature: Team ID not published, checked with `codesign -dv --verbose=2 /Applications/Postgres.app`.
- Team ID not published on the downloads page (read 2026-11-19: no checksum, signing, notarization or Team ID mentioned). The agent reads it with the command on the user's installed copy and shows it; nothing is installed for that.
- The file on the downloads page; not tried with the server.
- Licence: `PostgreSQL`, https://www.postgresql.org/about/licence/. PostgreSQL's licence. Postgres.app's own licence is not read: null until read at https://github.com/PostgresApp/PostgresApp.
- Install (by the user, each step only after their yes):
  - `Download Postgres-2.9.7-16.dmg from https://postgresapp.com/downloads.html`
  - `Drag Postgres.app to Applications, open it, press Initialize`
- Check: `codesign -dv --verbose=2 /Applications/Postgres.app 2>&1 | grep TeamIdentifier   # → the Team ID (not published, show it to the user); /Applications/Postgres.app/Contents/Versions/16/bin/psql -h 127.0.0.1 -tAc 'show server_version'   # → 16.x`
- Where: /Applications/Postgres.app; data in ~/Library/Application Support/Postgres (not checked on the source).
- Remove: stop the server in Postgres.app, quit it, delete the app; the data folder only when the data is to go.

### `postgres-distro`: PostgreSQL from the Linux distribution

- tool, required (server): server mode as a whole (accounts, workspaces, projects). Server mode only, and one of postgres-docker, postgres-app, postgres-distro is enough; on Linux the guide's way is postgres-docker.
- Source: the distribution (Debian, Ubuntu, Fedora), no address (each distribution's own archive; the versions below were read on packages.ubuntu.com and Debian's madison), at least 16.
- The package manager checks the distribution's signatures; no file checksum here.
- Not tried: PostgreSQL 17, PostgreSQL 18, allowed by minVersion 16 but not tried with the server until its suite has run green against them.
- Licence: `PostgreSQL`, https://www.postgresql.org/about/licence/.
- Install (by the user, each step only after their yes):
  - `sudo apt install postgresql   # sudo: installs a system package`
- Check: `psql --version; sudo -u postgres psql -tAc 'show server_version'   # sudo: as the database's own user`
- Where: /var/lib/postgresql (Debian, Ubuntu); listens on localhost by default (to be checked in the trial).
- Remove: sudo apt remove postgresql   # sudo: removes a system package; the data stays in /var/lib/postgresql until removed by hand.
- No distribution's LTS has both PostgreSQL 16 and ffmpeg 8.0 or later: Ubuntu 24.04 has PostgreSQL 16 but ffmpeg 6.1.1, Ubuntu 26.04 has ffmpeg 8.0.1 but PostgreSQL 18.

### `docker-desktop`: Docker Desktop (Mac)

- tool, optional (server): for `postgres-docker`. An option, never a requirement: Postgres.app needs no Docker.
- Source: Docker Inc., https://www.docker.com/products/docker-desktop/, at least 4.27.0.
- Signature: Team ID `9BNSXJN65R`, checked with `codesign -dv --verbose=2 /Applications/Docker.app`.
- Team ID read locally with codesign ("Developer ID Application: Docker Inc (9BNSXJN65R)"); NOT published by Docker (0 hits on https://docs.docker.com/llms-full.txt, 2026-11-19). The dmg's sha256 is published per build (4.99.0 arm64: 0ede7f9917b55c396a17b03c069cadf457a7d21904bc264c6d398fe132da7fb9, https://desktop.docker.com/mac/main/arm64/245822/checksums.txt), but a program the user installs is checked by its signature, not a checksum.
- The first release with Compose 2.24.0 or later (v2.24.3), which env_file with path/required needs (docker-compose.yml:54-56; https://docs.docker.com/desktop/release-notes/). Tried: 4.76.0 (this Mac). Current: 4.99.0 (2026-11-09).
- Licence: Docker Subscription Service Agreement, https://www.docker.com/legal/docker-subscription-service-agreement/. Docker Desktop requires a paid subscription for professional use in larger organizations and for government entities (https://docs.docker.com/subscription/desktop-license/, read 2026-11-19). The exact limits are in the agreement ("Last updated on August 26, 2026"); read them there.
- Install (by the user, each step only after their yes):
  - `Download Docker Desktop for Mac with Apple chip from https://www.docker.com/products/docker-desktop/`
  - `Drag Docker.app to Applications and open it`
- Check: `codesign -dv --verbose=2 /Applications/Docker.app 2>&1 | grep TeamIdentifier   # → TeamIdentifier=9BNSXJN65R; docker compose version   # → v2.24.0 or later`
- Where: /Applications/Docker.app and Docker's data (~/Library/Containers/com.docker.docker).
- Remove: Docker Desktop › Troubleshoot › Uninstall.

### `docker-engine`: Docker Engine with the Compose plugin (Linux)

- tool, optional (server): for `postgres-docker`. An option, never a requirement.
- Source: Docker Inc. / Moby project, https://docs.docker.com/engine/install/, at least (not decided: not decided; Compose 2.24.0 or later is needed for env_file with required. The Engine's release notes are not read.).
- Installed from the distribution's or Docker's signed apt/dnf repository; no file checksum.
- Licence: `Apache-2.0` Docker Engine, the Moby project's, is under Apache-2.0.
- Install (by the user, each step only after their yes):
  - `sudo apt install docker.io docker-compose-v2   # sudo: installs system packages; the names differ per distribution, to be fixed in the trial`
- Check: `docker version --format '{{.Server.Version}}'; docker compose version   # → v2.24.0 or later`
- Where: /var/lib/docker.
- Remove: sudo apt remove docker-ce docker-compose-plugin (or the distribution's docker.io)   # sudo: removes system packages; the data stays in /var/lib/docker.
- Never curl https://get.docker.com | sh.

### `node`: Node.js (server mode)

- tool, required (server): server mode as a whole (accounts, workspaces, projects). Server mode only; in local mode Node.js 26.13.1 comes with Flimmer.app.
- Source: OpenJS Foundation / Node.js, https://nodejs.org/dist/v26.13.1/, version v26.13.1.
- Image: `node:26.13.1-trixie-slim@sha256:e6bedef217677b276c591795e169840edd9096dbf13f29df8ef8d1856b8820bc`.
- sha256:
  - `node-v26.13.1-darwin-arm64.tar.gz`: `aec2514ea1ceb2ba52455e9ec65986f6749a06dd759e5db2a72e6889668c9735`
  - `node-v26.13.1-darwin-arm64.tar.xz`: `af6202f5370a3a5209e85dc543758dfd9f44c8726626a236730cd603a67a8559`
  - `node-v26.13.1.pkg`: `39a029bc6548532c96eb7af1e2904d73d7fc368f699f3339a4c403546317af4e`
- LTS "Lithium" (https://nodejs.org/dist/index.json, 2026-11-10), the same as the app's own helper (Tools/fetch-node.sh) and the version tried with the server (with 25.9.0). For information, the lock file allows >=20.16.0 <21 || >=22.3.0 (pdf-parse 2.4.5, server/package-lock.json:4404); no other version in that range is tried.
- From https://nodejs.org/dist/v26.13.1/SHASUMS256.txt, read 2026-11-19 (the list is signed; the signature is not checked here; the .tar.xz is the one Tools/fetch-node.sh:54 checks). The Linux archives' sums are not read for this register: read them in that same list before the Linux steps.
- Licence: `MIT`, https://github.com/nodejs/node/blob/main/LICENSE. Plus the licences of the bundled parts listed in that file.
- Install (by the user, each step only after their yes):
  - `Download node-v26.13.1-darwin-arm64.tar.xz from https://nodejs.org/dist/v26.13.1/`
  - `shasum -a 256 node-v26.13.1-darwin-arm64.tar.xz   # → af6202f5370a3a5209e85dc543758dfd9f44c8726626a236730cd603a67a8559`
  - `tar -xJf node-v26.13.1-darwin-arm64.tar.xz -C /opt   # sudo only when /opt is not writable: say why`
  - `Linux: node-v26.13.1-linux-x64.tar.xz or node-v26.13.1-linux-arm64.tar.xz from the same folder, checked against its line in SHASUMS256.txt`
- Check: `node --version   # → v26.13.1`
- Where: where the user unpacks it (for example /opt/node-v26.13.1-darwin-arm64), or /usr/local with the .pkg.
- Remove: delete the unpacked folder (or the files the .pkg installed under /usr/local).
- The server's README and the manual's "Running your own server" say Node.js 26.13.1 since the server guide was written (they said "Node.js 20 or newer"). The server's container (server/Dockerfile.production) takes node from the official image node:26.13.1-trixie-slim by its index digest (image above, read 2026-11-20). The development file server/Dockerfile still says node:20-alpine.

### `server-npm-packages`: The server's npm packages

- library, required (server): server mode as a whole (accounts, workspaces, projects). Server mode only; in local mode they come with Flimmer.app (Contents/Resources/server/node_modules).
- Source: registry.npmjs.org and each package's author, https://registry.npmjs.org, version fixed in server/package-lock.json (lockfileVersion 3), for example sharp 0.34.5, canvas 3.2.1, bcrypt 5.1.1, @electric-sql/pglite 0.5.16.
- Every tarball has an sha512 integrity in the lock file, which npm ci checks. NOT covered by the lock file: the prebuilt binaries that install scripts fetch. canvas 3.2.1 (prebuild-install, GitHub releases): the project publishes no checksum list; GitHub's own computed digests are darwin-arm64 sha256:01cc7a369a76cf5b1df94958b24c93202525e6eac9782aaa816c167527ccd140, linux-x64 sha256:a2311aa496861fb0582877c343bbfaaeca7f218ff66198e5f167c8c1e2291fb0, linux-arm64 sha256:5ec8f4b91c62a11ca4968ed77eca849cbaa8229d63aa85a831663bcae1b9a92d. bcrypt 5.1.1 (node-pre-gyp): not published by the source, GitHub's digest is null for all 7 assets, and node-pre-gyp streams the archive into tar, so its sum cannot be read in a build. What the server's image checks instead: builtBinaries.
- Licence: `MIT AND ISC AND BSD-3-Clause AND Apache-2.0 AND LGPL-3.0-or-later` Generated from the lock file; @img/sharp-libvips-* 1.2.4 is LGPL-3.0-or-later.
- Install (by the user, each step only after their yes):
  - `cd server && npm ci`
- Check: `npm ls --omit=dev >/dev/null && echo ok   # → ok; node -e "require('bcrypt'); require('canvas'); require('sharp'); console.log('native ok')"   # → native ok`
- Where: server/node_modules.
- Remove: rm -rf server/node_modules.
- A built server needs only its production dependencies (npm ci --omit=dev): db:migrate, user:create, media:check, secrets:encrypt and the purge commands are built to dist/cli. Building needs the dev dependencies (TypeScript), so npm ci comes first, and the server's container prunes them after the build.

### `xcode-clt`: Xcode Command Line Tools

- tool, optional (server): for `server-npm-packages`. Only when a native package must be built (see neededByNote).
- Source: Apple, https://developer.apple.com/xcode/resources/, at least (not decided: not decided).
- Signature: Team ID not published, checked with `pkgutil --pkg-info=com.apple.pkg.CLTools_Executables`.
- Apple-signed and installed by macOS itself (xcode-select --install); there is no Team ID to compare.
- Licence: Apple's licence.
- Install (by the user, each step only after their yes):
  - `xcode-select --install`
- Check: `xcode-select -p   # → /Library/Developer/CommandLineTools`
- Where: /Library/Developer/CommandLineTools.
- Remove: sudo rm -rf /Library/Developer/CommandLineTools   # sudo: a system folder.

### `ffmpeg`: ffmpeg and ffprobe (server mode)

- tool, required (server): rendering the timeline (server mode); converting sound (server mode); lip sync (server mode); thumbnails of videos (server mode); reading an uploaded film's or sound's format with ffprobe (server mode). For sound, video and export in server mode; the rest of the server runs without it. In local mode ffmpeg 8.1.3 comes with Flimmer.app (needs_ffmpeg there means a development build without the media tools staged: Tools/stage-local-server.sh).
- Source: FFmpeg project (or the packager: Homebrew, the distribution), https://ffmpeg.org/download.html, at least 8.0.
- Not published by the source: ffmpeg.org publishes only a PGP signature and a PQ signature per release (https://ffmpeg.org/releases/, 2026-11-19). The value 7138d28c96d9d3e3af4ee3d8cad72741f8ffb40da90c1112235dea3ecd3178a3 in Tools/build-ffmpeg.sh:48 (ffmpeg-8.1.3.tar.xz) is our own, computed on an archive whose signature we checked with the key FCF986EA15E6E293A5644F10B4322F04D67658D8 (published on https://ffmpeg.org/download.html).
- Older than 8 tone-maps no HDR (README.md:229); older than 5.1 lacks noise=drop (docs/STANDALONE.md:564).
- Tried: 8.0.1 (Homebrew's build), 8.1.3 (the app's own build, Tools/build-ffmpeg.sh).
- Not tried: 9.0.2.
- build-ffmpeg.sh: 8.1.3 from the source archive, LGPL-2.1-or-later, checked with gpg and our own sha256 (macOS only).
- debian: 13 stable: 7:7.1.5-0+deb13u1, too old; 12 oldstable: 7:5.1.9-0+deb12u1, too old; 8.0 or later only in testing and unstable (7:9.0.2-6+b1, not tried). Read https://api.ftp-master.debian.org/madison?package=ffmpeg&text=on 2026-11-19.
- fedora: the package is ffmpeg-free (GPL-3.0-or-later): Fedora 44: 8.1.3-3.fc44; Fedora 45: 9.0.2-4.fc45 (not tried); Rawhide: 9.0.2-5.fc46 (not tried); Fedora 43: 7.1.5-1.fc43, too old; EPEL 9 and 10.4: 7.1.5, too old. 8.1.3 is a version tried, in the app's own build; Fedora's build is not tried. Read https://packages.fedoraproject.org/pkgs/ffmpeg/ffmpeg-free/ 2026-11-19.
- homebrew: formula ffmpeg 9.0.2 (revision 1), GPL-3.0-or-later (--enable-gpl --enable-version3), installed by the user, never by Flimmer. NOT tried. Bottle sha256 (Homebrew's own): arm64_golden_gate d521452157b1117f909f441ce90165c360a7dcd9785c87d14cabc28934572a90, arm64_tahoe 595b0bb854e692d7f6f89b866e860afacfdab5e3698451555547f58f523ed04d. Homebrew cannot pin a version. Read https://formulae.brew.sh/api/formula/ffmpeg.json 2026-11-19.
- ubuntu: 26.04 LTS (resolute): 7:8.0.1-3ubuntu2 (universe); 26.10: 7:8.1.2-2ubuntu2; 24.04 LTS (noble): 7:6.1.1-3ubuntu5, too old; 22.04 LTS: 7:4.4.2-0ubuntu0.22.04.1, too old. 8.0.1 is a version tried, in Homebrew's build. Read https://packages.ubuntu.com/search?keywords=ffmpeg&searchon=names&exact=1&suite=all&section=all 2026-11-19. In the server's image (server/Dockerfile.production) apt installs it from Ubuntu's signed archive: in a build on 2026-11-20 (linux/arm64) the lists and packages came from archive.ubuntu.com (resolute, resolute-updates, resolute-backports) and security.ubuntu.com (resolute-security), not from ports.ubuntu.com as the trial's plan had it; apt checks the archive's signature, and there is no file sum. Ubuntu's 7:8.0.1-3ubuntu2 answered ffmpeg -version there; it rendered nothing in that trial.
- Licence: `LGPL-2.1-or-later`, https://ffmpeg.org/legal.html. GPL-2.0-or-later applies when built with GPL parts. Homebrew's build and Fedora's are GPL-3.0-or-later. Installed by the user, never by Flimmer; the app never packages the user's ffmpeg.
- Install (by the user, each step only after their yes):
  - `Ubuntu 26.04: sudo apt install ffmpeg   # sudo: installs a system package`
  - `Fedora 44: sudo dnf install ffmpeg-free   # sudo: installs a system package`
  - `Mac: brew install ffmpeg (gives 9.0.2, GPL, not tried) or Tools/build-ffmpeg.sh in Flimmer's repository (8.1.3, LGPL)`
- Check: `ffmpeg -hide_banner -version | head -1   # → ffmpeg version 8.x; ffprobe -hide_banner -version | head -1; ffmpeg -hide_banner -encoders | grep -E ' (libx264|h264_videotoolbox|aac) '`
- Where: Homebrew: /opt/homebrew/bin; a distribution: /usr/bin; Tools/build-ffmpeg.sh: where it is put. The server finds it on PATH or through FFMPEG_PATH and FFPROBE_PATH.
- Remove: brew uninstall ffmpeg | sudo apt remove ffmpeg | delete the built files   # sudo: removes a system package.

### `caddy`: Caddy (reverse proxy with HTTPS)

- tool, optional (server): a Flimmer server reached over a network (HTTPS and WebSockets). Needed when the server is reached over a network; not for a server on the same Mac.
- Source: Caddy project (caddyserver.com; image: Docker Official Images), https://github.com/caddyserver/caddy/releases/tag/v2.11.9, version 2.11.9 (2026-11-05).
- Image: `caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0`.
- SHA-512 (the source's own list):
  - `caddy_2.11.9_linux_amd64.tar.gz`: `0e85544340290a16ce4bfb76fe7d65e9de1bf3a6e67f5ccfff30b30d27ea4c73e078077b7bf3e58ae60b6b12e44327705287059c775bca5782e8ee85ea7edd75`
  - `caddy_2.11.9_linux_arm64.tar.gz`: `9e5e76d7888542924de2c25353ae87c5f77e2a22c5b1198633cae13688922282e05383d142599205c88d8d80eee5e967d291214d7abce4835329a191b20dd6e0`
  - `caddy_2.11.9_mac_arm64.tar.gz`: `166a8fdd183dc597ebe3a12d71e2e8eb313ab673ae8d3e286cb92bb0078d04233c23347543f7d7e8285b44136416e6718b0d106afe973de8ede4d81b6809c6bb`
- Not published by the source as sha256: caddy_2.11.9_checksums.txt lists SHA-512 (sha512 below), with a .sig and a .pem beside it (not checked here). Homebrew: caddy 2.11.9.
- Licence: `Apache-2.0`, https://github.com/caddyserver/caddy/blob/master/LICENSE.
- Install (by the user, each step only after their yes):
  - `docker pull caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0`
  - `docker compose -f compose.production.yml up -d caddy`
  - `Mac: download caddy_2.11.9_mac_arm64.tar.gz and caddy_2.11.9_checksums.txt from https://github.com/caddyserver/caddy/releases/tag/v2.11.9`
  - `Mac: shasum -a 512 caddy_2.11.9_mac_arm64.tar.gz   # → the sha512 above, and the same as its line in caddy_2.11.9_checksums.txt`
- Check: `docker compose -f compose.production.yml exec caddy caddy version   # → v2.11.9 …; on a Mac: ./caddy version; then: curl -sS https://<domain>/health`
- Where: the container (its data volume /data holds the certificates and Caddy's local CA, pki/authorities/local), or on a Mac the folder the tarball is unpacked in, with its data in ~/Library/Application Support/Caddy.
- Remove: docker compose -f compose.production.yml rm -s caddy; docker image rm caddy@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0; on a Mac: launchctl bootout gui/$(id -u)/local.flimmer.caddy, then delete the unpacked folder (its data folder only when the certificates are to go).
- Caddy tries to install its local root into the system's trust store the first time (https://caddyserver.com/docs/automatic-https): the server's Caddyfile always sets skip_install_trust. compose.production.yml and the Caddyfile are in the server's repository; the steps with checks are in the guide's section "Setting up a Flimmer server".

### `comfyui`: ComfyUI

- tool, optional (server): queueing ComfyUI workflows (Tools › Integrations › ComfyUI); Send to ComfyUI. An option in server mode; in local mode send answers 403 local_mode and the app does not offer it.
- Source: Comfy Org, https://github.com/Comfy-Org/ComfyUI, version v0.46.0.
- Commit: `a277b5bf213e8a44fa34817b7770b54f86ef4cea`.
- The current release (2026-11-18), pinned by its tag's commit; not tried with Flimmer, and no version is.
- The commit of the tag v0.46.0 (read 2026-11-19).
- desktop: Comfy Desktop v1.1.10 (2026-11-18): Team ID, notarization and checksums not published (https://docs.comfy.org/installation/desktop/macos, 2026-11-19); read the Team ID with codesign -dv --verbose=2 on the user's installed copy. Dual-licensed: AGPL-3.0-or-later or a commercial licence from Comfy Org (GitHub says NOASSERTION).
- Licence: `GPL-3.0`, https://github.com/Comfy-Org/ComfyUI/blob/master/LICENSE. By the user only; the app never packages it.
- Install (by the user, each step only after their yes):
  - `git clone https://github.com/Comfy-Org/ComfyUI && git -C ComfyUI checkout a277b5bf213e8a44fa34817b7770b54f86ef4cea`
- Check: `git -C ComfyUI rev-parse HEAD   # → a277b5bf213e8a44fa34817b7770b54f86ef4cea`
- Where: on the user's own machine; the server points at it with COMFYUI_WS_URL, its hosts limited by COMFYUI_ALLOWED_HOSTS.
- Remove: delete the ComfyUI folder or Comfy Desktop; unset COMFYUI_WS_URL.

### `photoshop`: Adobe Photoshop

- tool, optional (local, server): Edit in Photoshop on a still image. Without it the file opens in the default app for images (PhotoshopLinkController.swift:93-100; site/manual/04-canvas.md:308).
- Source: Adobe Inc., https://www.adobe.com/products/photoshop.html, at least (not decided: none tried and recorded).
- Signature: Team ID not published, checked with `codesign -dv --verbose=2 "/Applications/Adobe Photoshop 20xx/Adobe Photoshop 20xx.app"`.
- Team ID not published on Adobe's pages that could be read (helpx.adobe.com answered 403, 2026-11-19); a value seen only in forum threads is not used. The agent reads it with the command on the user's installed copy.
- Licence: Adobe General Terms of Use, https://www.adobe.com/legal/terms.html. Product terms: http://www.adobe.com/go/softwareterms; the page was read through a summary, its wording is not confirmed.
- Install (by the user, each step only after their yes):
  - `Install through Adobe Creative Cloud`
- Check: `codesign -dv --verbose=2 "/Applications/Adobe Photoshop 20xx/Adobe Photoshop 20xx.app" 2>&1 | grep TeamIdentifier`
- Where: /Applications/Adobe Photoshop 20xx.
- Remove: Creative Cloud › Uninstall.

## Set up a Flimmer server (quick start)

**First ask whether the user needs a server at all.** For one person, Flimmer's local mode,
**Arbeta på den här Macen** (Work on This Mac), needs no server, no account and nothing
installed: projects stay on that Mac, and everything from the canvas to rendering the film works
there. Say so and stop. A server is for working together: several people in the same projects,
with members, roles, invites, live cursors and team chat. There is no hosted Flimmer server; the
user runs their own. The server is free and open source (MIT):
https://github.com/fltman/flimmer-server, and its README is the reference for everything below.

This is the README's quick start: one machine, for a trial or a server on the user's own
network. **For a server that other people reach over the internet**, follow "Setting up a
Flimmer server" after this section instead (production mode, HTTPS, the firewall, the first
administrator, backups). Its "Rules for an agent" apply here too: the user's yes for each step
that changes the machine, never print a secret, and name every download before it is fetched.

### 1. Check what is installed

Run only these checks until the user says yes to installing anything. The section "What
Flimmer may need installed" above has each program's source, licence and check.

| Needed | Check | Expect |
|---|---|---|
| Git | `git --version` | any version |
| Node.js 26.13.1 with npm (`node`) | `node --version` | `v26.13.1` |
| Docker with Docker Compose v2.24 or later, for PostgreSQL 16 (`docker-desktop` on a Mac, `docker-engine` on Linux) | `docker compose version` | `v2.24` or later |
| ffmpeg and ffprobe 8.0 or later (`ffmpeg`), on the `PATH` or named with `FFMPEG_PATH` and `FFPROBE_PATH` | `ffmpeg -hide_banner -version \| head -1` | `ffmpeg version 8.`… or later |
| openssl, for the secrets | `openssl version` | any version |

### 2. The code

```sh
git clone https://github.com/fltman/flimmer-server
cd flimmer-server
git rev-parse HEAD
```

Write the commit down for the user. Everything below runs in `flimmer-server`.

### 3. The database and the configuration

```sh
docker compose up -d postgres
( umask 077
  cp .env.example .env
  {
    echo "DATABASE_URL=postgresql://videoproducer:videoproducer_dev@localhost:5432/videoproducer"
    echo "JWT_SECRET=$(openssl rand -hex 32)"
    echo "JWT_REFRESH_SECRET=$(openssl rand -hex 32)"
    echo "SETTINGS_ENCRYPTION_KEY=$(openssl rand -base64 32)"
  } >> .env )
```

The first `docker compose up` downloads `postgres:16-alpine` from Docker Hub: say so before it
runs. The secrets go straight into `.env` and are never shown: never print `.env`, never commit
it. `SETTINGS_ENCRYPTION_KEY` encrypts the AI keys that workspaces store; tell the user to keep
`.env` safe and apart from the database's backups. The database password above is the
development one in `docker-compose.yml`, for one machine only: with `NODE_ENV=production` the
server refuses to start with it.

### 4. Install, build, create the tables, start

```sh
cd server
npm ci
npm run build
npm run db:migrate
npm run dev
```

`npm ci` downloads the server's npm packages, checked against `server/package-lock.json`, and
`canvas` and `bcrypt` download prebuilt binaries for the platform while they install: say so
before it runs. `db:migrate` prints `Schema 0 → N: 0001_init, …` the first time and
`Schema is up to date (version N).` after that. `npm run dev` keeps running (start it where the
user can see it and stop it with Control-C; `npm start` runs the build without watching). The
server is ready when it prints `Flimmer server 1.0.0 running on http://localhost:3001`; when a
required variable is missing it names the variable, never its value, and does not start.

Without Docker, for a quick trial only: leave `DATABASE_URL` empty and start the server on its
embedded database with `DB_DRIVER=pglite PGLITE_DIR="$PWD/trial-db" npm run dev` in `server/`
(after `npm ci` and `npm run build`). It does not force its writes to disk, so use PostgreSQL
for anything the user wants to keep.

### 5. Check it

```sh
curl -s http://localhost:3001/health
curl -s http://localhost:3001/health/ready
```

Expect: `/health` answers `{"status":"ok","name":"flimmer-server","version":"1.0.0","mode":"server",…}`
(the process is alive), and `/health/ready` answers `{"db":"ok"}` (the database answers too), or
status 503 when it does not.

### 6. The variables that matter

All in `.env` (or the environment, which wins). `.env.example` lists every variable with a
one-line comment, and the README's "Configuration" says what each does.

| Variable | Meaning |
|---|---|
| `DATABASE_URL`, `JWT_SECRET`, `JWT_REFRESH_SECRET` | Required: the server names a missing one and does not start. The two JWT secrets must differ. |
| `SETTINGS_ENCRYPTION_KEY` | Encrypts the API keys workspaces store: 32 random bytes, `openssl rand -base64 32`. Without it they are stored in plain text and the server warns. |
| `PORT`, `HOST` | Default port 3001 on every interface; `HOST=127.0.0.1` for this machine only. |
| `NODE_ENV` | `production` for a server others reach: stricter checks, and registration closed by default. |
| `PUBLIC_URL` | The address the clients use, such as `https://flimmer.example.com`. |
| `REGISTRATION` | `open` or `closed`: whether the app's **Skapa konto** (Create Account) makes accounts. Default `open`, `closed` with `NODE_ENV=production`. |
| `TRUST_PROXY` | Behind a reverse proxy: which proxy is believed about the client's address. |
| `SERVER_ADMIN_EMAILS` | The server's administrators (made with `npm run user:create -- --server-admin`). |
| `FFMPEG_PATH`, `FFPROBE_PATH` | The media tools, when they are not on the `PATH`. |
| `SMTP_HOST`, `SMTP_FROM` and the other `SMTP_` variables | Password-reset mail. Without `SMTP_HOST` the mails are printed to the server's console. |

The server needs no AI provider key: each workspace's owner adds its own in the app.

### 7. Connect the Flimmer app

These steps are in Flimmer's own window; no operation of this API does them. Tell the user:

1. Choose **Anslut till en server** (Connect to a Server) on the first-start card, or later
   **Flimmer › Inställningar… › Arbetssätt** (Settings › Way of Working).
2. In **Serveradress** (Server Address) at the top of the sign-in card, type the full address
   with `http://` or `https://` and the port: `http://localhost:3001` on the same Mac, the
   Mac's name such as `http://studio-mac.local:3001` from another Mac on the same network, or
   `https://flimmer.example.com` behind a proxy.
3. Click **Skapa konto** (Create Account), which works while registration is open. Every new
   account gets a workspace of its own.
4. Everyone else joins with an invite link: a workspace's owner or administrator makes one in
   Flimmer (Workspace Settings › Members › Invite…), and the person invited opens it, or pastes
   it under **Har du en inbjudningslänk?** (Have an Invite Link?) on the sign-in card. Invite
   links are not for agents (rule 8): never ask for one and never open one. With registration
   closed, the operator can also make an account on the server with
   `npm run user:create -- --email … --name …`, which asks for the password itself.

The app keeps the sign-in in the macOS keychain, per server address, and needs server version
1.0.0 or later. To go back to local mode, the user chooses **Arbeta på den här Macen** under
**Arbetssätt**. A project made in local mode moves to the server as a project package
(File › Export Project… in local mode, then File › Import Project… while connected).

### 8. Stop, start again, update

Control-C stops the server and `docker compose stop` the database. Next time:
`docker compose start postgres`, then `npm run dev` in `server/`. To update, back up first (the
README's "Backups"), then `git pull`, and in `server/`: `npm ci`, `npm run build`,
`npm run db:migrate`, and start the server again.

## Setting up a Flimmer server

Flimmer has two modes. **Work on This Mac** (local mode) is for one person and needs nothing
installed: everything it runs comes with Flimmer.app. **A Flimmer server** (server mode) is for
working together: accounts, workspaces and projects on one computer that everybody's Flimmer
connects to. Nobody hosts one for you: the user runs their own, on a Mac, a Linux computer or a
VPS. This guide sets one up, with a check after every step and the answer to expect.

### First: do you need a server?

Ask the user: **"Do you need to work together with other people (members, roles, live cursors,
team chat, client links)?"**

- **No:** say "Use Work on This Mac. Nothing to install." and stop here. Nothing else in this
  guide applies.
- **Yes:** go on.

### Rules for an agent

1. Run no command without the user's yes for each step that changes the machine.
2. No `curl … | sh`, and `sudo` only where the step says why.
3. Never open the database port to the outside.
4. Never print secrets.
5. Ask before anything that costs money, for example a VPS or a domain.

A check (a command that only reads) may be run when the user has said yes to its step. Every
download in this guide is named with its source and its sum or digest: show them to the user
before anything is fetched, and compare the sum after.

### From Work on This Mac to a server: the project package

Projects made with Work on This Mac stay on that Mac. To move one, the user exports it there
(**Arkiv › Exportera projekt…**, File › Export Project…: a `.flimmerproject` file), connects
Flimmer to the server, and imports it (**Arkiv › Importera projekt…**). The import makes a new
project with new ids, owned by whoever imports it; nothing on the server is written over.

The package carries the project: its stories, scenes, shots, clips and takes, the assets with
their details, the canvas, the screenplays, the timeline, and every picture, film and sound they
use. **It does not carry:** members and every other person, comments, team chat, client links
(share links), API keys and every other setting, the trash, the generation history, the
providers' ids and addresses, script versions and branches, and the library (characters,
locations, props). The package's manifest counts what was left out.

**ElevenLabs:** its key is in the Mac's keychain and never goes into a package, and a server
offers no ElevenLabs voices. Sound already made with ElevenLabs goes with the project as media.

### How safe Work on This Mac's database is

Work on This Mac keeps its database in PGlite (PostgreSQL in WebAssembly), inside Flimmer's own
helper process. **PGlite promises nothing about fsync.** Its documentation describes only the
option `relaxedDurability` (https://pglite.dev/docs/api), says of its Node file system only that
it "uses the Node.js file system API to implement a VFS" (https://pglite.dev/docs/filesystems),
and says nothing about durability elsewhere (https://pglite.dev/docs/about); the version Flimmer
uses has no fsync for files at all. A change is in the Mac's memory when Flimmer says it is
saved, and reaches the disk when macOS writes it there.

What was measured (one large made-up project: 200 scenes, 5,000 shots, 5,000 assets, 5,000 sound
clips, 20,000 canvas nodes, 20 screenplays; on a disk image):

- **A crash of Flimmer or its helper lost nothing that was saved.** 30 of 30 forced crashes
  (`SIGKILL` in the middle of 100 simultaneous writes, five of them killed again while starting
  after the crash) opened cleanly, with every confirmed change there, unconfirmed ones gone or
  whole, and no damage found by PostgreSQL's own checks (amcheck). None needed a backup.
- **A power cut or a kernel panic was not tried**; it cannot be with this setup. Without fsync it
  can leave the database damaged. That is what the automatic backups are for: every five minutes
  when something changed, and when Flimmer quits.
- A start took about a second (about five the very first time), and the helper used 0.2–0.9 GB
  of memory. A backup of that project took about 2 seconds and 26 MB; a restore took about 5
  seconds, and worked for a database that did not open, a damaged page, a missing data folder
  and a damaged newest backup (the one before it was used).
- A damaged page does not stop the database from opening: Flimmer found out only when it read
  that page (fixed since: see below).

What the measurement found, fixed since (2026-11-20):

- **What was written before a crash is backed up soon after the next start.** Flimmer now notes
  on disk that a backup is needed when the first change after a backup is made, and a start
  that finds the note takes a backup within five minutes. (Before, the count was in memory
  only: after a crash, those changes went into a backup only once something new was written.)
- **A new shot always has its clip.** The shot and its default clip are now written in one
  transaction. (Before, a crash between the two left a shot without its clip, twice in the 20
  crashes; the shot had not been confirmed.)
- **A damaged page is found when Flimmer starts.** Before the database is used, Flimmer reads
  every page of every table (about 70 ms for that project). A table that cannot be read stops
  the start: Flimmer says that part of the database is damaged and offers the newest intact
  backup. (Before, it opened as usual, and the damage came at the first read of that page.) It
  does not read indexes, or a row whose page looks whole.
- **A damaged backup is marked and never offered.** Every backup has its length and sha256
  beside it, and Flimmer reads the whole copy against them whenever it lists the backups. One
  that was cut short or changed on disk is listed as damaged, is not offered for restoring, and
  a restore skips it. (Before, a backup cut to half its length was listed like the others.)

For work that must survive a power cut without going back to the last backup, use a Flimmer
server: PostgreSQL there asks the system to write every change to disk before it confirms it.

### Choose the way

| | A Mac | A Linux computer | A VPS |
|---|---|---|---|
| Database | Postgres.app, or Docker Desktop with only the database in Docker | in `compose.production.yml` | as Linux |
| The server | on the Mac, with Node.js and ffmpeg | in its own container | as Linux |
| HTTPS | Caddy from its tarball, checked with SHA-512 | Caddy in the same compose file | as Linux, with a domain |
| Open to the network | 80 and 443 (Caddy) | 80 and 443 (Caddy) | 80 and 443, and SSH for the user |

On Linux and on a VPS everything runs in `compose.production.yml`, in the server's repository:
the database, the server in a container of its own, and Caddy, on a network of their own. Only
Caddy publishes ports, 80 and 443; the database and the server publish none.

**A VPS** is rented from a VPS provider, and its domain from a domain registrar. Both cost
money: ask the user before anything is bought, and let the user choose. Use a current Ubuntu LTS
or Debian. SSH: keys only, password sign-in off, and preferably only from the user's own
address; the provider's console is the way in if SSH is lost.

### Fixed versions

The versions this guide is written for. Flimmer's register (`GET /api/v1/requirements` in
Flimmer's agent API; the section "What Flimmer may need installed") has each one's source,
licence, sum or digest, where it goes and how it is removed.

- **Node.js 26.13.1** (LTS). On a Mac `node-v26.13.1-darwin-arm64.tar.xz`, sha256
  `af6202f5370a3a5209e85dc543758dfd9f44c8726626a236730cd603a67a8559`. In the server's container the official image
  `node:26.13.1-trixie-slim@sha256:e6bedef217677b276c591795e169840edd9096dbf13f29df8ef8d1856b8820bc`, of which only node and npm are taken.
- **PostgreSQL 16.16**: `postgres:16.16-alpine@sha256:1d5b02d3a9941fbd52437db4107f8c52d6297dac553ca1e5c299ebb3756b4857`, or Postgres.app with PostgreSQL
  16 on a Mac. PostgreSQL 17 and 18 are not tried.
- **Caddy 2.11.9**: `caddy:2.11.9-alpine@sha256:003a97808e781aa9f7e75cc2f43d34d461099031faf5e20faefb9f61126836f0`, or on a Mac `caddy_2.11.9_mac_arm64.tar.gz`, SHA-512
  `166a8fdd183dc597ebe3a12d71e2e8eb313ab673ae8d3e286cb92bb0078d04233c23347543f7d7e8285b44136416e6718b0d106afe973de8ede4d81b6809c6bb` (Caddy publishes SHA-512, not sha256).
- **ffmpeg 8.0 or later**, with ffprobe. The server's container has Ubuntu 26.04's.
- **Docker Desktop 4.27.0 or later**, on a Mac and only for its Docker way. Its
  licence asks larger organizations for a paid subscription: say so.

### The secrets

The server needs `JWT_SECRET`, `JWT_REFRESH_SECRET` and its database; this guide also sets
`SETTINGS_ENCRYPTION_KEY`, which encrypts the API keys that workspaces store. They are made on
the user's machine with `openssl rand`, written to `.env` in the repository's root folder with
mode 600, and never printed, not even in a check. In the repository's root folder:

```sh
( umask 077
  pg=$(openssl rand -hex 24)
  {
    echo "POSTGRES_PASSWORD=$pg"
    echo "DATABASE_URL=postgresql://flimmer:$pg@127.0.0.1:5432/flimmer"
    echo "JWT_SECRET=$(openssl rand -hex 32)"
    echo "JWT_REFRESH_SECRET=$(openssl rand -hex 32)"
    echo "SETTINGS_ENCRYPTION_KEY=$(openssl rand -base64 32)"
  } > .env
  chmod 600 .env )
```

Then the settings that are not secret, with the user's own domain and the address of the
server's administrator:

```sh
cat >> .env <<'END'
NODE_ENV=production
HOST=127.0.0.1
TRUST_PROXY=loopback
FLIMMER_DOMAIN=flimmer.example.com
FLIMMER_TLS=
PUBLIC_URL=https://flimmer.example.com
SERVER_ADMIN_EMAILS=admin@example.com
END
```

`FLIMMER_TLS` is what Caddy does for the certificate. **Empty with a real domain:** Caddy gets
one from Let's Encrypt. **Without a domain, and only for a trial:** `FLIMMER_TLS=tls internal`,
with a name of the user's own in `FLIMMER_DOMAIN` and `PUBLIC_URL`. Caddy then signs with its
own authority, which no client trusts until its user chooses to (the agent never changes a
keychain or a trust setting); never for a server that others use.

Check: `stat -c %a .env` (Linux) or `stat -f %Lp .env` (Mac) → `600`; `cut -d= -f1 .env` → the
names only, one a line: `POSTGRES_PASSWORD`, `DATABASE_URL`, `JWT_SECRET`, `JWT_REFRESH_SECRET`,
`SETTINGS_ENCRYPTION_KEY`, `NODE_ENV`, `HOST`, `TRUST_PROXY`, `FLIMMER_DOMAIN`, `FLIMMER_TLS`,
`PUBLIC_URL`, `SERVER_ADMIN_EMAILS`. Never `cat .env`. In compose, the container's own `HOST`, `TRUST_PROXY`
and `DATABASE_URL` replace the file's (`compose.production.yml`).

- With `NODE_ENV=production` the server does not start with a development password of the
  repository's `docker-compose.yml`, a known placeholder in a secret, a JWT secret shorter than
  32 bytes, the same value for `JWT_SECRET` and `JWT_REFRESH_SECRET`, or a
  `SETTINGS_ENCRYPTION_KEY` that is not 32 bytes: it names the variable, never the value. The
  lines above make 64 characters for each JWT secret and 32 bytes for the key. Never copy a
  value from `docker-compose.yml` or `.env.example` into `.env`.
- **`SETTINGS_ENCRYPTION_KEY` must never be in the same copy as a database backup**: a dump
  without the key gives nobody the stored keys; with it, it does. A changed or lost key makes
  the stored keys unreadable (they are entered again); a changed JWT secret signs everybody out.
- Optional, in the same file: `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS` and `SMTP_FROM`
  (needed when `SMTP_HOST` is set) for password reset mails; `OPENROUTER_API_KEY` for the
  Copilot, the screenplay tools and image descriptions. `.env.example` describes every variable.
  A key comes from the user; never read one out of another file.

### Linux or a VPS: everything in compose

In a terminal on that computer, as a user that is not root and is in the `docker` group.

#### 1. The tools

```sh
docker version --format '{{.Server.Version}}'
docker compose version
git --version
openssl version
dpkg --print-architecture
```

Expect: a Docker Engine version; `Docker Compose version v2.24.0` or later; any git and openssl;
`arm64`. **Only arm64 for now:** the server's image checks two prebuilt binaries against sums
read on arm64 (step 6), and on any other architecture, `amd64` included (most VPSs), its build
stops at that check. Say so to the user before anything else is done; an arm64 VPS (Ampere,
Graviton) or computer works.
Docker Engine comes from the distribution's or Docker's signed package repository, never from a
script off the web: `sudo apt install docker.io docker-compose-v2` on Ubuntu (sudo: it installs
system packages).

#### 2. The server's code

The repository has no release tags yet. Choose the commit with the user (the newest on `main`,
or the one they name), write it down, and check out exactly that one:

```sh
git clone https://github.com/fltman/flimmer-server flimmer-server
cd flimmer-server
git checkout <commit>
git rev-parse HEAD
```

Check: `git rev-parse HEAD` → the commit written down. Everything below runs in `flimmer-server`.

#### 3. The secrets

As in "The secrets" above. Check: `600`, and the names only.

#### 4. The domain

The domain's A record (and AAAA, with IPv6) points at this computer's public address, and ports
80 and 443 reach it: Let's Encrypt needs both before Caddy gets a certificate. Check:
`getent hosts flimmer.example.com` → this computer's public address. No domain, for a trial
only: `FLIMMER_TLS=tls internal` in `.env` ("The secrets"), and no step here.

#### 5. The database

Compose gives the database, the server and Caddy a network of their own, `172.29.89.0/24`, with
Caddy at `172.29.89.10`. First see that no network on this computer has those addresses (both
commands only read):

```sh
docker network inspect --format '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{end}}' $(docker network ls -q)
ip -4 route
```

Expect: no subnet that holds `172.29.89.0/24` or lies inside it (`172.29.0.0/16` and
`172.16.0.0/12` hold it; Docker's own `bridge`, usually `172.17.0.0/16`, does not), and no route
to `172.29.89.`…. When one does, `up` would stop with `Pool overlaps with other one on this
address space`. Then choose, with the user, another private /24 that no line above has, for
example `172.30.89.0/24`, and write its first three numbers in `.env`:

```sh
echo 'FLIMMER_SUBNET=172.30.89' >> .env
```

That one variable gives the network (`FLIMMER_SUBNET.0/24`), Caddy's fixed address
(`FLIMMER_SUBNET.10`) and the server's `TRUST_PROXY`, so the three always agree; nothing else
is changed. Its name is then on the list of `cut -d= -f1 .env` too. To change it after the
containers were made: `docker compose -f compose.production.yml down` (without `-v`: the
database and the uploads stay) and `up` again. Then:

```sh
docker compose -f compose.production.yml up -d postgres
```

The first time, this fetches `postgres:16.16-alpine@sha256:1d5b02d3a9941fbd52437db4107f8c52d6297dac553ca1e5c299ebb3756b4857`. Check:

```sh
docker compose -f compose.production.yml exec postgres pg_isready -U flimmer -d flimmer
docker compose -f compose.production.yml exec postgres psql -U flimmer -tAc 'show server_version'
docker compose -f compose.production.yml port postgres 5432
```

Expect: `/run/postgresql:5432 - accepting connections` (the image's socket folder);
`16.16`; and for the port `:0` or nothing (some Compose versions say
`no port 5432/tcp for container …` instead): the database publishes no port on this computer and
is reached on the compose network only. Not `ss -ltn | grep 5432`: that also finds another
PostgreSQL on this computer, which is not Flimmer's.

#### 6. The server's image

`server/Dockerfile.production` builds it: node and npm from the Node image, on `ubuntu:26.04`
for its ffmpeg 8; `npm ci` checked against `server/package-lock.json`; the build; then only the
production dependencies, run by a user of its own. First its Node image:

```sh
grep '^ARG NODE_IMAGE=' server/Dockerfile.production
```

Expect: `ARG NODE_IMAGE=node:26.13.1-trixie-slim@sha256:e6bedef217677b276c591795e169840edd9096dbf13f29df8ef8d1856b8820bc`. When it says anything else, stop and tell the user:
the server's code is not the version this guide is written for. Then:

```sh
docker compose -f compose.production.yml build server
```

This fetches the Node and Ubuntu images; Ubuntu's ffmpeg and the packages it needs, from Ubuntu's
signed archive (apt checks its signature): `archive.ubuntu.com` (resolute, -updates, -backports)
and `security.ubuntu.com` (resolute-security), also on arm64; the server's npm packages
(sharp's binaries among them, checked by the lock file); and the prebuilt binaries of canvas
and bcrypt, which their install scripts fetch from GitHub and the lock file does not check. Their sources publish no sum for them (bcrypt's archive goes straight into tar, so not
even its sum can be read), so right after `npm ci` the build compares the two installed files,
`bcrypt_lib.node` and `canvas.node`, with sha256 sums in `server/scripts/check-native-sums.sh`.
**Those sums are our own observation** of a build on arm64 (2026-11-20), not the sources': they
say the files are the same as then. Expect, in the build's output:
`check-native-sums: bcrypt/lib/binding/napi-v3/bcrypt_lib.node ok (linux/arm64)` and the same
for `canvas/build/Release/canvas.node`. A line `… has sha256 …, not …` or `… is missing` stops
the build: stop, and tell the user. On another architecture the build stops with `the sha256 of
bcrypt's and canvas's prebuilt binaries is not fixed for linux/amd64`: that is the check doing
its job, not a fault to work around; never edit the sums. Check:

```sh
docker compose -f compose.production.yml run --rm --no-deps server node --version
docker compose -f compose.production.yml run --rm --no-deps server ffmpeg -hide_banner -version
docker compose -f compose.production.yml run --rm --no-deps server node -e "require('bcrypt'); require('canvas'); require('sharp'); console.log('native ok')"
```

Expect: `v26.13.1`; a first line `ffmpeg version 8.`… (or later); `native ok`.

#### 7. The schema

```sh
docker compose -f compose.production.yml run --rm server npm run db:migrate
```

Expect the first time `Schema 0 → N: 0001_init, …`, where N is the number of the newest file in
`server/migrations/`; run again, `Schema is up to date (version N).` Never `db:push` on a
server: it changes tables without a version, and the server then refuses the database.

#### 8. The first administrator

```sh
docker compose -f compose.production.yml run --rm server npm run user:create -- --email admin@example.com --name "Admin Name" --server-admin
```

The address is the one in `SERVER_ADMIN_EMAILS`. **The user types the password** at the prompt,
twice, and nothing shows. Never type it for them, and never put it in the command. Expect:
`Made the account admin@example.com (the server administrator: SERVER_ADMIN_EMAILS), with the
workspace "…".` and exit status 0. More in "Accounts, registration and invites" below.

#### 9. Start

```sh
docker compose -f compose.production.yml up -d
docker compose -f compose.production.yml ps
```

Expect: `postgres`, `server` (healthy) and `caddy` running. In the column `PORTS` only `caddy`
has published ports, the ones with an arrow: `0.0.0.0:80->80/tcp`, `0.0.0.0:443->443/tcp`.
`postgres` shows `5432/tcp` and `server` `3001/tcp` without an arrow: those ports are only
exposed, on the compose network, and published nowhere on this computer. Check that only Caddy
is published:

```sh
docker compose -f compose.production.yml port caddy 443
docker compose -f compose.production.yml port server 3001
docker compose -f compose.production.yml port postgres 5432
```

Expect: `0.0.0.0:443` for `caddy` (and `[::]:443` with IPv6); `:0` or nothing for `server` and
`postgres`, as in step 5. Then, through Caddy:

```sh
curl -sS https://flimmer.example.com/health
curl -sS https://flimmer.example.com/health/ready
```

Expect: `{"status":"ok","name":"flimmer-server","version":"…","mode":"server","timestamp":"…"}`
(`/health` is the process, and never asks the database) and `{"db":"ok"}` (`/health/ready`
asks the database; `503` with `"code":"db_unavailable"` when it does not answer). Without a
certificate yet, `docker compose -f compose.production.yml logs caddy` says why.

#### 10. The client's real address

As in "Behind Caddy: the client's real address" below. In compose, `TRUST_PROXY` is Caddy's
fixed address on the compose network, `172.29.89.10` (`FLIMMER_SUBNET.10` when step 5 set
another network), set in `compose.production.yml`.

#### 11. The firewall

```sh
sudo ufw default deny incoming
sudo ufw allow from <the user's address> to any port 22 proto tcp
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw enable
sudo ufw status
```

sudo: the firewall is the system's. Allow SSH before `enable`, and keep the SSH session open
until a second one has signed in. Expect: `Status: active`, with only 22 (from that address), 80
and 443. Ports that Docker publishes go past ufw, which is why only Caddy publishes any. Check
from another computer: `nc -zv -w 3 flimmer.example.com 5432` → refused, or timed out.

### A Mac

The server runs on the Mac itself, as the user who is signed in, never as root.

#### 1. The tools

Node.js 26.13.1 from nodejs.org, checked with its sum:

```sh
mkdir -p ~/flimmer && cd ~/flimmer
curl -fLO https://nodejs.org/dist/v26.13.1/node-v26.13.1-darwin-arm64.tar.xz
shasum -a 256 node-v26.13.1-darwin-arm64.tar.xz
```

Expect: `af6202f5370a3a5209e85dc543758dfd9f44c8726626a236730cd603a67a8559  node-v26.13.1-darwin-arm64.tar.xz`. Anything else: stop, and delete
the file. Then:

```sh
tar -xJf node-v26.13.1-darwin-arm64.tar.xz
export PATH="$HOME/flimmer/node-v26.13.1-darwin-arm64/bin:$PATH"
node --version
```

Expect: `v26.13.1`. ffmpeg 8.0 or later, with ffprobe: `brew install ffmpeg` (Homebrew's build,
GPL), or a static build for macOS linked from https://ffmpeg.org/download.html (check its sum as
its page gives it). What the server uses of it: an H.264 encoder (`libx264`, or
`h264_videotoolbox` on a Mac) and an AAC encoder (`aac`, or `aac_at` on a Mac) for MP4 renders;
`prores_ks` and `pcm_s16le` for ProRes and WAV; `png` for video thumbnails; ffmpeg 8's `scale`
with colour management, which brings HDR clips to SDR (an older ffmpeg leaves them untouched);
and the bitstream filters `setts` and `noise`, which end a film's sound on its last frame. Check:

```sh
ffmpeg -hide_banner -version | head -1
ffprobe -hide_banner -version | head -1
ffmpeg -hide_banner -encoders | grep -wE 'libx264|h264_videotoolbox|aac|aac_at|prores_ks|pcm_s16le|png'
ffmpeg -hide_banner -bsfs | grep -xE 'setts|noise'
```

Expect: `ffmpeg version 8.`… (or later) and `ffprobe version 8.`…; among the encoders at least
one H.264 encoder, one AAC encoder, `prores_ks`, `pcm_s16le` and `png`; and `noise` and `setts`.
Without an H.264 or AAC encoder the server still runs, and a render that needs one answers
`missing_encoder`.

#### 2. The server's code and the secrets

As steps 2 and 3 of the Linux way, with the repository in `~/flimmer-server`.

#### 3. The database, with Postgres.app

Postgres.app with PostgreSQL 16 from https://postgresapp.com/downloads.html (the
file the register's entry `postgres-app` names): drag it to Applications, open it, press
**Initialize**. Show the user its Team ID, which is not published:
`codesign -dv --verbose=2 /Applications/Postgres.app 2>&1 | grep TeamIdentifier`. Then the
database's user, with the password from `.env` and without printing it, in the repository's
root folder:

```sh
( set -a; . ./.env; set +a
  printf '%s\n' '\getenv pw POSTGRES_PASSWORD' "create role flimmer login password :'pw';" 'create database flimmer owner flimmer;' \
    | /Applications/Postgres.app/Contents/Versions/16/bin/psql -h 127.0.0.1 -d postgres -v ON_ERROR_STOP=1 )
```

Expect: `CREATE ROLE` and `CREATE DATABASE`. Check: `lsof -nP -iTCP:5432 -sTCP:LISTEN` → only
`127.0.0.1:5432` and `[::1]:5432`.

#### 3, the other way. The database, with Docker Desktop

```sh
docker compose -f compose.production.yml -f compose.mac.yml up -d postgres
```

`compose.mac.yml` publishes the database on the Mac's loopback, and nowhere else. Check:
`docker compose -f compose.production.yml -f compose.mac.yml exec postgres pg_isready -U flimmer -d flimmer`
→ `accepting connections`; `lsof -nP -iTCP:5432 -sTCP:LISTEN` → only `127.0.0.1:5432`.

#### 4. Install and build

```sh
cd server
npm ci
npm run build
```

This fetches the server's npm packages (checked against `package-lock.json`) and the prebuilt
binaries of canvas and bcrypt, which nothing checks on a Mac: no sums for darwin-arm64 are read
(say so to the user). Check: `ls dist/index.js dist/cli/migrate.js` → both;
`node -e "require('bcrypt'); require('canvas'); require('sharp'); console.log('native ok')"` →
`native ok`.

#### 5. The schema and the first administrator

In `server`: `npm run db:migrate`, with the answers of step 7 of the Linux way. Then
`npm run user:create -- --email admin@example.com --name "Admin Name" --server-admin`, where the
user types the password, as in step 8.

#### 6. Start, with launchd

`~/Library/LaunchAgents/local.flimmer.server.plist`, with the user's own paths in place of
`/Users/me`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>local.flimmer.server</string>
  <key>ProgramArguments</key>
  <array><string>/Users/me/flimmer/node-v26.13.1-darwin-arm64/bin/node</string><string>dist/index.js</string></array>
  <key>WorkingDirectory</key><string>/Users/me/flimmer-server/server</string>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>/opt/homebrew/bin:/usr/bin:/bin</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>/Users/me/flimmer/server.log</string>
  <key>StandardErrorPath</key><string>/Users/me/flimmer/server.log</string>
</dict>
</plist>
```

```sh
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.flimmer.server.plist
```

It runs while the user is signed in to the Mac, and reads `.env` in the repository's root
folder. Check:

```sh
grep 'running on' ~/flimmer/server.log
curl -sS http://127.0.0.1:3001/health
curl -sS http://127.0.0.1:3001/health/ready
lsof -nP -iTCP:3001 -sTCP:LISTEN
```

Expect: `Flimmer server 1.0.0 running on http://127.0.0.1:3001`; the `/health` answer with
`"mode":"server"`; `{"db":"ok"}`; only `127.0.0.1:3001`.

#### 7. Caddy

From Caddy's own releases, checked with its SHA-512:

```sh
cd ~/flimmer
curl -fLO https://github.com/caddyserver/caddy/releases/download/v2.11.9/caddy_2.11.9_mac_arm64.tar.gz
curl -fLO https://github.com/caddyserver/caddy/releases/download/v2.11.9/caddy_2.11.9_checksums.txt
shasum -a 512 caddy_2.11.9_mac_arm64.tar.gz
grep ' caddy_2.11.9_mac_arm64.tar.gz$' caddy_2.11.9_checksums.txt
```

Expect, both times: `166a8fdd183dc597ebe3a12d71e2e8eb313ab673ae8d3e286cb92bb0078d04233c23347543f7d7e8285b44136416e6718b0d106afe973de8ede4d81b6809c6bb`. Anything else: stop, and delete the files.
Then `mkdir caddy && tar -xzf caddy_2.11.9_mac_arm64.tar.gz -C caddy && ./caddy/caddy version` →
`v2.11.9` …. Never remove a quarantine flag and never turn Gatekeeper off: fetched
with curl the file has no such flag, and the SHA-512 is its check.

Run it with launchd too: `~/Library/LaunchAgents/local.flimmer.caddy.plist`, as the server's,
with `ProgramArguments` `/Users/me/flimmer/caddy/caddy`, `run`, `--config`,
`/Users/me/flimmer-server/Caddyfile`, `--adapter`, `caddyfile`, and `EnvironmentVariables`
`FLIMMER_DOMAIN` (the domain), `FLIMMER_UPSTREAM` `127.0.0.1:3001` and, without a real domain,
`FLIMMER_TLS` `tls internal`. The repository's `Caddyfile` sets `skip_install_trust`: Caddy never
puts its own authority into the Mac's keychain. With `tls internal`, every client Mac has to
trust Caddy's authority; that is the user's own choice, and the agent never changes a keychain
or a trust setting. A real domain needs its A record pointing at the studio and ports 80 and 443
forwarded to the Mac by the user's router. Check: `curl -sS https://flimmer.example.com/health`
→ the `/health` answer.

### Behind Caddy: the client's real address

The server counts sign-in, registration and share link password attempts per sender. Behind
Caddy every request comes from Caddy, unless the server is told to believe the address that
Caddy passes on: `TRUST_PROXY=loopback` on a Mac (Caddy on the same machine; with
`HOST=127.0.0.1` and no `TRUST_PROXY` the server does not start), Caddy's own address in
compose. Never `TRUST_PROXY=true`. Check, **from another computer** than the server:

```sh
curl -sS https://flimmer.example.com/health/client
curl -sS -H 'X-Forwarded-For: 203.0.113.9' https://flimmer.example.com/health/client
```

Expect, both times: `{"address":"…"}` with that computer's own address as the server sees it,
never `127.0.0.1`, `::1` or Caddy's `172.29.89.10` (or `FLIMMER_SUBNET.10`), and not `203.0.113.9`: a header the client
sends is not believed, because Caddy sets the address itself.

**The counters are in the server's memory:** a restart empties them, and two server processes
count apart. Run one server process.

### Accounts, registration and invites

- **The first administrator** is made on the server with `npm run user:create`, as above. An
  address in `SERVER_ADMIN_EMAILS` can never be registered through the API.
- **Registration is closed** (`REGISTRATION=closed`, the default with `NODE_ENV=production`).
  Check, from another computer:
  `curl -sS -X POST https://flimmer.example.com/api/auth/register -H 'Content-Type: application/json' -d '{"email":"nobody@example.invalid","password":"not-a-password","name":"Nobody"}'`
  → `"code":"registration_closed"` (status 403), and no account is made. Never set
  `REGISTRATION=open` on a server that others can reach.
- **Invites replace open registration.** A workspace's owner or administrator makes an invite
  link in Flimmer (**Workspace Settings › Members › Invite…**): for one person, as editor or
  viewer, once, within 7 days. Invite links are not for agents: never make, ask for or open
  one, even on a test server you set up yourself. More accounts by hand: `npm run user:create`
  again, without `--server-admin`.
- **Roles:** workspace owner, admin, editor and viewer; project owner, editor and viewer. What
  each may do: the manual's chapter "Workspace and account", section **Roles**, and the server's
  README, section **Roles**.

### Backups

Every night, the database first and the uploads after it, on a schedule: a systemd timer or
cron on Linux, launchd on a Mac. Keep 7 daily and 4 weekly copies, and never run `purge:*` while
a backup runs. The backups are as private as the server: their folder is the backing-up user's
own, mode 700, and every file in it mode 600. Make the folder once:

```sh
install -d -m 700 /srv/flimmer-backups
```

When `/srv` belongs to root, the user makes it instead with
`sudo install -d -m 700 -o "$(id -un)" /srv/flimmer-backups` (sudo: `/srv` is the system's). Then
every backup, with `umask 077` first so that what is written is 600. The compose way, in
`flimmer-server`:

```sh
( umask 077
  day=$(date +%F)
  docker compose -f compose.production.yml exec -T postgres pg_dump -U flimmer -Fc flimmer > /srv/flimmer-backups/flimmer-db-$day.dump
  docker compose -f compose.production.yml exec -T server tar czf - -C /app/server uploads > /srv/flimmer-backups/flimmer-uploads-$day.tgz )
```

On a Mac, in the repository's root folder, with Postgres.app's `pg_dump` (or the compose
command above, with `-f compose.mac.yml` added), and the folder made once with
`install -d -m 700 ~/flimmer-backups`:

```sh
( umask 077
  set -a; . ./.env; set +a
  PGPASSWORD="$POSTGRES_PASSWORD" /Applications/Postgres.app/Contents/Versions/16/bin/pg_dump -h 127.0.0.1 -U flimmer -Fc flimmer > ~/flimmer-backups/flimmer-db-$(date +%F).dump
  tar czf ~/flimmer-backups/flimmer-uploads-$(date +%F).tgz -C server uploads )
```

The scheduled job runs the same lines, `umask 077` included. Check, after the first backup:

```sh
stat -c '%a %U %n' /srv/flimmer-backups /srv/flimmer-backups/*
```

Expect: `700` and the backing-up user for the folder, `600` for every file, and no other number
(on a Mac: `stat -f '%Lp %Su %N' ~/flimmer-backups ~/flimmer-backups/*`). A file with `644` was
written without `umask 077`: `chmod 600` it, and put the `umask` into the job.

**Never in the same copy as the dumps:** `.env` (the JWT secrets, `SETTINGS_ENCRYPTION_KEY`, the
server's provider keys, `SMTP_PASS`) and Caddy's data (the `caddy_data` volume, or
`~/Library/Application Support/Caddy` on a Mac: the private keys of the certificates and of
Caddy's own authority). Keep a copy of `.env` somewhere else, as safe as the server. A dump has
the share links' tokens as they are: keep the dumps as private as the server, and if one gets
out, revoke the links (**Revoke All Links…** in the workspace's settings).

**Try a restore** once a month and after every update, into a database of its own. The compose
way:

```sh
docker compose -f compose.production.yml exec -T postgres createdb -U flimmer flimmer_restore
docker compose -f compose.production.yml exec -T postgres pg_restore -U flimmer -d flimmer_restore --no-owner < /srv/flimmer-backups/flimmer-db-<day>.dump
mkdir restore-test && tar xzf /srv/flimmer-backups/flimmer-uploads-<day>.tgz -C restore-test
FLIMMER_DATABASE=flimmer_restore docker compose -f compose.production.yml run --rm --no-deps \
  -v "$PWD/restore-test/uploads:/restore/uploads:ro" -e UPLOADS_DIR=/restore/uploads server npm run media:check
echo "status $?"
```

Expect: the counts per project and `status 0` (`3`: files are missing; `1`: the check failed).
Then remove the trial: `docker compose -f compose.production.yml exec -T postgres dropdb -U
flimmer flimmer_restore` and `rm -r restore-test`. On a Mac the same with Postgres.app's
`createdb -h 127.0.0.1 -O flimmer flimmer_restore` and `pg_restore -h 127.0.0.1 -U flimmer`, and
`npm run media:check` in `server` with `DATABASE_URL` naming `flimmer_restore` and `UPLOADS_DIR`
the unpacked folder, both set in a subshell from `.env`, so that nothing is printed.

### Updating

Back up first, and try that restore. Write down the commit that runs now (`git rev-parse HEAD`).
The compose way:

```sh
git fetch
git checkout <new commit>
docker compose -f compose.production.yml build server
docker compose -f compose.production.yml run --rm server npm run db:migrate
docker compose -f compose.production.yml up -d server
```

On a Mac: `git fetch && git checkout <new commit>`, then in `server` `npm ci && npm run build &&
npm run db:migrate`, and `launchctl kickstart -k gui/$(id -u)/local.flimmer.server`. Check:
`/health` → the new `"version"`, and `/health/ready` → `{"db":"ok"}`.

**The schema check:** the server reads the database's schema version when it starts. Older, or
none (a database built with `db:push`), and not migrated: it does not start, and names the
command. In compose (`compose.production.yml` sets `FLIMMER_DEPLOYMENT=compose` for it) that is
`docker compose -f compose.production.yml run --rm server npm run db:migrate`, in the
repository's root folder; on a Mac, `cd server && npm run db:migrate`. Newer than the server:
`database schema N is newer than this server (M); restore the dump or update`.

**Going back:** there are no down migrations. Go back from the dump taken before the update,
with the user's yes, and only with a dump whose restore was tried: stop the server, drop the
database and make it again, restore the dump, check out the commit written down, build, start.
The compose way:

```sh
docker compose -f compose.production.yml stop server
docker compose -f compose.production.yml exec -T postgres dropdb -U flimmer flimmer
docker compose -f compose.production.yml exec -T postgres createdb -U flimmer flimmer
docker compose -f compose.production.yml exec -T postgres pg_restore -U flimmer -d flimmer --no-owner < /srv/flimmer-backups/flimmer-db-<before>.dump
git checkout <the commit written down>
docker compose -f compose.production.yml build server
docker compose -f compose.production.yml up -d server
```

On a Mac: `launchctl bootout gui/$(id -u)/local.flimmer.server`, Postgres.app's `dropdb` and
`createdb -O flimmer flimmer`, `pg_restore -h 127.0.0.1 -U flimmer -d flimmer --no-owner`, the
old commit, `npm ci && npm run build` in `server`, and `launchctl bootstrap` as in step 6.

### Connecting the app

In Flimmer: **Flimmer › Settings… › Way of Working › Connect to a Server**, the address
`https://flimmer.example.com` on the sign-in card (or under the **Server** tab), and the
administrator's account. Flimmer needs server version 1.0.0 or later. Check, with Flimmer's
agent API: `GET /api/v1/status` → `"mode":"server"`, `"serverURL":"https://flimmer.example.com"`
and `"signedIn":true`.

- **The API keys belong to the workspace** in server mode: **Workspace Settings › API Keys**,
  added there by its owner or an administrator. `providerKeys` in `GET /api/v1/status` is the
  open workspace's.
- **ElevenLabs is not offered in server mode**: its key is personal, and its voices are only in
  Work on This Mac.
- **Automatic image analysis** is off unless the server's `.env` has
  `AUTO_ANALYZE_UPLOADS=true`. It runs on the server's own key (`OPENROUTER_API_KEY`); a
  workspace's own key only when its owner or an administrator chooses so in its settings. Every
  new image then costs money, at a price not known before. Turn it on only when the user asks
  for it, knowing that.

## Operations

### `guide.get`: `GET /flimmer`

This guide, as Markdown.

Tier: advanced. Requires nothing. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/flimmer'
```

Response:

```markdown
# Flimmer agent guide …
```

### `status.get`: `GET /api/v1/status`

What Flimmer shows right now: app version and bundle id (`app.bundleID`: `com.brattoo.flimmer`, `com.brattoo.flimmer.debug` in a debug build, or `com.brattoo.flimmer.debug.guest` in a guest copy of one, made for a visiting test), the answering process and its port (`app.pid`, `app.port`: integers; talk to the pid you started), how Flimmer runs (`mode`: `local` on this Mac alone with its own embedded server and no account, or `server` against a Flimmer server; `serverURL` is that server's address, and null in local mode: the embedded server answers only Flimmer itself), sign-in, workspace, the frontmost project, its mode and its format (`project.frameRate`: an exact rational, e.g. `{"num":24000,"den":1001,"label":"23.976"}`; `project.resolution`: the frame size in pixels; the timecode, frame stepping, render and exports use them; read-only here, the user changes them in Projektinställningar), what is selected in it (`selection`: the timeline's audio clip, canvas nodes, scene; read-only, so "this clip" can be resolved; the audio clip has `takeGroupId` (its take group, null when in none), `takeActive` (whether it is the group's active take) and `takeCount` (the group's number of takes, 1 when in none), and `clonedVoice` (`{voiceName, provider, model}` when the clip was made with a cloned voice, null when not)), the queued and running jobs (`jobs`), which AI providers have an API key (`providerKeys`: provider name → true or false, never a key; in local mode the keys the user added in Flimmer's settings, for every provider a key can be added for there: `openrouter`, `fal`, `openai`, `elevenlabs`, `anthropic`, `xai`, `google_ai`, `berget`, `grunden` and `hedra`; against a server the keys of the open project's workspace for the same providers but `elevenlabs` (offered only in local mode), where the server may have others of its own; null when not known; read-only: only the user can add or remove a key), and the frontmost project's unreturned edits (`unreturnedEdits`: `count` and `items`, the pictures and audio clips the user saved in Glimmer, Jämmer or Photoshop without the save coming back to Flimmer, for example because Flimmer was closed; each has the `app`, the `kind` (`image` with its canvas `nodeId`, or `audio` with its `clipId`), the original's `name`, when the file was last changed and whether what it belongs to is still in the project; null without an open project; read-only: only the user can fetch one in or throw it away, in Arkiv › Redigeringar som inte kom tillbaka…). `opening` is the project being opened (`projects.open`, or the user) while its window waits for the last canvas save of a window of the same project that was closed, before it reads the canvas: `{"projectId", "waitingFor": "previous_save", "since"}`; null otherwise. `closedProject` is the project that was closed because the user lost access to it, while its notice is there: `{"projectId", "name", "reason", "unsaved", "keptOnThisMac", "exportOffered"}` (the same as `closed` in a 409 `noProject`); null otherwise. `scriptJournal` is screenplay text of the frontmost project that has not been stored on the server and is kept on this Mac: `{"waiting": [{"scriptId", "name", "state", "blocks", "since"}], "otherProjects"}` (`state` sending, offline, waitingForChoice, scriptGone, readOnly or signedOut; `otherProjects` how many other projects have text waiting); null without a project; read-only: only the user chooses what happens to text that collides. `capabilities.mediaUrl` is true when answers carry `mediaPath` and `mediaUrl` beside a media `url` and `media.get` exists; a caller that does not find it uses `url` as before. The answer never waits for Flimmer's window, a sibling or a file: `fresh` is false when the window was busy and the status is the last one Flimmer had, made at `statusAt`; `siblings.glimmer` and `siblings.jammer` say whether the sibling answered at the last check (`reachable`, null before the first), on which `port`, and when (`checkedAt`), checked in the background at most every 10 seconds with a short timeout, and once more with 3 seconds when the sibling took the connection without answering in time (a busy sibling), never again when nothing listens; `links` is Flimmer's journal of working copies being edited in another app (`entries`, `broken`: records that cannot be read, `live`: watched by a link now, `readAt`), read in the background.

Tier: core. Requires nothing. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/status'
```

Response:

```json
{
  "agentServer" : {
    "port" : 9002,
    "url" : "http://127.0.0.1:9002"
  },
  "app" : {
    "build" : "1",
    "bundleID" : "com.brattoo.flimmer",
    "name" : "Flimmer",
    "pid" : 4711,
    "port" : 9002,
    "version" : "0.1.0"
  },
  "capabilities" : {
    "mediaUrl" : true
  },
  "closedProject" : null,
  "fresh" : true,
  "jobs" : [

  ],
  "links" : {
    "broken" : 0,
    "entries" : 1,
    "live" : 0,
    "readAt" : "2026-11-19T12:05:10Z"
  },
  "mode" : "server",
  "opening" : null,
  "project" : {
    "frameRate" : {
      "den" : 1,
      "label" : "24",
      "num" : 24
    },
    "frontmost" : true,
    "id" : "6f1c…",
    "mode" : "timeline",
    "name" : "QA rook test",
    "resolution" : {
      "height" : 1080,
      "width" : 1920
    }
  },
  "providerKeys" : {
    "anthropic" : false,
    "berget" : false,
    "fal" : true,
    "google_ai" : false,
    "grunden" : false,
    "hedra" : false,
    "openai" : false,
    "openrouter" : true,
    "xai" : false
  },
  "scriptJournal" : {
    "otherProjects" : 0,
    "waiting" : [

    ]
  },
  "selection" : {
    "audioClip" : {
      "clonedVoice" : null,
      "id" : "5c1e…",
      "linkedShotId" : null,
      "name" : "Repliken.wav",
      "takeActive" : false,
      "takeCount" : 1,
      "takeGroupId" : null,
      "timelineOffset" : 2.5,
      "trackId" : "9a4c…"
    },
    "nodeIds" : [

    ],
    "sceneId" : "c03e…"
  },
  "serverURL" : "http://localhost:3001",
  "siblings" : {
    "glimmer" : {
      "checkedAt" : null,
      "port" : null,
      "reachable" : null
    },
    "jammer" : {
      "checkedAt" : "2026-11-19T12:05:10Z",
      "port" : 9003,
      "reachable" : true
    }
  },
  "signedIn" : true,
  "statusAt" : "2026-11-19T12:05:11Z",
  "unreturnedEdits" : {
    "count" : 1,
    "items" : [
      {
        "app" : "glimmer",
        "changedAt" : "2026-11-14T20:14:00Z",
        "clipId" : null,
        "kind" : "image",
        "name" : "Hamnen",
        "nodeId" : "3b2a…",
        "targetExists" : true
      }
    ]
  },
  "user" : {
    "name" : "Anna Berg"
  },
  "workspace" : {
    "id" : "0b7e…",
    "name" : "Studio Nord"
  }
}
```

### `operations.list`: `GET /api/v1/operations`

Every operation of this API: its name, description, parameters as a JSON Schema, flags and how to call it (the machine-readable form of this guide, in the shape Glimmer and Jämmer use too).

Tier: advanced. Requires nothing. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/operations'
```

Response:

```json
{
  "operations" : [
    {
      "batchable" : true,
      "call" : {
        "method" : "PATCH",
        "path" : "/api/v1/canvas/nodes/{id}"
      },
      "description" : "Changes a node's text …",
      "name" : "canvas.updateNode",
      "paid" : false,
      "params" : {
        "additionalProperties" : false,
        "properties" : {
          "id" : {
            "description" : "Node id from GET /api/v1/canvas.",
            "minLength" : 1,
            "type" : "string",
            "x-in" : "path"
          },
          "text" : {
            "description" : "New text.",
            "type" : "string"
          }
        },
        "required" : [
          "id"
        ],
        "type" : "object"
      },
      "requires" : "openProject",
      "startsJob" : false,
      "tier" : "core",
      "undoable" : true
    }
  ]
}
```

### `requirements.list`: `GET /api/v1/requirements`

What Flimmer may need installed: every third-party model, library and tool a feature needs that does not come with Flimmer.app, in the shape Glimmer and Jämmer share (`items`: `id`, `name`, `kind`, `neededBy`, `required`, `installed` and `installedVersion`, null when Flimmer cannot tell, `sizeBytes`, `license`, `source`, `install`, and Flimmer's `where`, `remove`, `install.check`, `modes`, `on` and `debugOnly`), and `localMode`: working on this Mac needs nothing installed. A release lists only what it can use. Only reads: nothing is ever downloaded or installed through this API (see "What Flimmer may need installed").

Tier: advanced. Requires nothing. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/requirements'
```

Response:

```json
{
  "build" : "release",
  "items" : [
    {
      "debugOnly" : false,
      "id" : "ffmpeg",
      "install" : {
        "check" : "ffmpeg -hide_banner -version | head -1   # → ffmpeg version 8.x; …",
        "how" : "by_user",
        "steps" : [
          "Ubuntu 26.04: sudo apt install ffmpeg   # sudo: installs a system package",
          "…"
        ]
      },
      "installed" : null,
      "installedVersion" : null,
      "kind" : "tool",
      "license" : {
        "note" : "…",
        "spdx" : "LGPL-2.1-or-later",
        "url" : "https://ffmpeg.org/legal.html"
      },
      "modes" : [
        "server"
      ],
      "name" : "ffmpeg and ffprobe (server mode)",
      "neededBy" : [
        "render.timeline",
        "audio.convert",
        "lipsync",
        "thumbnails.video",
        "upload.probe"
      ],
      "on" : "server",
      "required" : true,
      "sizeBytes" : null,
      "source" : {
        "minVersion" : "8.0",
        "publisher" : "FFmpeg project (or the packager: Homebrew, the distribution)",
        "sha256" : null,
        "sha256Note" : "not published by the source: …",
        "url" : "https://ffmpeg.org/download.html"
      }
    },
    {
      "id" : "photoshop",
      "installed" : false,
      "installedVersion" : null,
      "modes" : [
        "local",
        "server"
      ],
      "on" : "mac",
      "…" : "…"
    }
  ],
  "localMode" : {
    "needsNothingInstalled" : true,
    "…" : "…"
  },
  "readOn" : "2026-11-19"
}
```

### `projects.list`: `GET /api/v1/projects`

The projects of the workspace the user has open in Flimmer. The one in the frontmost project window has `"frontmost": true` (Flimmer's counterpart of a sibling's frontmost document). Each has its format: `frameRate` (an exact rational with its name) and `resolution` (read-only).

Tier: core. Requires a signed-in user. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/projects'
```

Response:

```json
{
  "projects" : [
    {
      "description" : null,
      "frameRate" : {
        "den" : 1001,
        "label" : "23.976",
        "num" : 24000
      },
      "frontmost" : true,
      "id" : "6f1c…",
      "isOpen" : true,
      "name" : "QA rook test",
      "resolution" : {
        "height" : 1080,
        "width" : 1920
      },
      "role" : "owner",
      "updatedAt" : "2026-11-15T09:12:00Z"
    }
  ],
  "workspace" : {
    "id" : "0b7e…",
    "name" : "Studio Nord"
  }
}
```

Errors: 409 `not_available` when nobody is signed in.

### `projects.open`: `POST /api/v1/projects/{id}/open`

Opens a project in the Flimmer window, as clicking it in the sidebar would. Waits until it has loaded everything its window loads: the project, its scenes and the shots of each, the prompt bar's models, which files are missing and the canvas changes kept on this Mac, sent; the next step sees all of it. When a window of the same project was closed with its last canvas save still on its way, the window first waits for that save (taken or refused), so that it never shows a canvas older than the server's; that time is not counted in the usual 20 seconds, and `status.get`'s `opening` says so meanwhile. The answer has the project's format (`frameRate`, `resolution`) like `status.get`.

Tier: core. Requires a signed-in user. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Project id from GET /api/v1/projects. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/projects/6f1c…/open'
```

Response:

```json
{
  "canEdit" : true,
  "project" : {
    "frameRate" : {
      "den" : 1,
      "label" : "25",
      "num" : 25
    },
    "frontmost" : true,
    "id" : "6f1c…",
    "mode" : "canvas",
    "name" : "QA rook test",
    "resolution" : {
      "height" : 2160,
      "width" : 3840
    }
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: the account can reach no project with that id. 409 `not_available`, reason `other_workspace`: the project is in another workspace than the one Flimmer's window shows; `workspace` (`{"id", "name"}`, beside `error`) says which. Flimmer does not switch workspace for an agent: ask the user to. 409 `not_available` (reason `projects_loading`): Flimmer has not read the project list yet (the first seconds after launch, or just after a switch between a server and Work on This Mac). Wait a second and send it again. 409 `not_available` (reason `switching_mode`): Flimmer is switching to Work on This Mac and the helper there has not signed the user in yet. Nothing is opened; ask again in a moment. 409 `not_available` (reason `project_on_server` or `project_on_this_mac`): the project was listed on the other side before a switch of mode. Nothing is opened; ask the user, whose project list offers to switch back when that can work. 409 `not_available` (reason `not_ready`): the project opened, but its window had not finished loading within 20 seconds; `notReady` (beside `error`) names what was still loading (`structure`, `catalog`, `missingMedia`, `journalReplay`, …). Nothing was read or changed: ask again in a moment. Every operation on the open project waits the same way and can answer the same. 409 `not_available` (reason `previous_save`): the window has waited 60 seconds for the last canvas save of a window of this project that was closed, and the server has not answered it yet. Ask again in a moment, or ask the user: the window shows "Väntar på att förra sparningen blir klar…" with Stopp, which opens the project at once.

### `project.exportPackage`: `POST /api/v1/projects/{id}/package`

Exports a project as a project package (`.flimmerproject`: one zip with the project, its stories, scenes, shots, clips, takes, canvas, screenplays, timeline, its library (characters, locations and props, with their looks, reference pictures and names in the screenplay) and media) to a file, for another Flimmer to import. Never in it: members or any other person, comments, chat, share links, keys, the trash, the generation history. The user's owners and editors export; a reader cannot. `path` must be in a folder the user approved for agents in Flimmer (Settings › Agents › Folders for Project Packages); anything else is refused before anything runs. A file already there is replaced only with `"overwrite": true`. The project's canvas is saved first: every open window of it sends its changes at once and a closed window's last save is waited for, so the package has the latest change. Starts a job (202): follow it with `jobs.get`; once `done`, `result` has `path` and `size`. `jobs.cancel` stops it; the file is then not written.

Tier: advanced. Requires a signed-in user. Paid: no. Undoable with ⌘Z: no. Starts a job: answers **202** with `{"job": …}`; poll `GET /api/v1/jobs/{id}`.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Project id from GET /api/v1/projects (a project of the open workspace). |
| `path` | body | string | yes | Absolute path of the file to write, ending in `.flimmerproject`, in a folder the user approved for agents. |
| `overwrite` | body | boolean | no | Replace a file that is already at `path`. Default false: an existing file is never written over. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"path":"/Users/anna/Movies/Packages/QA rook test.flimmerproject"}' 'http://127.0.0.1:9002/api/v1/projects/6f1c…/package'
```

Response (202):

```json
{
  "job" : {
    "id" : "job-41a0…",
    "kind" : "projectExport",
    "progress" : 0,
    "status" : "running"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 400 `bad_request`: `path` is not absolute or does not end in `.flimmerproject`. 422 `unprocessable`, reason `folder_not_allowed`: `path` is not in a folder the user approved (symbolic links are followed; a `.` or `..` part is refused), or the file is a symbolic link. 422 `unprocessable`, reason `file_exists`: a file is already at `path` and `overwrite` is not true. 422 `unprocessable`, reason `no_such_folder`: the folder `path` is in does not exist. 404 `not_found`: no project with that id in the open workspace. 409 `not_available`, reason `read_only`: the user only reads this project; owners and editors export. A job that fails has `error.code` `unprocessable` with the server's code in `error.message` (`not_enough_space` when the disk has too little room). A job that fails with `error.code` `not_available` and `(canvas_refused)` at the end of `error.message`: the server refused a canvas change of the project (the node named points at a file the user cannot reach); it is kept on this Mac, not on the server, so nothing was exported. `(canvas_not_saved)`: the canvas changes could not be sent; try again when the server answers.

### `project.importPackage`: `POST /api/v1/projects/import-package`

Imports a project package (`.flimmerproject`) as a NEW project in the workspace open in Flimmer's window, with new ids: nothing is written over, and the importer owns the new project. The package is checked before the job starts (a file that is not a package, or one written by a newer Flimmer, is 400 and nothing runs). `path` must be in a folder the user approved for agents in Flimmer (Settings › Agents › Folders for Project Packages). Starts a job (202): follow it with `jobs.get`; once `done`, `result` has the new `projectId`, its `name`, `ignoredFields` (fields a newer Flimmer wrote that this one left out) and `listed`: the job is done only after the project list has been read again, and `listed` true means `projects.list` has the project and `projects.open` opens it at once (false: the list could not be read again; the project was made, and the user's list shows it once it is read). `jobs.cancel` stops it; a canceled or failed import leaves no project and no file.

Tier: advanced. Requires a signed-in user. Paid: no. Undoable with ⌘Z: no. Starts a job: answers **202** with `{"job": …}`; poll `GET /api/v1/jobs/{id}`.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `path` | body | string | yes | Absolute path of the `.flimmerproject` file, in a folder the user approved for agents. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"path":"/Users/anna/Movies/Packages/QA rook test.flimmerproject"}' 'http://127.0.0.1:9002/api/v1/projects/import-package'
```

Response (202):

```json
{
  "job" : {
    "id" : "job-7d21…",
    "kind" : "projectImport",
    "progress" : 0,
    "status" : "running"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 400 `bad_request`: `path` is not absolute or does not end in `.flimmerproject`, or the file is not a Flimmer project package, or it was written by a newer Flimmer (reason `newer_format`). 422 `unprocessable`, reason `folder_not_allowed`: `path` is not in a folder the user approved (symbolic links are followed; a `.` or `..` part is refused), or the file is a symbolic link. 404 `not_found`: no file at `path`. 409 `not_available`: no workspace is open in Flimmer's window, or the user only reads it (reason `read_only`). A job that fails has `error.code` `bad_request` (the server refused the package: its reason in `error.message`) or `unprocessable` (`not_enough_space`, a media file that is not what the manifest says).

### `mode.set`: `POST /api/v1/mode`

Switches the open project's view (the mode switcher in the toolbar, ⌘1–⌘6).

Tier: core. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `mode` | body | canvas | storyboard | shotList | timeline | screenplay | production | yes | The view to show. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"mode":"storyboard"}' 'http://127.0.0.1:9002/api/v1/mode'
```

Response:

```json
{
  "mode" : "storyboard"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter.

### `timeline.seek`: `POST /api/v1/timeline/seek`

Moves the timeline's playhead, as a click on the ruler does: give exactly one of `seconds`, `timecode` (`HH:MM:SS:FF`, non-drop, in the project's frame rate; the window's `M:SS:FF` is taken too) or `frame` (the frame index from 0). The playhead goes to the nearest whole frame, within the timeline's start and end; the view does not change (`mode.set` shows the timeline), and with `reveal` (default true) the timeline scrolls to the playhead when it is shown. It never starts playback, and while the timeline plays it is refused (409 `not_available`, reason `playing`): Flimmer never moves the playhead for an agent during a performance. The answer is where the playhead is now, with the shot and the scene under it. View state only: no undo step.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `seconds` | body | number | no | Where to put the playhead, in seconds from the start. |
| `timecode` | body | string | no | Where to put the playhead, as HH:MM:SS:FF in the project's frame rate. |
| `frame` | body | integer 0–10000000 | no | Where to put the playhead, as a frame index from 0. |
| `reveal` | body | boolean | no | Scroll the timeline to the playhead when it is shown (default true). |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"timecode":"00:00:12:12"}' 'http://127.0.0.1:9002/api/v1/timeline/seek'
```

Response:

```json
{
  "frame" : 300,
  "playhead" : 12.5,
  "playing" : false,
  "sceneId" : "c03e…",
  "shotId" : "a91d…",
  "timecode" : "00:00:12:12"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 400 `bad_request`: none or more than one of seconds, timecode and frame, or a timecode that is not one at the project's frame rate. 409 `not_available`, reason `playing`: the timeline is playing; nothing was moved.

### `canvas.get`: `GET /api/v1/canvas`

The nodes on the canvas the user is looking at (the root canvas or the sub-canvas they entered). A node that has a file (a picture, a film, a sound, a 3D model) also carries where it is and whether the server still has it: `url` (as stored), `mediaPath` and `mediaUrl` (fetch the bytes from `mediaUrl`, see `media.get`; both null when the address is not one of the server's own files), `fileMissing` (true or false) and, when it is missing, `state` (`thumbnailOnly` or `gone`, see `media.missing`). A missing file's `mediaUrl` answers 404. A node without a file (a note, a text, a frame) carries none of the five.

Tier: core. Requires an open project. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/canvas'
```

Response:

```json
{
  "canvasId" : null,
  "nodes" : [
    {
      "height" : 150,
      "id" : "3b2a…",
      "text" : "Wide shot at dawn",
      "type" : "sticky_note",
      "width" : 200,
      "x" : 120,
      "y" : 80
    },
    {
      "fileMissing" : false,
      "height" : 360,
      "id" : "upload-4f0c…",
      "mediaPath" : "/uploads/user/4f0c….png",
      "mediaUrl" : "http://127.0.0.1:9002/api/v1/media?path=%2Fuploads%2Fuser%2F4f0c%E2%80%A6.png",
      "text" : null,
      "type" : "image",
      "url" : "/uploads/user/4f0c….png",
      "width" : 640,
      "x" : 400,
      "y" : 80
    },
    {
      "fileMissing" : true,
      "height" : 360,
      "id" : "gen-77aa…",
      "mediaPath" : "/uploads/generated/77aa….mp4",
      "mediaUrl" : "http://127.0.0.1:9002/api/v1/media?path=%2Fuploads%2Fgenerated%2F77aa%E2%80%A6.mp4",
      "state" : "gone",
      "text" : null,
      "type" : "video",
      "url" : "/uploads/generated/77aa….mp4",
      "width" : 640,
      "x" : 1080,
      "y" : 80
    }
  ]
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open.

### `canvas.addNote`: `POST /api/v1/canvas/notes`

Adds a yellow sticky note to the canvas. Without `x` and `y` it gets the free spot nearest the middle of the user's view, so it covers no node that is already there; with either, it is put exactly there. The user can undo it with ⌘Z.

Tier: core. Requires an open project. Paid: no. Undoable with ⌘Z: yes.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `text` | body | string | yes | The note's text. |
| `x` | body | number | no | Top-left x in canvas points. Default: the middle of the user's view. |
| `y` | body | number | no | Top-left y in canvas points. Default: the middle of the user's view. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"text":"Wide shot at dawn","x":120,"y":80}' 'http://127.0.0.1:9002/api/v1/canvas/notes'
```

Response:

```json
{
  "node" : {
    "height" : 150,
    "id" : "3b2a…",
    "text" : "Wide shot at dawn",
    "type" : "sticky_note",
    "width" : 200,
    "x" : 120,
    "y" : 80
  },
  "undo" : {
    "method" : "DELETE",
    "path" : "/api/v1/canvas/nodes/3b2a…"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 409 `not_available`: the project is read-only for this user, or offline.

### `canvas.updateNode`: `PATCH /api/v1/canvas/nodes/{id}`

Changes a node's text (notes and text labels; the label of frames and portals) or position. Undoable with ⌘Z.

Tier: core. Requires an open project. Paid: no. Undoable with ⌘Z: yes.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Node id from GET /api/v1/canvas. |
| `text` | body | string | no | New text. |
| `x` | body | number | no | New top-left x. |
| `y` | body | number | no | New top-left y. |

```sh
curl -s -X PATCH -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"text":"Wide shot at dusk"}' 'http://127.0.0.1:9002/api/v1/canvas/nodes/3b2a…'
```

Response:

```json
{
  "node" : {
    "height" : 150,
    "id" : "3b2a…",
    "text" : "Wide shot at dusk",
    "type" : "sticky_note",
    "width" : 200,
    "x" : 120,
    "y" : 80
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no node with that id. 409 `not_available`: the project is read-only. 422 `unprocessable`: reason `nothing_to_change` (none of text, x, y given), `node_locked` (the user has to unlock it), or `no_text` (text for a node without text, such as an image).

### `canvas.deleteNode`: `DELETE /api/v1/canvas/nodes/{id}`

Removes a node from the canvas. The user can bring it back with ⌘Z.

Tier: core. Requires an open project. Paid: no. Undoable with ⌘Z: yes.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Node id from GET /api/v1/canvas. |

```sh
curl -s -X DELETE -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/canvas/nodes/3b2a…'
```

Response:

```json
{
  "deleted" : "3b2a…"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no node with that id. 409 `not_available`: the project is read-only. 422 `unprocessable`: reason `node_locked` (the user has to unlock it first).

### `shots.list`: `GET /api/v1/shots`

Every shot of the open project, scene by scene, in story order. A shot whose shown take is a file the server no longer has carries `fileMissing: true` and `state` (`thumbnailOnly` or `gone`, see `media.missing`); other shots carry neither. `films`: for each of the shot's clips whose shown take is a film, `clipId` (null for a shot of one clip) and the film's `assetId`, which `assets.getTranscript` and `assets.setTranscript` take.

Tier: core. Requires an open project. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/shots'
```

Response:

```json
{
  "shots" : [
    {
      "assigneeId" : null,
      "description" : "Anna steps onto the pier",
      "dueDate" : "2026-12-01",
      "duration" : 4,
      "films" : [
        {
          "assetId" : "5c0d…",
          "clipId" : null
        }
      ],
      "id" : "a91d…",
      "name" : "1A",
      "priority" : 2,
      "sceneId" : "c03e…",
      "sceneName" : "Harbour, dawn",
      "shotType" : "wide",
      "status" : "in_progress"
    }
  ]
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open.

### `shots.update`: `PATCH /api/v1/shots/{id}`

Changes fields of a shot, as editing it in the shot list does. Not undoable with ⌘Z, so tell the user what you changed. A new `duration` moves the shots after it in time, and the audio linked to them: a linked clip that would then overlap another clip in its track goes to the first track with room, or a new track. The response's `linkedAudio` (only when `duration` was given) says which clips changed track (`retracked`) and which tracks were made (`createdTracks`). A length that would move linked audio in a locked track is refused and nothing changes.

Tier: core. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Shot id from GET /api/v1/shots. |
| `name` | body | string | no | Shot name. |
| `duration` | body | number | no | Length in seconds (greater than 0). The shots after it move; see `linkedAudio` in the response. |
| `description` | body | string | no | What happens in the shot. |
| `status` | body | none | in_progress | needs_review | approved | done | no | Workflow status. |
| `priority` | body | integer 0–3 | no | 0 none, 1 low, 2 medium, 3 high. |
| `dueDate` | body | "YYYY-MM-DD" | null | no | Due day, or null to clear it. |
| `assigneeId` | body | string | null | no | A project member's user id, or null for nobody. |

```sh
curl -s -X PATCH -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"status":"needs_review","duration":5}' 'http://127.0.0.1:9002/api/v1/shots/a91d…'
```

Response:

```json
{
  "linkedAudio" : {
    "createdTracks" : [

    ],
    "retracked" : [
      {
        "clipId" : "5c1e…",
        "fromTrackId" : "5d0b…",
        "toTrackId" : "9a4c…"
      }
    ]
  },
  "shot" : {
    "assigneeId" : null,
    "description" : "Anna steps onto the pier",
    "dueDate" : null,
    "duration" : 5,
    "id" : "a91d…",
    "name" : "1A",
    "priority" : 2,
    "sceneId" : "c03e…",
    "sceneName" : "Harbour, dawn",
    "shotType" : "wide",
    "status" : "needs_review"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no shot with that id in the open project. 422 `unprocessable`: reason `nothing_to_change` (no field given) or `track_locked` (the new `duration` would move audio linked to a later shot that is in a locked track: the user has to unlock it first; nothing changed). 400 `bad_request`: the server refused the value.

### `shots.move`: `POST /api/v1/shots/{id}/move`

Moves a shot to another place in its scene, or into another scene of the same project, also an empty one (the timeline follows). Audio linked to the shot moves with it; a linked clip that would then overlap another clip in its track goes to the first track with room, or a new track (`linkedAudio` says which). The user can undo it in the timeline only when they made it there, so tell them what you moved.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Shot id from GET /api/v1/shots. |
| `sceneId` | body | string | no | The scene to move it to (a sceneId from GET /api/v1/shots or GET /api/v1/scenes; a scene without shots is fine). Default: its own scene. |
| `position` | body | integer 0–9999 | no | 0-based place among that scene's shots. Default: last. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"sceneId":"c03e…","position":0}' 'http://127.0.0.1:9002/api/v1/shots/a91d…/move'
```

Response:

```json
{
  "linkedAudio" : {
    "createdTracks" : [

    ],
    "retracked" : [
      {
        "clipId" : "5c1e…",
        "fromTrackId" : "5d0b…",
        "toTrackId" : "9a4c…"
      }
    ]
  },
  "shot" : {
    "assigneeId" : null,
    "description" : "Anna steps onto the pier",
    "dueDate" : null,
    "duration" : 4,
    "id" : "a91d…",
    "name" : "1A",
    "priority" : 0,
    "sceneId" : "c03e…",
    "sceneName" : "Harbour, dawn",
    "shotType" : "wide",
    "status" : "none"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no shot or scene with that id in the open project. 409 `not_available`: the project is read-only. 422 `unprocessable`: reason `nothing_to_change` (it is already there) or `track_locked` (audio linked to the shot is in a locked track: the user has to unlock it first; nothing moved).

### `shots.delete`: `DELETE /api/v1/shots/{id}`

Deletes a shot from the open project. It is kept on the server: `shots.restore` brings it back in its place, with the audio that followed it linked again. Audio linked to it stays where it is on the timeline, unlinked.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Shot id from GET /api/v1/shots. |

```sh
curl -s -X DELETE -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/shots/a91d…'
```

Response:

```json
{
  "deleted" : "a91d…",
  "restore" : {
    "method" : "POST",
    "path" : "/api/v1/shots/a91d…/restore"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no shot with that id in the open project. 409 `not_available`: the project is read-only.

### `shots.restore`: `POST /api/v1/shots/{id}/restore`

Brings back a shot deleted with `shots.delete` (or in Flimmer), in its place, with its audio linked to it again. Only a shot that was deleted on its own: one that went to the trash with its scene or story comes back with `scenes.restore` or `stories.restore`. In Flimmer the user can undo it with ⌘Z (the shot goes back to the trash).

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: yes.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | The deleted shot's id (from GET /api/v1/trash, or the id `shots.delete` was given). |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/shots/a91d…/restore'
```

Response:

```json
{
  "shot" : {
    "assigneeId" : null,
    "description" : "Anna steps onto the pier",
    "dueDate" : null,
    "duration" : 4,
    "id" : "a91d…",
    "name" : "1A",
    "priority" : 0,
    "sceneId" : "c03e…",
    "sceneName" : "Harbour, dawn",
    "shotType" : "wide",
    "status" : "none"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no deleted shot with that id. 409 `not_available`: the shot's scene is in the trash (restore the scene, or its story, and the shot comes back with it; nothing was restored), or the project is read-only.

### `trash.list`: `GET /api/v1/trash`

What the open project has in its trash and can restore: the stories, and the scenes and shots that were deleted on their own (a scene or shot that went with its story or scene is not listed: it comes back with it). Newest first. `storyInTrash` / `sceneInTrash` say that the outer one must be restored first. Nothing in the trash is removed automatically; there is no operation that deletes a story or a scene (the user does that in Flimmer). `projects`: the whole projects in the trash of the open project's workspace that the user may see (their own; every one for a workspace administrator), with who put each there, when, and what it holds. They are listed only: no operation puts a project in the trash or takes one out, a person does that in Flimmer. A project in the trash cannot be opened, and its share links were revoked for good when it went there.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/trash'
```

Response:

```json
{
  "projects" : [
    {
      "contents" : {
        "assets" : 214,
        "members" : 3,
        "scenes" : 12,
        "shareLinks" : 0,
        "shots" : 41,
        "stories" : 3
      },
      "deletedAt" : "2026-11-16T21:04:00.000Z",
      "deletedByName" : "Anna Berg",
      "id" : "4c1d…",
      "name" : "Old pilot"
    }
  ],
  "scenes" : [
    {
      "deletedAt" : "2026-11-16T08:00:00.000Z",
      "id" : "d17a…",
      "name" : "Kitchen, night",
      "shotCount" : 2,
      "storyId" : "7e21…",
      "storyInTrash" : false,
      "storyName" : "Episode 1"
    }
  ],
  "shots" : [
    {
      "deletedAt" : "2026-11-14T08:00:00.000Z",
      "id" : "a91d…",
      "name" : "1A",
      "sceneId" : "c03e…",
      "sceneInTrash" : false,
      "sceneName" : "Harbour, dawn"
    }
  ],
  "stories" : [
    {
      "deletedAt" : "2026-11-16T09:00:00.000Z",
      "id" : "9b40…",
      "name" : "Episode 2",
      "sceneCount" : 1,
      "shotCount" : 4
    }
  ]
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open. 409 `not_available`: the server has no trash for stories and scenes (it is older than this version of Flimmer).

### `stories.restore`: `POST /api/v1/stories/{id}/restore`

Takes a story out of the open project's trash and puts it back in its place, with the scenes and shots that went to the trash with it. In Flimmer the user can undo it with ⌘Z (the story goes back to the trash).

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: yes.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | The trashed story's id from GET /api/v1/trash. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/stories/9b40…/restore'
```

Response:

```json
{
  "kind" : "story",
  "restored" : "9b40…"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no story with that id in the trash of the open project. 409 `not_available`: the project is read-only, or the server has no trash for stories and scenes.

### `scenes.restore`: `POST /api/v1/scenes/{id}/restore`

Takes a scene out of the open project's trash and puts it back in its place in its story, with the shots that went to the trash with it. Only a scene that was deleted on its own: one that went with its story comes back with `stories.restore`. In Flimmer the user can undo it with ⌘Z (the scene goes back to the trash).

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: yes.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | The trashed scene's id from GET /api/v1/trash. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/scenes/d17a…/restore'
```

Response:

```json
{
  "kind" : "scene",
  "restored" : "d17a…"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no scene with that id in the trash of the open project. 409 `not_available`: the scene's story is in the trash (`storyInTrash` in the listing: restore the story first; nothing was restored), the project is read-only, or the server has no trash for stories and scenes.

### `scenes.list`: `GET /api/v1/scenes`

The scenes of the open project, story by story, in order (with how many shots each has).

Tier: core. Requires an open project. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/scenes'
```

Response:

```json
{
  "stories" : [
    {
      "id" : "7e21…",
      "name" : "Episode 1",
      "scenes" : [
        {
          "id" : "c03e…",
          "name" : "Harbour, dawn",
          "shotCount" : 3
        },
        {
          "id" : "d17a…",
          "name" : "Kitchen, night",
          "shotCount" : 2
        }
      ]
    }
  ]
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open.

### `scenes.reorder`: `POST /api/v1/stories/{id}/scene-order`

Puts a story's scenes in a new order (and with them their shots on the timeline). Audio linked to the shots of the scenes that move follows them, as in `shots.move`.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Story id from GET /api/v1/scenes. |
| `sceneIds` | body | array of strings | yes | Every scene id of that story, each once, in the new order. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"sceneIds":["d17a…","c03e…"]}' 'http://127.0.0.1:9002/api/v1/stories/7e21…/scene-order'
```

Response:

```json
{
  "linkedAudio" : {
    "createdTracks" : [

    ],
    "retracked" : [

    ]
  },
  "sceneIds" : [
    "d17a…",
    "c03e…"
  ],
  "storyId" : "7e21…"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no story with that id in the open project. 400 `bad_request`: `sceneIds` is not exactly the story's scenes. 409 `not_available`: the project is read-only. 422 `unprocessable`: reason `nothing_to_change` (already in that order) or `track_locked` (audio linked to a shot of a moving scene is in a locked track: the user has to unlock it first; nothing moved).

### `tracks.list`: `GET /api/v1/timeline/tracks`

The open project's timeline tracks in order, with their shared settings (mute, lock, volume, which apply to the render) and how many audio clips each has. `soloed` is this user's local preview solo: it never reaches the render or other users. A project without audio has no tracks (an empty list) until its first clip or `tracks.add`.

Tier: core. Requires an open project. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/timeline/tracks'
```

Response:

```json
{
  "tracks" : [
    {
      "clipCount" : 2,
      "id" : "5d0b…",
      "locked" : false,
      "muted" : false,
      "name" : "Dialog",
      "position" : 0,
      "soloed" : false,
      "volume" : 1
    },
    {
      "clipCount" : 1,
      "id" : "9a4c…",
      "locked" : true,
      "muted" : false,
      "name" : "Musik",
      "position" : 1,
      "soloed" : false,
      "volume" : 0.6
    }
  ]
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open.

### `tracks.add`: `POST /api/v1/timeline/tracks`

Adds a track at the end of the timeline.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `name` | body | string | no | Its name. Default: the name Flimmer gives a new track, with the first free number, in the language the user runs Flimmer in. Give a name to decide it. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"name":"Effekter"}' 'http://127.0.0.1:9002/api/v1/timeline/tracks'
```

Response:

```json
{
  "track" : {
    "clipCount" : 0,
    "id" : "e2f8…",
    "locked" : false,
    "muted" : false,
    "name" : "Effekter",
    "position" : 2,
    "soloed" : false,
    "volume" : 1
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 409 `not_available`: the project is read-only.

### `tracks.update`: `PATCH /api/v1/timeline/tracks/{id}`

Changes a track for everyone: its name, its place (the others are renumbered), mute, lock or volume. Mute and volume apply to the render. Solo is local to the user and cannot be set here.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Track id from GET /api/v1/timeline/tracks. |
| `name` | body | string | no | New name. |
| `position` | body | integer 0–999 | no | 0-based place among the tracks. |
| `muted` | body | boolean | no | Silence the track (in the preview for everyone, and in the render). |
| `locked` | body | boolean | no | Lock the track: its clips cannot be moved, trimmed or deleted. |
| `volume` | body | number | no | 0 to 1; multiplies the volume of every clip in the track. |

```sh
curl -s -X PATCH -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"muted":true,"volume":0.5}' 'http://127.0.0.1:9002/api/v1/timeline/tracks/9a4c…'
```

Response:

```json
{
  "track" : {
    "clipCount" : 1,
    "id" : "9a4c…",
    "locked" : false,
    "muted" : true,
    "name" : "Musik",
    "position" : 1,
    "soloed" : false,
    "volume" : 0.5
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no track with that id in the open project. 400 `bad_request`: a value out of range. 409 `not_available`: the project is read-only. 422 `unprocessable`: reason `nothing_to_change` (no field given).

### `tracks.delete`: `DELETE /api/v1/timeline/tracks/{id}`

Removes a track. Its clips are never deleted: a track with clips needs `moveClipsTo`, the track they move to.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Track id from GET /api/v1/timeline/tracks. |
| `moveClipsTo` | query | string | no | The track its clips move to (required when it has clips). |

```sh
curl -s -X DELETE -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/timeline/tracks/e2f8…?moveClipsTo=5d0b…'
```

Response:

```json
{
  "deleted" : "e2f8…",
  "movedClipsTo" : "5d0b…"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no such track (or `moveClipsTo` is not a track of the open project). 409 `not_available`: the project is read-only. 422 `unprocessable`: reason `track_has_clips` (give `moveClipsTo`) or `track_locked` (the track or the target is locked: the user has to unlock it first).

### `audio.move`: `PATCH /api/v1/audio/{id}`

Moves an audio clip of the timeline to another track and/or another time (seconds from the start; a clip linked to a shot is unlinked and stays at that time).

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Audio clip id (`selection.audioClip.id` in GET /api/v1/status). |
| `trackId` | body | string | no | Track id from GET /api/v1/timeline/tracks. |
| `timelineOffset` | body | number | no | Where it starts on the timeline, in seconds (0 or more). |

```sh
curl -s -X PATCH -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"trackId":"9a4c…","timelineOffset":12.5}' 'http://127.0.0.1:9002/api/v1/audio/5c1e…'
```

Response:

```json
{
  "audioClip" : {
    "id" : "5c1e…",
    "linkedShotId" : null,
    "name" : "Repliken.wav",
    "timelineOffset" : 12.5,
    "trackId" : "9a4c…"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no clip or track with that id in the open project. 409 `not_available`: the project is read-only. 422 `unprocessable`: reason `track_locked` (its track or the target track is locked), `overlaps` (it would overlap a clip in that track) or `nothing_to_change`.

### `share.list`: `GET /api/v1/share/links`

The open project's share links (the links a client reviews the storyboard through): for the project's owner every link, for an editor the ones they made. Each has an `id`, when it was made and by whom, when it runs out, whether it has a password, and whether the user may revoke it (`revocable`). The answer NEVER has the link itself or its token, under any parameter: a link is its token, and whoever holds it can open the project's share page. Flimmer no longer makes or shows links (the sheet that did was removed with the web client); the user can take every link of a workspace back at once in its settings (Inställningar för arbetsytan…, Dra tillbaka alla länkar…). There is no operation that creates a link.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/share/links'
```

Response:

```json
{
  "canSeeAll" : true,
  "links" : [
    {
      "createdAt" : "2026-11-16T19:17:02Z",
      "createdByName" : "Anna Berg",
      "expired" : false,
      "expiresAt" : "2026-11-23T19:17:02Z",
      "hasPassword" : true,
      "id" : "6ce110e9",
      "mine" : true,
      "revocable" : true
    }
  ]
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open. 409 `not_available`: the user may only view the project (only its owner and editors see its share links), or the server cannot list links (it is older than this version of Flimmer).

### `share.revoke`: `DELETE /api/v1/share/links/{id}`

Revokes ONE share link of the open project. THIS CANNOT BE UNDONE: the link stops working at once for everybody who has it, and a new link has a new address that must be sent to the client again. Ask the user first, every time. `confirm` must be the same `id` again; one link per call (there is no "all", and a batch may not contain it). Only the person who made the link and the project's owner may revoke it. Flimmer shows the user that a link was revoked and who asked ("Requested by …"), also for a caller that names no app.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | The link's `id` from GET /api/v1/share/links (the start of its token, never the token). |
| `confirm` | body | string | yes | The same `id` again: says that you mean to revoke this link, which cannot be undone. |

```sh
curl -s -X DELETE -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"confirm":"6ce110e9"}' 'http://127.0.0.1:9002/api/v1/share/links/6ce110e9'
```

Response:

```json
{
  "revoked" : {
    "createdAt" : "2026-11-16T19:17:02Z",
    "createdByName" : "Anna Berg",
    "hasPassword" : true,
    "id" : "6ce110e9"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 400 `bad_request`: `confirm` is missing or is not the same as `id`. Nothing was revoked. 404 `not_found`: no link with that id among the open project's links that the user can see. 409 `not_available`: the user may not revoke it (another editor's link and not the project's owner, or a viewer). Nothing was revoked.

### `assets.delete`: `DELETE /api/v1/assets/{id}`

Puts an asset (an uploaded or generated image or video of the workspace) in the server's trash: it disappears from Flimmer's lists, search and version histories, but its file stays and `assets.restore` brings it back. Nothing is ever removed for good by this; the server's owner empties the trash. Refused while anything uses the asset (a canvas node, a take, a shot reference, the project picture, the library, a mood board, another image's version history…): remove those uses first. The asset id is a canvas node's `data.assetId` (GET /api/v1/canvas). Free.

Tier: advanced. Requires a signed-in user. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | The asset id. |

```sh
curl -s -X DELETE -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/assets/3f9c…'
```

Response:

```json
{
  "deleted" : "3f9c…",
  "restore" : {
    "method" : "POST",
    "path" : "/api/v1/assets/3f9c…/restore"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no asset with that id outside the trash. 422 `unprocessable`: reason `asset_in_use`; `usedBy` lists what uses it (`kind`: canvasNode, take, shotReference, projectImage, shot, character, location, prop, entityState, moodBoard, sceneCostume, scoutReport, radioPlay, animatic or assetVersion, with its `id`). Nothing changed. 409 `not_available`: the user may only view the workspace, or the server has no asset trash (it is older than this version of Flimmer).

### `assets.restore`: `POST /api/v1/assets/{id}/restore`

Takes an asset out of the server's trash (put there with `assets.delete`, or in Flimmer), so it shows again everywhere. It does not put it back where it was used: add it again if needed. Like `assets.delete`, it answers after the open project's missing files have been read again, so `shots.list` and `canvas.get` say `fileMissing` as it is now.

Tier: advanced. Requires a signed-in user. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | The trashed asset's id. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/assets/3f9c…/restore'
```

Response:

```json
{
  "restored" : "3f9c…"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no asset with that id in the trash. 409 `not_available`: the user may only view the workspace, or the server has no asset trash.

### `media.missing`: `GET /api/v1/projects/current/media/missing`

The files of the open project that the server no longer has, each with `state`: `thumbnailOnly` (the original is gone, its thumbnail is left: it can be shown small, not rendered or played) or `gone` (nothing is left: do not try to use it). `assetId` for a file of the asset library, `nodeId` for a canvas node's own file (a film or picture generated onto the canvas, a sound, a 3D model). `usedIn` says where: canvas nodes, takes (with shot and scene) and timeline clips. Nothing can be fetched back: generate the file again or replace it. Read only. The same state is on listed nodes (`canvas.get`) and shots (`shots.list`) as `fileMissing: true` and `state`; a file that is there has neither field.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/projects/current/media/missing'
```

Response:

```json
{
  "checkedAt" : "2026-11-16T12:00:00.000Z",
  "files" : [
    {
      "assetId" : "5c0d…",
      "createdAt" : "2026-11-03T09:10:00.000Z",
      "kind" : "image",
      "name" : "Image",
      "nodeId" : null,
      "prompt" : "A lighthouse at dusk, seen from the sea",
      "state" : "thumbnailOnly",
      "thumbnailUrl" : "/uploads/thumbs/5c0d….webp",
      "url" : "/uploads/generated/5c0d….png",
      "usedIn" : {
        "canvasNodes" : [
          "3b2a…"
        ],
        "takes" : [
          {
            "sceneName" : "Harbour, dawn",
            "selected" : true,
            "shotId" : "a91d…",
            "shotName" : "1A",
            "takeId" : "77aa…"
          }
        ],
        "timelineClips" : [

        ]
      }
    }
  ],
  "gone" : 0,
  "missing" : 1,
  "thumbnailOnly" : 1
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open. 409 `not_available`: the server cannot say which files are missing (it is older than this version of Flimmer).

### `media.get`: `GET /api/v1/media`

The bytes of one of the open project's own media files, by its path (`mediaPath` in an answer; the answer's `mediaUrl` is this request ready-made). Flimmer fetches the file in the user's session and passes it on, so it works the same against a server and on this Mac alone. A `Range` header (one range of bytes) is honoured: 206 with `Content-Range`. One answer carries at most 64 MB (67108864 bytes): a larger file is fetched in parts with `Range` (`bytes=0-67108863`, then `bytes=67108864-…`), each at most that large. Only a file the open project shows is served; the answer is the file itself, not JSON. Free.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `path` | query | string | yes | The file's path, `/uploads/…`, exactly as `mediaPath` gives it. |

```sh
curl -s 'http://127.0.0.1:9002/api/v1/media?path=%2Fuploads%2Fgenerated%2F9d4b….png'
```

Response:

```json
"(not JSON: the file's bytes, with the file's own Content-Type)"
```

Errors: 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 400 `bad_request`: the path is not `/uploads/…`, has `..`, a query or another host; or the `Range` header is not one range of bytes (416 when the file has no such range). 404 `not_found`: the open project shows no such file, or the server does not have it (no hint of which). 422 `unprocessable`: reason `too_large`: the file is larger than 64 MB and no `Range` was sent, or the `Range` asks for more than 64 MB; the message says the file's size in bytes and to use `Range`.

### `scripts.list`: `GET /api/v1/scripts`

The screenplays of the open project (without their text). `pending` is true when text of it waits on this Mac, not yet stored on the server (`scripts.get` says what).

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/scripts'
```

Response:

```json
{
  "scripts" : [
    {
      "id" : "e44f…",
      "name" : "Morning draft",
      "pending" : false,
      "updatedAt" : "2026-11-14T16:40:00Z"
    }
  ]
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open.

### `scripts.get`: `GET /api/v1/scripts/{id}`

One screenplay's text, as Fountain or as the editor's blocks: the text the server has. `pending` is null, or what of it waits on this Mac and is not stored yet: `{state, blocks, since}` (`state` sending, offline, waitingForChoice, scriptGone, readOnly or signedOut; `blocks` how many blocks differ). Text that waits for the user's choice is the user's to decide; the agent never discards it, and can keep it as a branch (`scripts.saveAsBranch`) or a new script (`scripts.saveAsNewScript`) when the user asks.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Script id from GET /api/v1/scripts. |
| `format` | query | fountain | blocks | no | fountain (default) or blocks. |

```sh
curl -s 'http://127.0.0.1:9002/api/v1/scripts/e44f…?format=blocks'
```

Response:

```json
{
  "blocks" : [
    {
      "text" : "EXT. HARBOUR - DAWN",
      "type" : "sceneHeading"
    },
    {
      "text" : "Gulls. Anna walks the pier.",
      "type" : "action"
    }
  ],
  "format" : "blocks",
  "id" : "e44f…",
  "name" : "Morning draft"
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no script with that id in the open project.

### `scripts.saveAsBranch`: `POST /api/v1/scripts/{id}/pending/branch`

Saves the screenplay text that waits on this Mac for the user's choice (`scripts.get`'s `pending.state` waitingForChoice: it collided with the server's text, or the server's document was replaced) as a new branch of the script, reads the branch back, and only then lets the text go on this Mac. Nothing is discarded: the server's text stays as it is, and the user's is in the branch (Grenar in Flimmer's Manus). Do it when the user asks to keep their text without choosing between the two. A failed save or read-back keeps the text on this Mac, unchanged.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Script id from GET /api/v1/scripts whose text waits. |
| `name` | body | string | no | The branch's name. Default: "My text from this Mac" in the user's language. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"name":"Anna's lines from the train"}' 'http://127.0.0.1:9002/api/v1/scripts/e44f…/pending/branch'
```

Response:

```json
{
  "branch" : {
    "id" : "b71c…",
    "name" : "Anna's lines from the train",
    "scriptId" : "e44f…"
  },
  "pending" : null,
  "readBack" : true
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 409 `not_available`: the user can only view the project, or it is offline. 422 `unprocessable`: reason `nothing_waiting` (no text of that script waits for a choice on this Mac), `script_gone` (the script is no longer on the server: use `scripts.saveAsNewScript`) or `read_back_failed` (the branch did not read back the same; the text is still on this Mac). 500 `internal`: the server refused the branch; the text is still on this Mac.

### `scripts.saveAsNewScript`: `POST /api/v1/scripts/{id}/pending/new-script`

Saves the screenplay text that waits on this Mac for the user's choice as a new script of the open project, reads it back, and only then lets the text go on this Mac. For a script the server no longer has (`pending.state` scriptGone) its journal goes whole; for one that is still there only the held text goes, and anything still on its way is sent as before. Nothing is discarded. Text of a project the server no longer has is rescued by the user in the project list (Spara som nytt projekt), not here. A failed save or read-back keeps the text on this Mac, unchanged.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | The id of the script whose text waits (status.get's scriptJournal.waiting; the script may be gone from GET /api/v1/scripts). |
| `name` | body | string | no | The new script's name. Default: the old name with "(recovered)" in the user's language. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"name":"Morning draft (recovered)"}' 'http://127.0.0.1:9002/api/v1/scripts/e44f…/pending/new-script'
```

Response:

```json
{
  "pending" : null,
  "readBack" : true,
  "script" : {
    "id" : "5a90…",
    "name" : "Morning draft (recovered)"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 409 `not_available`: the user can only view the project, or it is offline. 422 `unprocessable`: reason `nothing_waiting` (no text of that script waits for a choice on this Mac) or `read_back_failed` (the new script did not read back the same; the text is still on this Mac). 500 `internal`: the server refused the new script; the text is still on this Mac.

### `commands.list`: `GET /api/v1/commands`

Commands from Flimmer's own command catalogue (menus, ⌘K palette) that an agent may run, and those it may not. `title` and `group` are fixed English names for the API: they are the same whatever language Flimmer shows its menus in, so match on `name`, and do not expect `title` to be the menu item's text.

Tier: advanced. Requires a signed-in user. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/commands'
```

Response:

```json
{
  "commands" : [
    {
      "available" : true,
      "group" : "View",
      "name" : "zoomToFit",
      "needsProject" : true,
      "title" : "Zoom to Fit"
    },
    {
      "available" : false,
      "group" : "Tools",
      "name" : "newStickyNote",
      "needsProject" : true,
      "reason" : "read-only: the user can only view this project",
      "reasonCode" : "read_only",
      "title" : "New Sticky Note"
    }
  ],
  "excluded" : [
    {
      "name" : "group",
      "pendingOperation" : "canvas.group",
      "reason" : "pending: not in the agent API yet; canvas.group will do it",
      "reasonCode" : "pending"
    },
    {
      "name" : "timelineToStart",
      "operation" : "timeline.seek",
      "reason" : "operation: an agent does it with timeline.seek",
      "reasonCode" : "operation"
    }
  ]
}
```

Errors: 409 `not_available` when nobody is signed in.

### `commands.run`: `POST /api/v1/commands/{name}`

Runs a command as choosing it in the menu or palette would (opens a panel or sheet, switches view, …). It answers when what the command started has landed: after `refreshComments` the pins are loaded, after `newShot` the shot is made.

Tier: advanced. Requires a signed-in user. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `name` | path | string | yes | Command name from GET /api/v1/commands. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/commands/zoomToFit'
```

Response:

```json
{
  "ran" : "zoomToFit"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no such command, or it is excluded for agents. 409 `not_available`: the command cannot run now; `reason` is the code of commands.list's `reasonCode` (`no_project`, `read_only`, `other_view`, …), asked again when it runs.

### `batch.run`: `POST /api/v1/batch`

Runs several operations in order. Stops at the first failing step.

Tier: advanced. Requires nothing. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `steps` | body | array of steps | yes | Steps, each `{"op": "<operation name>", "params": {…}}`; `params` holds the operation's parameters, path parameters too. At most 50. Every step is checked before any runs: an unknown operation or parameter, a wrong type or a missing one is 400 `bad_request` with `error.step`, and nothing runs. |
| `allowPaid` | body | boolean | no | Applies to every step; must be true if any step is paid. |
| `allowUnknownPrice` | body | boolean | no | Applies to every paid step: must be true for a paid step whose price Flimmer does not know. The prices are checked before anything runs: without it, a batch with such a step is refused whole. Never remembered: send it in each batch that needs it. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"steps":[{"op":"mode.set","params":{"mode":"canvas"}},{"op":"canvas.addNote","params":{"text":"Scene 1","x":0,"y":0}}],"allowPaid":false}' 'http://127.0.0.1:9002/api/v1/batch'
```

Response:

```json
{
  "results" : [
    {
      "index" : 0,
      "op" : "mode.set",
      "result" : {
        "mode" : "canvas"
      },
      "status" : 200
    },
    {
      "index" : 1,
      "op" : "canvas.addNote",
      "result" : {
        "node" : {
          "id" : "3b2a…"
        },
        "undo" : {
          "method" : "DELETE",
          "path" : "/api/v1/canvas/nodes/3b2a…"
        }
      },
      "status" : 200
    }
  ]
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 400 `bad_request`: a step is malformed (unknown operation or parameter, wrong type, a missing parameter); `error.step` is its index and nothing ran. 422 `step_failed`: a step failed while it ran; `error.step` is its index, `completed` lists the steps that ran. 402 `paid_not_allowed`: a step is paid and `allowPaid` is not true (nothing ran). 422 `unprocessable`, reason `unknown_price`: a step is paid, Flimmer does not know its price, and `allowUnknownPrice` is not true. Found BEFORE anything runs: `error.step` is the step's index, `completed` is empty, `model` names the model, and no step of the batch has started.

### `generate.queue`: `POST /api/v1/generate`

PAID. Queues an image or video generation through the prompt bar, with its current settings. Costs the user money. `allowPaid` does not mean "whatever it costs": when Flimmer does not know the price of the model that will run, the request is refused (422, reason `unknown_price`) unless it also has `"allowUnknownPrice": true`. The answer says the price in the family's shape: `"price": {"amount", "currency": "USD", "per", "source", "asOf"}` with `"priceKnown": true` (`amount` is for one `per`: an `image`, a `second` of film or a `clip`), and beside it `"quantity"` (how many of `per`: the number of images, the film's seconds, or 1 for a clip) and `"total": {"amount", "currency"}` (what they come to: `price.amount` × `quantity`, with its own currency); or `"price": null, "priceKnown": false`, and then no `quantity` and no `total` (nothing is summed that has no price). A number without a currency is never a price. The price is the one Flimmer's register states: the provider's own price page, read word for word (`"source"` the page's address, `asOf` the day it was read), the provider's own price list (`"source": "fal-api"` or `"openrouter-api"`, `asOf` the day the list was read) or the server operator's own entry (`"source": "environment"`, `"asOf": null`); any other price is unknown, and so is one the provider works out from tokens, compute time or an estimate. A price read on the provider's page also has `"reckoning": {"rule", "parameters"}` beside `total`: the provider's own words for how it bills, and what the price was worked out from (`unitPrice`, and as the rule needs `images`, `width`, `height`, `megapixels`, `billedMegapixels`, `seconds`, `includedSeconds`, `extraSeconds`, `extraPerSecond`, `upToSeconds`, `thenPerSecond`, `audio`, `resolution`, `referencePictures`); `per` can then also be `megapixel` (every started megapixel of the size asked for, a megapixel counted as 10^6 pixels: FLUX, Qwen, SD 3.5; fal does not define a megapixel, so `total` and `reckoning` then have `"bound": "atMost"`: the most it can cost, and the real price may be lower; where the page says nothing of rounding, SD 3.5, `reckoning` also has `"unrounded"`, the amount without rounding, while `total` is the bound) or a `clip` whose price covers its first seconds with each second after them extra (Kling: `total` is not `price.amount` × a quantity, and there is no `quantity`). A model whose page is for one way of calling it is priced only that way: FLUX Dev and Nano Banana without reference pictures, FLUX Kontext with one; the other way its price is unknown. Starts a job (202): poll it with `jobs.get`; once `done`, `result` has the new canvas nodes (`nodeIds`) and media `urls`. It can be canceled only while it waits in Flimmer's own queue (status `queued`).

Tier: core. Requires an open project. Paid: **yes**. Undoable with ⌘Z: no. Starts a job: answers **202** with `{"job": …}`; poll `GET /api/v1/jobs/{id}`.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `prompt` | body | string | yes | What to generate. |
| `model` | body | string | no | A model id the prompt bar offers; default: the one selected there. |
| `generateAudio` | body | boolean | no | Sound on (true) or off (false) for a video model whose sound can be turned off (Veo 3: `audioChoice` in the prompt bar's catalogue); default: the prompt bar's "With Audio", on unless the user turned it off. The price follows it ($0.40 or $0.20 a second for Veo 3: `reckoning.parameters.audio`). For any other model it is refused (400). |
| `allowPaid` | body | boolean | yes | Must be true. Only set it when the user asked for this generation. |
| `allowUnknownPrice` | body | boolean | no | Must be true when the price is not known in advance. Only set it when the user has accepted a price nobody can say beforehand. It applies to this request only: nothing is remembered for an agent. |

**Costs money. Only with the user's explicit request for this generation.**

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"prompt":"Foggy harbour at dawn","allowPaid":true}' 'http://127.0.0.1:9002/api/v1/generate'
```

Response (202):

```json
{
  "job" : {
    "id" : "job-7c0e…",
    "kind" : "image",
    "progress" : 0,
    "status" : "running"
  },
  "mode" : "image",
  "model" : "fal-ai/flux/dev",
  "price" : {
    "amount" : 0.025,
    "asOf" : null,
    "currency" : "USD",
    "per" : "image",
    "source" : "table"
  },
  "priceKnown" : true,
  "quantity" : 1,
  "total" : {
    "amount" : 0.025,
    "currency" : "USD"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 402 `paid_not_allowed` without `"allowPaid": true`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 402 `paid_not_allowed`: `allowPaid` is not true. 422 `unprocessable`: reason `unknown_price`: Flimmer does not know what the model costs (the server lists no price for it, or the prices are not read yet) and `allowUnknownPrice` is not true. Nothing was sent; `model` (beside `error`) names the model. 422 `unprocessable`: reason `missing_key`: the model's provider has no API key, so nothing was sent; `provider` (beside `error`) names it and `providers` lists every provider whose key would do. Only the user can add a key (`status.get` shows which there are). 409 `not_available`: the prompt bar cannot send (no model, read-only project). 400 `bad_request`: unknown model.

### `uploads.create`: `POST /api/v1/uploads`

Uploads a WAV file for a sibling plan (`audio.applySiblingPlan`): raw bytes in, an upload id out. WAV only: integer PCM, 16 or 24 bit, mono or stereo, 44.1 or 48 kHz, decided by the content, not the name (anything else: 415 `unsupported_media`). Send the file itself as the body (`Content-Type: audio/wav`) when it is at most `uploads.maxChunkBytes` (beside the list in GET /api/v1/operations); the answer is 201 with the upload `complete`. A larger file goes in chunks: this call with `bytes=<total>` and NO body opens an upload (201, `status: "open"`), `uploads.append` adds each chunk, `uploads.complete` closes it. Bodies are streamed to disk, never held in memory. An upload no plan has used is removed an hour after it was last written, and when Flimmer quits. Nothing is added to the project until a plan uses it.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `name` | query | string | yes | The file's name, e.g. `berattare-jammer.wav`. Without the extension it is the new clip's name when the plan gives none. |
| `bytes` | query | integer 1–4294967294 | no | The file's whole size, to upload it in chunks: send no body with it. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '<the WAV file's bytes, Content-Type: audio/wav>' 'http://127.0.0.1:9002/api/v1/uploads?name=berattare-jammer.wav'
```

Response:

```json
{
  "upload" : {
    "bytes" : 555268,
    "expiresAt" : "2026-11-17T21:04:00Z",
    "format" : {
      "bitDepth" : 24,
      "channels" : 1,
      "duration" : 3.85,
      "sampleRate" : 48000
    },
    "id" : "up_7c2d9e0b41f84a6c9d3e5f10",
    "name" : "berattare-jammer.wav",
    "received" : 555268,
    "sha256" : "9f2c…",
    "status" : "complete"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 413 `too_large`: the body is over `uploads.maxChunkBytes` (send it in chunks), or `bytes` is over `uploads.maxBytes`. 415 `unsupported_media`: the body is not a WAV Flimmer takes. 507 `no_space`: the disk Flimmer writes uploads to is too full. 403 `forbidden`: the user only reads the open project.

### `uploads.append`: `PUT /api/v1/uploads/{id}`

Adds the next chunk of an open upload: the body is the bytes (at most `uploads.maxChunkBytes`), `offset` the bytes received so far. A chunk at another offset is refused and changes nothing (reason `wrong_offset`, with `error.expected`).

Tier: advanced. Requires nothing. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Upload id from `uploads.create`. |
| `offset` | query | integer 0–4294967294 | yes | Where the chunk goes: the bytes received so far. |

```sh
curl -s -X PUT -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '<up to maxChunkBytes of the file>' 'http://127.0.0.1:9002/api/v1/uploads/up_7c2d…?offset=0'
```

Response:

```json
{
  "upload" : {
    "bytes" : 1036800044,
    "expiresAt" : "2026-11-17T21:04:00Z",
    "id" : "up_7c2d…",
    "name" : "mix-jammer.wav",
    "received" : 67108864,
    "sha256" : null,
    "status" : "open"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no such upload (or it expired). 413 `too_large`: the chunk is too large, or would go past `bytes`. 422 `unprocessable`: reason `wrong_offset` (`error.expected` has the offset) or `upload_not_open`. 507 `no_space`: the disk is too full.

### `uploads.complete`: `POST /api/v1/uploads/{id}/complete`

Closes an upload in chunks once every byte is there, and checks it is a WAV Flimmer takes (else 415 `unsupported_media`, and the upload is removed). The answer has its `sha256` and `format`.

Tier: advanced. Requires nothing. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Upload id from `uploads.create`. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/uploads/up_7c2d…/complete'
```

Response:

```json
{
  "upload" : {
    "bytes" : 1036800044,
    "format" : {
      "bitDepth" : 24,
      "channels" : 2,
      "duration" : 3600,
      "sampleRate" : 48000
    },
    "id" : "up_7c2d…",
    "sha256" : "…",
    "status" : "complete"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no such upload. 415 `unsupported_media`: not a WAV Flimmer takes. 422 `unprocessable`, reason `upload_incomplete`: bytes are missing (`error.received`, `error.expected`).

### `uploads.get`: `GET /api/v1/uploads/{id}`

An upload: `status` (`open`, `complete`, or `used` by a plan), its bytes, `sha256` and `format` once complete, and when it is removed (`expiresAt`).

Tier: advanced. Requires nothing. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Upload id from `uploads.create`. |

```sh
curl -s 'http://127.0.0.1:9002/api/v1/uploads/up_7c2d…'
```

Response:

```json
{
  "upload" : {
    "bytes" : 555268,
    "id" : "up_7c2d…",
    "status" : "complete"
  }
}
```

Errors: 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no such upload (or it expired).

### `uploads.delete`: `DELETE /api/v1/uploads/{id}`

Removes an upload and its file (a plan can no longer use it).

Tier: advanced. Requires nothing. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Upload id from `uploads.create`. |

```sh
curl -s -X DELETE -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/uploads/up_7c2d…'
```

Response:

```json
{
  "deleted" : "up_7c2d…"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no such upload.

### `audio.applySiblingPlan`: `POST /api/v1/audio/sibling-plan`

Sound back from a sibling app (Jämmer's Send to Flimmer), as one plan. `mode: "takes"`: each `take` item becomes a new audio clip, a take of `clipId`: the uploaded file's own length, in-point 0, volume 1, fades 0, at the original's place unless `position` says otherwise, ON THE ORIGINAL'S TRACK and linked to it (`sourceTrackId`); the original is muted with its own flag, its volume, fades and trim untouched, and stays on the timeline. On a Flimmer server with take groups (collapsed takes), each take joins its line's take group instead: the whole chain of takes back to the root original (older takes too, also ones still heard) becomes one group named after that root (or keeps the group it has), the new take is its ACTIVE take and heard, and every other take of the line is muted with its flag, so only one take is heard; `clipId` may be any take of the line. `wouldMute` and `muted` then list the original AND every other take of the line that was heard (the group's previous active take may be another clip than `clipId`), and each take in `wouldCreate` and `created` has `takeGroupId` and `active: true` (two takes of one line in one plan: the last is active, the others `active: false` and muted). ⌘Z writes the group back exactly as it was before the plan (every take's mute and which one was active); when someone changed that group in Flimmer since, ⌘Z writes nothing at all, the step leaves the user's history and the job's `result.history` says `{"state":"undoFailed","reason":"stale"}`. A cancel takes the group back too. A `new` item is a new free clip at `position.timelineOffset`, on `trackId` or a new track named after it. `trackSettings` set tracks' shared volume and mute. `listed` is shown to the user and changes nothing. `mode: "mix"`: one `mix` item, a new free clip at 0 on a new track ("Jämmer-mix"), nothing else changed. The WHOLE plan is checked before anything is written: the first problem refuses it with 422 and a `reason`, plus `error.item` (the index into `items`). `"dryRun": true` answers 200 at once with what would be made (`wouldCreate`, `wouldMute`, `wouldSetTracks`, `overlaps`: a new clip that would reach into another on its track, a warning only, with `"sameTakeGroup": true` when the other clip is a take of the same line, in the take group the new take joins, which is expected; `listed`, `warnings`), writes nothing and keeps the uploads. Otherwise 202 with a job (`jobs.get`; `jobs.cancel`): all or nothing. A failure or a cancel at any point takes back everything the plan had made, the way the user's ⌘Z takes a plan back (new clips and tracks removed, each original's mute and each track's settings as they were), and adds no undo step for it. The request under way when you cancel is finished first, so `jobs.cancel` answers once the plan is taken back: the job `canceled` (`failed` for a failure, with `error`) and `result` `{"dryRun":false,"rolledBack":true,"nothingLeft":true,"left":{"created":[],"createdTracks":[],"muted":[],"setTracks":[]}}`. When Flimmer's server refuses to take something back, `nothingLeft` is false, `left` names it in the shape of a finished plan (`created` with `clipId`, `createdTracks`, `muted`, `setTracks`), and `leftUndoStep: true` says it is one undo step in Flimmer ("Requested by Jämmer"), which the user's ⌘Z removes; Flimmer's window says so too. Nothing a plan made is ever left without an undo step. Nothing here is paid, so there is no `mayHaveBeenCharged`. Done, the job's `result` has `created` (with the new clips' `clipId`), `muted`, `setTracks`, `overlaps`, `listed`, `warnings`; the uploads are used up. It is ONE undo step in Flimmer, named after the sibling in the Edit menu ("Undo Requested by Jämmer", "Ångra Begärt av Jämmer" in the Swedish app): ⌘Z removes every new clip, puts each original's mute back as it was just before THIS plan (an original an earlier plan muted stays muted) and puts the track settings back as they were; ⇧⌘Z carries the plan out again with the SAME clip ids and the same ids for the tracks it made, each such track at the place it had (also when other tracks were added meanwhile). The redo does not need your uploads: at ⌘Z Flimmer's server keeps each new clip's sound for as long as the redo can happen (until the user does something else, closes the project or the history is cleared), so you may delete your uploads as soon as the job is `done`. What the user then did with the step is in the job's `result.history` while the job is kept: `{"state":"undone"}`, `{"state":"redone"}`, or, when it could not be done, `{"state":"redoFailed","reason":"file_not_kept","message":…}` (`state` also `undoFailed`, `reason` also `redo_failed` or `undo_failed`); the user is shown the reason in Flimmer too, and nothing was put back. Only the FIRST transcript you store with `audio.setTranscript` for each clip the plan made belongs to that step, and only when it comes with the same `X-Sibling` as the plan and nothing has happened in the user's undo history since the plan (no other change, undo or redo there). It does not depend on time; the job is `done` only once the step is there, so send the transcripts after `done`. ⌘Z then takes the clips and those first transcripts away together, and ⇧⌘Z puts both back on the same ids. A second transcript for the same clip, a transcript for a clip the plan did not make, and a transcript that comes after any other undo step are each an undo step of their own, also named after you ("Undo Requested by Jämmer"): one ⌘Z takes back exactly one of them. So send each clip's transcript once, right after `done`; a later correction is a separate step the user can undo on its own. The project and story ids come from the FCPXML export (exportVersion 2: `com.brattoo.flimmer.projectId`, `…storyId` on the sequence); there is never a fallback to whatever is open.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: yes. Starts a job: answers **202** with `{"job": …}`; poll `GET /api/v1/jobs/{id}`.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `projectId` | body | string | yes | The project's id from the export (`com.brattoo.flimmer.projectId`); must be the project open in Flimmer. |
| `storyId` | body | string | yes | The story the export was made from (`com.brattoo.flimmer.storyId`). |
| `exportVersion` | body | integer 1–99 | yes | The export's `com.brattoo.flimmer.exportVersion`: 2. |
| `mode` | body | takes | mix | yes | `takes` or `mix`. |
| `dryRun` | body | boolean | no | Check and answer what would happen, writing nothing (200). |
| `items` | body | array | no | The new clips (only changed clips are sent). |
| `trackSettings` | body | array | no | Shared volume (0…1) and mute per track. |
| `listed` | body | array | no | What the sibling did that is not carried out (track changes, deleted clips, a video's own sound): shown to the user. |

```sh
curl -s -X POST -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"projectId":"6f1c…","storyId":"7e21…","exportVersion":2,"mode":"takes","dryRun":true,"items":[{"kind":"take","clipId":"302b7fe1-…","uploadId":"up_a"},{"kind":"new","uploadId":"up_d","name":"Ny stråke","position":{"timelineOffset":3.0}}],"trackSettings":[{"trackId":"7d83…","volume":0.7,"muted":false}],"listed":[{"kind":"deleted","clipId":"…"}]}' 'http://127.0.0.1:9002/api/v1/audio/sibling-plan'
```

Response (202):

```json
{
  "dryRun" : true,
  "listed" : [
    {
      "clipId" : "…",
      "kind" : "deleted"
    }
  ],
  "overlaps" : [

  ],
  "warnings" : [

  ],
  "wouldCreate" : [
    {
      "active" : true,
      "clipRelativeOffset" : 0.5,
      "duration" : 6.31,
      "item" : 0,
      "kind" : "take",
      "linkedShotId" : "8a1f…",
      "name" : "berattare-jammer",
      "newTrack" : false,
      "takeGroupId" : "302b7fe1-…",
      "takeOf" : "302b7fe1-…",
      "timelineOffset" : 4.5,
      "trackId" : "95563013-…",
      "trackName" : "Dialog"
    },
    {
      "duration" : 12,
      "item" : 1,
      "kind" : "new",
      "name" : "Ny stråke",
      "newTrack" : true,
      "takeOf" : null,
      "timelineOffset" : 3,
      "trackId" : null,
      "trackName" : "Ny stråke"
    }
  ],
  "wouldMute" : [
    "302b7fe1-…",
    "a91c40d2-…"
  ],
  "wouldSetTracks" : [
    {
      "muted" : false,
      "trackId" : "7d83…",
      "trackName" : "Musik",
      "volume" : 0.7
    }
  ]
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 422 `unprocessable` with `reason` and `error.item`: `wrong_project`, `wrong_story`, `unknown_clip`, `unknown_track` (`error.trackSetting` for a track setting), `clip_deleted` (removed in Flimmer after the export), `unknown_upload`, `upload_open`, `upload_used`, `duplicate_clip`, `wrong_position_kind` (clipRelativeOffset for a clip linked to a shot, timelineOffset for a free one), `locked_track`, `nothing_to_change` (no items and no trackSettings); `server_too_old` (the Flimmer server cannot take the files yet: it must be updated). 400 `bad_request`: an unknown field anywhere in the plan (named, with `error.item`), a wrong type, or an exportVersion other than 2. 403 `forbidden`: the user only reads the open project. 409 `not_available`: nobody signed in or no project open.

### `audio.getTranscript`: `GET /api/v1/audio/{clipId}/transcript`

The transcript stored for an audio clip of the open project: its words with times in seconds in the clip's own FILE (never on the timeline), its speakers, its `source` (who made it, and whether the sound left the Mac, `local`, and to which `provider`), whether a person corrected it in Flimmer (`edited`) and the file length it was made for (`media.duration`).

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `clipId` | path | string | yes | Audio clip id (com.brattoo.flimmer.clipId of the export, or `selection.audioClip.id`). |

```sh
curl -s 'http://127.0.0.1:9002/api/v1/audio/302b7fe1-…/transcript'
```

Response:

```json
{
  "transcript" : {
    "edited" : false,
    "language" : "sv-SE",
    "media" : {
      "duration" : 6.31
    },
    "source" : {
      "engine" : "whisper",
      "local" : true,
      "model" : "kb-whisper-large"
    },
    "speakers" : [
      {
        "id" : "s1",
        "name" : "Berättaren"
      }
    ],
    "text" : "God morgon.",
    "words" : [
      {
        "end" : 0.61,
        "speaker" : "Berättaren",
        "start" : 0.42,
        "text" : "God"
      },
      {
        "end" : 1.1,
        "start" : 0.62,
        "text" : "morgon."
      }
    ]
  }
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no such clip, or it has no transcript.

### `audio.setTranscript`: `PUT /api/v1/audio/{clipId}/transcript`

Stores the transcript of an audio clip's file (a sibling hands one over, e.g. after Send to Flimmer). `timeBase` must be `file`: seconds in the file Flimmer holds for the clip (convert from your own timeline first). `media.duration` must be within 0.05 s of Flimmer's file. `source` must say whether the sound left the Mac (`local`) and, when it did, to which `provider`: Flimmer shows it beside the transcript. A transcript a person corrected in Flimmer is replaced only with `replaceEdited: true`, and the user is told. One undo step in Flimmer ("Requested by Jämmer", "Begärt av Jämmer" in the Swedish app): ⌘Z puts the previous transcript back. Except right after your `audio.applySiblingPlan`: the FIRST transcript for each of the plan's new clips, with the same `X-Sibling`, while nothing else has happened in the user's undo history, is part of the plan's undo step; a second one for the same clip is a step of its own (see there). Nothing costs.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: yes.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `clipId` | path | string | yes | Audio clip id. |
| `projectId` | body | string | no | The project's id (com.brattoo.flimmer.projectId); must be the open one. |
| `timeBase` | body | string | yes | `file`: the times are seconds in the clip's own file (anything else is 422 `wrong_time_base`). |
| `language` | body | string | no | BCP 47, e.g. `sv-SE`. |
| `words` | body | array | yes | The words in order, each with `text`, `start`, `end` (seconds in the file), optional `confidence` and `speaker` (a name). |
| `speakers` | body | array | no | The speakers' names. |
| `text` | body | string | no | The whole text; default: the words joined. |
| `source` | body | object | yes | Who made it, and whether the sound left the Mac (`local`) and to which `provider`. |
| `media` | body | object | yes | The file the words belong to: its `duration` (and `bytes`). |
| `edited` | body | boolean | no | A person corrected these words in the sibling. |
| `replaceEdited` | body | boolean | no | Replace a transcript a person corrected in Flimmer (else 409 `not_available`, reason `edited_exists`). |

```sh
curl -s -X PUT -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"projectId":"6f1c…","timeBase":"file","language":"sv-SE","words":[{"text":"God","start":0.42,"end":0.61},{"text":"morgon.","start":0.62,"end":1.1}],"source":{"app":"jammer","engine":"whisper","model":"kb-whisper-large","local":true},"media":{"duration":6.31}}' 'http://127.0.0.1:9002/api/v1/audio/302b7fe1-…/transcript'
```

Response:

```json
{
  "transcript" : {
    "id" : "9c0d…",
    "language" : "sv-SE",
    "replaced" : false,
    "replacedEdited" : false,
    "words" : 2
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 422 `unprocessable`, reason `wrong_project`, `unknown_clip`, `clip_deleted`, `wrong_time_base`, `duration_mismatch` (`error.expected` is Flimmer's length), `words_out_of_range` or `words_not_ordered` (`error.word`). 409 `not_available`, reason `edited_exists`: a corrected transcript is stored and `replaceEdited` is not true. 413 `too_large`: more than `transcripts.maxWords` words (beside the list in GET /api/v1/operations). 400 `bad_request`: the words, speakers, source or media are not in the documented form, or `source.provider` is missing for sound that left the Mac. 403 `forbidden`: the user only views the project; 422 `server_too_old`: the Flimmer server has no transcripts.

### `audio.deleteTranscript`: `DELETE /api/v1/audio/{clipId}/transcript`

Removes an audio clip's transcript. One undo step in Flimmer: ⌘Z puts it back.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: yes.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `clipId` | path | string | yes | Audio clip id. |

```sh
curl -s -X DELETE -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/audio/302b7fe1-…/transcript'
```

Response:

```json
{
  "deleted" : "9c0d…"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no such clip, or it has no transcript. 403 `forbidden`: the user only views the project.

### `assets.getTranscript`: `GET /api/v1/assets/{assetId}/transcript`

The transcript of a film's own sound: the same as `audio.getTranscript`, for a take's video (its asset). Times are seconds in the film's own FILE. The asset id is `films[].assetId` in `shots.list`.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `assetId` | path | string | yes | The film's asset id (`films[].assetId` in `shots.list`). |

```sh
curl -s 'http://127.0.0.1:9002/api/v1/assets/5c0d…/transcript'
```

Response:

```json
{
  "transcript" : {
    "assetId" : "5c0d…",
    "edited" : false,
    "language" : "sv-SE",
    "media" : {
      "duration" : 4.2
    },
    "source" : {
      "engine" : "whisper",
      "local" : true
    },
    "speakers" : [

    ],
    "text" : "Vi går nu.",
    "words" : [
      {
        "end" : 0.5,
        "start" : 0.2,
        "text" : "Vi"
      },
      {
        "end" : 0.8,
        "start" : 0.55,
        "text" : "går"
      },
      {
        "end" : 1.2,
        "start" : 0.85,
        "text" : "nu."
      }
    ]
  }
}
```

Errors: 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no such film among the open project's takes, or it has no transcript.

### `assets.setTranscript`: `PUT /api/v1/assets/{assetId}/transcript`

Stores the transcript of a film's own sound (a take's video): the same body, checks and answer as `audio.setTranscript`. `timeBase` must be `file`: seconds in the film. `media.duration` must be within 0.05 s of the film's length. One undo step in Flimmer ("Begärt av Jämmer"). Nothing costs.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: yes.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `assetId` | path | string | yes | The film's asset id (`films[].assetId` in `shots.list`). |
| `projectId` | body | string | no | The project's id; must be the open one. |
| `timeBase` | body | string | yes | `file`: the times are seconds in the film's own file. |
| `language` | body | string | no | BCP 47, e.g. `sv-SE`. |
| `words` | body | array | yes | The words in order, each with `text`, `start`, `end` (seconds in the film), optional `confidence` and `speaker`. |
| `speakers` | body | array | no | The speakers' names. |
| `text` | body | string | no | The whole text; default: the words joined. |
| `source` | body | object | yes | Who made it, and whether the sound left the Mac (`local`) and to which `provider`. |
| `media` | body | object | yes | The film the words belong to: its `duration` (and `bytes`). |
| `edited` | body | boolean | no | A person corrected these words in the sibling. |
| `replaceEdited` | body | boolean | no | Replace a transcript a person corrected in Flimmer (else 409 `not_available`, reason `edited_exists`). |

```sh
curl -s -X PUT -H 'X-Flimmer-Agent: 1' -H 'Content-Type: application/json' -d '{"timeBase":"file","language":"sv-SE","words":[{"text":"Vi","start":0.2,"end":0.5}],"source":{"app":"jammer","engine":"whisper","local":true},"media":{"duration":4.2}}' 'http://127.0.0.1:9002/api/v1/assets/5c0d…/transcript'
```

Response:

```json
{
  "transcript" : {
    "assetId" : "5c0d…",
    "id" : "7e21…",
    "language" : "sv-SE",
    "replaced" : false,
    "replacedEdited" : false,
    "words" : 1
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 422 `unprocessable`, reason `wrong_project`, `unknown_asset` (no such film among the open project's takes), `no_video_audio` (the film has no sound), `wrong_time_base`, `duration_mismatch` (`error.expected` is the film's length), `words_out_of_range` or `words_not_ordered` (`error.word`). 409 `not_available`, reason `edited_exists`: a corrected transcript is stored and `replaceEdited` is not true. 413 `too_large`: more than `transcripts.maxWords` words. 400 `bad_request`: the words, speakers, source or media are not in the documented form. 403 `forbidden`: the user only views the project; 422 `server_too_old`: the Flimmer server has no transcripts.

### `assets.deleteTranscript`: `DELETE /api/v1/assets/{assetId}/transcript`

Removes the transcript of a film's own sound. One undo step in Flimmer: ⌘Z puts it back.

Tier: advanced. Requires an open project. Paid: no. Undoable with ⌘Z: yes.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `assetId` | path | string | yes | The film's asset id. |

```sh
curl -s -X DELETE -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/assets/5c0d…/transcript'
```

Response:

```json
{
  "deleted" : "7e21…"
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 409 `not_available` when nobody is signed in or no project is open. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no such film, or it has no transcript. 403 `forbidden`: the user only views the project.

### `jobs.list`: `GET /api/v1/jobs`

Every job Flimmer still keeps, newest first: the queued and running ones, and the finished ones (`done` with `result`, `failed` with `error`, `canceled`) for 30 minutes after they finished, at most the 50 most recent. Read a result afterwards here when you do not have the job's id (`jobs.get` needs it), e.g. what a sibling plan made: its `result.created` with each new clip's `clipId`. Each job as `jobs.get` answers it, with `createdAt` and, once finished, `finishedAt` (ISO 8601).

Tier: advanced. Requires nothing. Paid: no. Undoable with ⌘Z: no.

No parameters.

```sh
curl -s 'http://127.0.0.1:9002/api/v1/jobs'
```

Response:

```json
{
  "jobs" : [
    {
      "createdAt" : "2026-11-18T07:31:40Z",
      "finishedAt" : "2026-11-18T07:31:52Z",
      "id" : "job-7c0e…",
      "kind" : "siblingPlan",
      "progress" : 1,
      "result" : {
        "created" : [
          {
            "clipId" : "58f3bc93-…",
            "item" : 0,
            "kind" : "take",
            "takeOf" : "469e1bae-…",
            "trackName" : "Dialog"
          }
        ],
        "dryRun" : false,
        "listed" : [

        ],
        "muted" : [
          "469e1bae-…"
        ],
        "overlaps" : [

        ],
        "setTracks" : [

        ],
        "warnings" : [

        ]
      },
      "status" : "done"
    }
  ]
}
```

### `jobs.get`: `GET /api/v1/jobs/{id}`

The state of a job started by a 202 answer: `queued`, `running`, `done` (with `result`), `failed` (with `error`) or `canceled`. Poll it every 2 seconds or so. Beside a result's `urls` (each as it is stored) stands `media`: one object per address, in the same order, with `url` (the same stored address), `mediaPath` (the own file's path, or null for a file that is not the server's own) and `mediaUrl` (where `media.get` returns its bytes; null exactly when the path is).

Tier: core. Requires nothing. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Job id from the 202 answer (`job.id`). |

```sh
curl -s 'http://127.0.0.1:9002/api/v1/jobs/job-7c0e…'
```

Response:

```json
{
  "job" : {
    "id" : "job-7c0e…",
    "kind" : "image",
    "progress" : 1,
    "result" : {
      "generationId" : "9d4b…",
      "media" : [
        {
          "mediaPath" : "/uploads/generated/9d4b….png",
          "mediaUrl" : "http://127.0.0.1:9002/api/v1/media?path=%2Fuploads%2Fgenerated%2F9d4b….png",
          "url" : "http://localhost:3001/uploads/generated/9d4b….png"
        }
      ],
      "nodeIds" : [
        "gen-9d4b…-0"
      ],
      "urls" : [
        "http://localhost:3001/uploads/generated/9d4b….png"
      ]
    },
    "status" : "done"
  }
}
```

Errors: 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no job with that id, or it finished more than 30 minutes ago (at most the last 50 finished jobs are kept).

### `jobs.cancel`: `DELETE /api/v1/jobs/{id}`

Cancels a queued or running job and answers it with status `canceled`. A generation waiting in Flimmer's own queue is never sent. One already with the AI service is canceled by Flimmer's server, which asks the service to stop where the service has a way (fal's queue) and otherwise stops waiting; nothing that arrives after the cancel becomes a result. A canceled generation's `result.mayHaveBeenCharged` says whether it may have been charged (true unless it never reached the service, or the service said it never ran). A sibling plan (`audio.applySiblingPlan`) is taken back before the answer: everything it had made goes, the way ⌘Z takes a plan back, with no undo step for it, and `result` says `rolledBack: true` with `nothingLeft` and `left` (what Flimmer's server refused to take back, then one undo step of its own, `leftUndoStep: true`); see there.

Tier: advanced. Requires nothing. Paid: no. Undoable with ⌘Z: no.

| Parameter | In | Type | Required | Description |
|---|---|---|---|---|
| `id` | path | string | yes | Job id from the 202 answer (`job.id`). |

```sh
curl -s -X DELETE -H 'X-Flimmer-Agent: 1' 'http://127.0.0.1:9002/api/v1/jobs/job-7c0e…'
```

Response:

```json
{
  "job" : {
    "id" : "job-7c0e…",
    "kind" : "image",
    "progress" : 0.4,
    "result" : {
      "mayHaveBeenCharged" : true
    },
    "status" : "canceled"
  }
}
```

Errors: 403 `forbidden` without `X-Flimmer-Agent: 1`. 400 `bad_request` for a missing, unknown or wrongly typed parameter. 404 `not_found`: no job with that id (or it has expired). 409 `not_available`: the job has already finished (its final state is under `job`), or its work cannot be stopped (now): a generation that is storing its result, or a server too old to cancel one (also with `job`). A generation being sent this very moment is canceled: Flimmer sends the cancel as soon as its server has the job.

## Commands

`GET /api/v1/commands` lists commands from Flimmer's own command catalogue, the one its menus and
⌘K palette are built from: switching views, opening side panels and tool sheets, zooming the canvas.
Run one with `POST /api/v1/commands/{name}`. Commands that cost money or remove data are not
offered; the listing names them under `excluded`, with the reason.

## Sibling apps

Glimmer and Jämmer call this API exactly as you do: with `X-Flimmer-Agent: 1`, without `Origin`, and with
`X-Sibling: <their slug>` (for example `X-Sibling: jammer`). Flimmer logs that header and shows the user every change asked for with it ("Requested by …"); it grants no
extra rights. Flimmer in turn calls its siblings the same way and sends `X-Sibling: flimmer`.

**`X-Sibling` is only a name.** It sets the words "Requested by …" in Flimmer's window and in the
undo step, and nothing else. It is not a check of who is calling: Flimmer cannot tell a sibling from
any other program on this Mac that sends the same header, so never rely on it to prove who you are,
and never treat another caller's `X-Sibling` as proof of theirs. What keeps the API to this Mac is
that it listens on 127.0.0.1 only; requests from other machines never reach it.

**What the siblings call in Flimmer.** Jämmer's Send to Flimmer uploads its WAV files with
`uploads.create` (and `uploads.append`, `uploads.complete`, `uploads.get`, `uploads.delete` for
large files), then hands Flimmer the whole plan with `audio.applySiblingPlan`: one undo step in
the user's history, all or nothing. It reads and writes words with the transcript operations
(`audio.getTranscript`, `audio.setTranscript`, `audio.deleteTranscript` and the `assets.*`
forms). Everything else a sibling does goes through the same operations as yours.

**The user's own round trips are not operations.** Edit in Glimmer, Edit in Jämmer and a cover
from Glimmer are started by the user in Flimmer's window (a canvas image's or a clip's menu,
and the Copilot for covers). A release build has no operation that starts them; the routes
that do (`siblings.roundTrip`, `siblings.coverRoundTrip`) exist only in Debug builds, for
tests, and are not listed here.

**In a shared project** your changes are the user's: you work in the user's own session, so the
people they work with see your canvas, screenplay and timeline changes live, as the user's, and
they are saved as the user's. The user's own window shows what a sibling asked for ("Begärt av
…", collapsed as "och N till" when there are several), and the undo steps carry the same
words. Presence and the team chat have no operations: you cannot see who is online or read or
post in the chat.

"This project" and "this clip": Flimmer has no documents, so `GET /api/v1/projects` marks the project
in the frontmost project window with `"frontmost": true` (as Jämmer marks its frontmost document),
and `GET /api/v1/status` has `selection`: the audio clip selected on the timeline (`audioClip`), the
selected canvas nodes (`nodeIds`) and the scene (`sceneId`). Both are read-only.

## Background

Flimmer keeps its projects either on this Mac, in an embedded helper that it starts itself
(`mode: "local"`, no account and no sign-in), or on a Flimmer server the user signs in to
(`mode: "server"`). Neither is your route: do not call the helper or the server directly (the
helper answers nobody but Flimmer). This local API goes through the app, so you see what the
user sees, use their session, and your canvas edits land in their undo history.

## Report the result

When you are done, tell the user in one or two lines what you looked at and what you changed
(project, notes added or edited, shots updated), and that canvas edits can be undone with ⌘Z
while the canvas is in front.
