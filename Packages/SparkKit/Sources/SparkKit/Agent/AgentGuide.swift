import Foundation

/// The agent guide served at `GET /flimmer`. The operations section is generated from the
/// registry the router uses, so it lists exactly what works.
public enum AgentGuide {
    public static func markdown(baseURL: String, operations: [AgentOperation] = AgentOperations.offered(),
                                build: Requirements.Build = .current) -> String {
        let h = AgentSecurity.agentHeader
        var out = /* i18n:ok: the agent API's own English, never shown in Flimmer */ """
        # Flimmer agent guide

        > Local API of the Flimmer app on this Mac: \(baseURL) (version 1, under `/api/v1/`).
        > Plain HTTP on 127.0.0.1 only. JSON in, JSON out. Follow this guide step by step.

        Flimmer is a native macOS app for AI film production. A project has a canvas (an infinite
        board of images, videos, sticky notes and frames), a storyboard, a shot list, a timeline,
        a screenplay editor and production planning (schedule, call sheets). This API lets you, an
        agent running on the same Mac, see and change what the user has open in Flimmer, inside the
        user's own signed-in session: you never sign in and you never handle a password or token.

        ## Rules

        1. **Every POST, PATCH and DELETE must send the header `\(h): 1`.** Without it you get 403.
        2. Call the API at `\(baseURL)` exactly (Host `127.0.0.1` or `localhost` with this port). Never send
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
           curl -s \(baseURL)/api/v1/status
           ```
           Verify: `app.name` is `"Flimmer"`. Always check this before you send any change: sibling apps
           (Glimmer, Jämmer) run the same kind of API on nearby ports, and a guessed port may reach one of them.
           Then verify `"signedIn": true`. If it is false, ask the user to sign in to Flimmer and stop.
        2. List the projects of the open workspace.
           ```sh
           curl -s \(baseURL)/api/v1/projects
           ```
           Verify: a `projects` array. Pick the `id` of the project the user means.
        3. Open that project in the Flimmer window.
           ```sh
           curl -s -X POST -H '\(h): 1' \(baseURL)/api/v1/projects/PROJECT_ID/open
           ```
           Verify: `project.name` is the one you meant.
        4. Put a sticky note on its canvas.
           ```sh
           curl -s -X POST -H '\(h): 1' -H 'Content-Type: application/json' \\
             -d '{"text":"Hello from your agent"}' \(baseURL)/api/v1/canvas/notes
           ```
           Verify: the response has `node.id` and an `undo` request. The note is on the user's screen.
        5. Take it away again (or leave it, if the user wants it).
           ```sh
           curl -s -X DELETE -H '\(h): 1' \(baseURL)/api/v1/canvas/nodes/NODE_ID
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
        - Cancel with `DELETE /api/v1/jobs/{id}` (with the `\(h): 1` header); it answers the job with status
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
        | 403 | `forbidden` | Missing `\(h): 1`, wrong Host, or an `Origin` header. |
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

        Each operation has a `tier`: `"core"` for the \(operations.filter { $0.tier == .core }.count) everyday ones, `"advanced"` for
        the rest. An assistant that can offer only a few tools (Flimmer's own Copilot takes at most 64
        sibling tools per request, from every app together) starts from the core operations and adds
        the advanced ones only when the task needs them. The tier says nothing about rights: every
        operation works the same way.
        Core: \(operations.filter { $0.tier == .core }.map { "`\($0.name)`" }.joined(separator: ", ")).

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
          {"completed":[],"error":{"code":"bad_request","message":"Step 1: unknown parameter \\\"txt\\\" … Nothing was run.","step":1}}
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


        """
        out += Requirements.guideSection(build)
        out += serverQuickStart
        out += ServerGuide.agentSection
        out += /* i18n:ok: the agent API's own English, never shown in Flimmer */ """
        ## Operations


        """
        for op in operations { out += section(op, baseURL: baseURL) }
        out += /* i18n:ok: the agent API's own English, never shown in Flimmer */ """
        ## Commands

        `GET /api/v1/commands` lists commands from Flimmer's own command catalogue, the one its menus and
        ⌘K palette are built from: switching views, opening side panels and tool sheets, zooming the canvas.
        Run one with `POST /api/v1/commands/{name}`. Commands that cost money or remove data are not
        offered; the listing names them under `excluded`, with the reason.

        ## Sibling apps

        Glimmer and Jämmer call this API exactly as you do: with `\(h): 1`, without `Origin`, and with
        `X-Sibling: <their slug>` (for example `X-Sibling: jammer`). Flimmer logs that header and shows the user every change asked for with it (\"Requested by …\"); it grants no
        extra rights. Flimmer in turn calls its siblings the same way and sends `X-Sibling: flimmer`.

        **`X-Sibling` is only a name.** It sets the words \"Requested by …\" in Flimmer's window and in the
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

        """
        return out
    }

    /// "Set up a Flimmer server (quick start)": the public server repository's README quick start,
    /// step by step for an agent, with how the app connects and local mode as the alternative. The
    /// versions come from the register (`ServerGuide.values`), as in the long guide after it.
    static var serverQuickStart: String {
        let values = ServerGuide.values
        let node = values["NODE_VERSION"] ?? "", ffmpeg = values["FFMPEG_MIN"] ?? ""
        return /* i18n:ok: the agent API's own English, never shown in Flimmer */ """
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
        | Node.js \(node) with npm (`node`) | `node --version` | `v\(node)` |
        | Docker with Docker Compose v2.24 or later, for PostgreSQL 16 (`docker-desktop` on a Mac, `docker-engine` on Linux) | `docker compose version` | `v2.24` or later |
        | ffmpeg and ffprobe \(ffmpeg) or later (`ffmpeg`), on the `PATH` or named with `FFMPEG_PATH` and `FFPROBE_PATH` | `ffmpeg -hide_banner -version \\| head -1` | `ffmpeg version 8.`… or later |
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


        """
    }

    static func section(_ op: AgentOperation, baseURL: String) -> String {
        var s = "### `\(op.name)`: `\(op.method.rawValue) \(op.path)`\n\n\(op.summary)\n\n"
        let requires = switch op.requires {
        case .nothing: "nothing"
        case .signedIn: "a signed-in user"
        case .openProject: "an open project"
        }
        s += "Tier: \(op.tier.rawValue). Requires \(requires). Paid: \(op.paid ? "**yes**" : "no"). Undoable with ⌘Z: \(op.undoable ? "yes" : "no")."
        if op.startsJob { s += " Starts a job: answers **202** with `{\"job\": …}`; poll `GET /api/v1/jobs/{id}`." }
        s += "\n\n"
        if op.params.isEmpty {
            s += "No parameters.\n\n"
        } else {
            s += "| Parameter | In | Type | Required | Description |\n|---|---|---|---|---|\n"
            for p in op.params {
                s += "| `\(p.name)` | \(p.location.rawValue) | \(p.kind.typeName) | \(p.required ? "yes" : "no") | \(p.description) |\n"
            }
            s += "\n"
        }
        if op.paid { s += "**Costs money. Only with the user's explicit request for this generation.**\n\n" }
        s += "```sh\n\(curl(op, baseURL: baseURL))\n```\n\n"
        // Examples are written for the default port; show the one actually in use.
        let port = URL(string: baseURL)?.port.map(String.init) ?? "\(AgentPortPlan.defaultPorts[0])"
        let response = pretty(op.example.response).replacingOccurrences(of: "\(AgentPortPlan.defaultPorts[0])", with: port)
        s += "Response\(op.startsJob ? " (202)" : ""):\n\n```\(op.returnsMarkdown ? "markdown" : "json")\n\(response)\n```\n\n"
        let errors = commonErrors(op) + op.errors
        if !errors.isEmpty { s += "Errors: " + errors.joined(separator: " ") + "\n\n" }
        return s
    }

    static func curl(_ op: AgentOperation, baseURL: String) -> String {
        let url = baseURL + op.example.path
        guard op.method != .GET else { return "curl -s '\(url)'" }
        var parts = ["curl -s -X \(op.method.rawValue) -H '\(AgentSecurity.agentHeader): 1'"]
        if let body = op.example.body {
            parts.append("-H 'Content-Type: application/json' -d '\(compact(body))'")
        }
        parts.append("'\(url)'")
        return parts.joined(separator: " ")
    }

    private static func commonErrors(_ op: AgentOperation) -> [String] {
        var errors: [String] = []
        if AgentSecurity.mutatingMethods.contains(op.method.rawValue) { errors.append("403 `forbidden` without `\(AgentSecurity.agentHeader): 1`.") }
        if op.paid { errors.append("402 `paid_not_allowed` without `\"allowPaid\": true`.") }
        switch op.requires {
        case .nothing: break
        case .signedIn: errors.append("409 `not_available` when nobody is signed in.")
        case .openProject: errors.append("409 `not_available` when nobody is signed in or no project is open.")
        }
        if !op.params.isEmpty { errors.append("400 `bad_request` for a missing, unknown or wrongly typed parameter.") }
        return errors
    }

    /// One line, as typed after `-d`.
    static func compact(_ json: String) -> String {
        json.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined()
    }

    static func pretty(_ json: String) -> String {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(compact(json).utf8)) else { return json }
        return String(decoding: AgentHTTPResponse.encodeJSON(value), as: UTF8.self).trimmingCharacters(in: .newlines)
    }
}
