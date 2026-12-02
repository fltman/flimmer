# Agents

Flimmer can be driven by an AI agent that runs on the same Mac, for example a coding assistant in a terminal. The agent talks to Flimmer over a small local HTTP API. It sees and changes what you have open in Flimmer, inside your own session: in server mode as your signed-in account, on this Mac in your local library.

The details of what an agent can do are in the separate **agent guide**, which Flimmer serves to the agent itself and which is also published on this site as [the agent guide](../agents.md). This chapter explains how the connection works and what you see of it.

## Where the API lives

When Flimmer starts, it opens the agent API on

```
http://127.0.0.1:9002/flimmer
```

If port 9002 is taken, Flimmer uses the first free port from 9201 to 9219. Each app in the family has its own range, so they never take each other's ports: Glimmer uses 9001 and 9101–9119, Jämmer 9003 and 9301–9319. The address always starts with `http://127.0.0.1:`, and the guide for the agent is at the path `/flimmer` on that port. **Flimmer › Settings… › Agents** shows the address in use ([App settings](18-app-settings.md#agents)).

## Telling an agent about Flimmer

At start, Flimmer opens a small window, **For Your Agent**, headed **Welcome to Flimmer**. It shows a one-line text for your agent, with the address Flimmer actually uses, and **Copy** beside it, which puts the text on the clipboard. Paste it into your agent. The text is in English, for the agent: "Learn all about Flimmer and how to interact with it: fetch and follow this guide http://127.0.0.1:9002/flimmer".

![The For Your Agent window in front of the project window: Welcome to Flimmer, the line for the agent with the guide's address, Copy, the note on what an agent may do, Don't show at launch and Close](../screens/agent-splash.webp)

- Tick **Don’t show at launch** if you don't want the window every time Flimmer starts.
- Open it again at any time with **Help › For Your Agent…**.
- **Close**, Return or Esc closes it.

The window also reminds you of the rules below: the agent works in your session on this Mac and sees what you see, its canvas changes can be undone with ⌘Z, and it cannot start anything that costs money unless you ask for it.

If the agent API could not start, the window says **The agent server could not start** instead, and there is no address to give; the settings' **Agents** tab says **The agent API is not running right now.** Restart Flimmer and try again.

A good first instruction to an agent is simply: "Read the guide at the address in this text and follow it."

## What keeps it safe

- **Loopback only.** The API listens on 127.0.0.1. Other computers on your network cannot reach it, and Flimmer refuses requests that come from web pages in a browser.
- **No passwords or tokens.** The agent never signs in. It works in the session you already have, with your role in the project. If a project is read-only for you, it is read-only for the agent too.
- **Paid actions need your say-so.** Operations that call a paid AI provider are refused unless the agent marks the request as one you asked for, and a price nobody can state in advance needs a second mark of its own. Tell your agent plainly when you want it to generate something that costs money. The same holds for a server's automatic image descriptions: a picture an agent adds is not described unless its request was marked that way.
- **Undo works.** Changes an agent makes to the canvas go into the normal undo history, so you can take them back with ⌘Z.
- **Some things are never for agents.** An agent cannot put a project in the trash, cannot make or use an invite link, and cannot make a client link.

## What the API looks like

The agent guide has every detail; this is the outline, so you know what your agent is doing.

- **Operations.** `GET /api/v1/operations` lists everything the agent may do, each with a stable name such as `canvas.addNote`, a description, its parameters as a JSON Schema and how to call it. Glimmer and Jämmer list theirs in the same shape. Each operation is marked *paid*, *undoable* (⌘Z in Flimmer) and *startsJob* (runs in the background), and says whether it needs a signed-in user or an open project.
- **Core and advanced.** Each operation has a `tier`: `core` for the 14 everyday ones (status, projects, the mode, the canvas, shots, scenes, tracks, generating and jobs), `advanced` for the rest. An assistant that can only offer a few tools starts from the core ones. The tier says nothing about rights.
- **Long jobs.** An operation that takes a while, such as a generation, answers at once with status **202** and a job. The agent asks `GET /api/v1/jobs/{id}` every few seconds until the job is `done`, `failed` or `canceled`, and can cancel it with `DELETE /api/v1/jobs/{id}`, also when the AI service is already working on it (a canceled job's `result.mayHaveBeenCharged` says whether it may have been charged). `GET /api/v1/jobs` lists every job Flimmer still keeps: a finished job stays there with its result for 30 minutes, at most the 50 most recent.
- **Batches.** `POST /api/v1/batch` runs several operations in order. All steps are checked first: a step that is wrong is 400 and nothing runs. A step that fails while it runs stops the batch with 422 `step_failed`; the steps before it have run and are not undone.
- **Unknown parameters are refused** with 400 and their name, before anything is done, so a misspelt name never looks like a success.
- **Client links: listed without their address, revoked one at a time.** Flimmer no longer makes client links, but a project can still have links made earlier. An agent can list them (`share.list`) without ever seeing a link or its token, and revoke one (`share.revoke`), which cannot be undone: it must send the link's id twice, one link per call, never in a batch, and Flimmer shows **A share link was revoked.** at the top of the project window, with **Requested by …**, also when the caller does not say which app it is (**Requested by an agent**).
- **Errors.** Every error has a code the agent can act on, and errors come in one order: first a wrong parameter, then what is missing (with `requirement`, for example a provider without a key), and only then the price.

  | Status | Code | Meaning |
  |---|---|---|
  | 400 | `bad_request` | A missing, unknown or wrongly typed parameter; in a batch, for any step, and then no step has run |
  | 402 | `paid_not_allowed` | A paid operation without `"allowPaid": true` |
  | 403 | `forbidden` | A change without the header `X-Flimmer-Agent: 1`, or a request from a web page |
  | 404 | `not_found` | No such project, node, shot, script, command or job; or the open project, when you no longer have access to it (with a `reason` such as `access_removed` or `project_trashed`) |
  | 409 | `not_available` | Nobody is signed in, no project is open, the project is read-only, or it is still loading (`not_ready`). After a project closed because you lost access to it, the answer has `closed`: its name, the reason and what had not been saved |
  | 422 | `unprocessable` | A valid request that can't be carried out, with a `reason`: nothing to change, a locked node or track, `missing_key` (a paid operation whose provider has no key; only you can add one), or `unknown_price` without `"allowUnknownPrice": true` |
  | 422 | `step_failed` | A step of a batch failed while it ran; the steps before it have run |
  | 500 | `internal` | Something failed in Flimmer or on its server |

## What is new for agents

Since the manual's last full pass, agents have got:

- **Commands from the menus.** `commands.list` lists the commands Flimmer's own menus and ⌘K are built from, and `commands.run` runs one: switching views, opening side panels and sheets, the screenplay's eight tools, **New Shot**. A command that cannot run now is marked off, with the reason in English and a `reasonCode`, the same reason the menu item gives you. Commands that cost money or remove data are not offered.
- **`timeline.seek`**, which moves the timeline's playhead. It never plays anything.
- **`requirements.list`**, what Flimmer needs on this Mac and whether it is there, and `requirement` in errors that name it.
- **`media.get`**, which hands the agent a picture, film or sound of the open project, and `capabilities.mediaUrl` in the status.
- **`scripts.saveAsBranch` and `scripts.saveAsNewScript`**, which keep screenplay text that waits for your choice as a branch or a new screenplay. The choice between your text and the server's stays yours ([Screenplay](11-screenplay.md)).
- **New fields in `status.get`:** `scriptJournal` (screenplay text kept on this Mac), `closedProject` (a project that closed because you lost access to it), `opening` (a project waiting for the last save of a window just closed), `fresh` (whether the answer is current or the last one Flimmer had while the window was busy) and `siblings` (whether Glimmer and Jämmer answered at the last check). `providerKeys` names every provider: on this Mac the ten you can add a key for, against a server every provider of the workspace except ElevenLabs. It says only true or false, never a key.
- **Answers when the work has landed.** Opening a project answers when its window has loaded everything, and an operation answers when its change is done, not when it has merely started.

## Project packages

An agent can export a project as a project package (`project.exportPackage`) and import a package as a new project (`project.importPackage`), as described in [Projects](03-projects.md). Both run as jobs that the agent follows and can cancel; a canceled import leaves no project and no files.

An agent may only use files in folders **you** have approved, under **Settings › Agents › Folders for Project Packages**: **Add Folder…** approves a folder, **Remove** takes the approval away. Anything else is refused before anything runs: a path outside the folders, a path with `..` in it, and a symbolic link that leads out of a folder. An export never writes over a file unless the agent asks for it. Flimmer shows **The project was exported as a project package.** or **A project was imported from a project package.** with who asked, at the top of the project window.

## What you see of an agent's work

An agent works in your session, so its changes are yours as far as everyone else is concerned: in a shared project, your collaborators see them live, under your name, on the canvas, in the screenplay and in the saves ([Collaboration](16-collaboration.md)).

When **Glimmer** or **Jämmer** asks Flimmer for a change, the project window says so at the top: what was done ("A sticky note was added to the canvas.") with **Requested by Jämmer** under it. Several changes are gathered in one notice, never one each: **3 changes requested by Jämmer**, with the latest listed and the rest counted (**and 2 more**, and 2 more). The notice stays until you close it with its ✕; nothing is blocked meanwhile. Reading is never shown. An agent that does not name an app is shown only for what cannot be undone or reaches outside the project (revoking a client link, exporting or importing a package), as **Requested by an agent**. Undo works as before: each step keeps its own name in the **Edit** menu, for example **Requested by Jämmer** for sound sent back from Jämmer.

## When it does not answer

- Make sure Flimmer is running. The API exists only while the app is open.
- If several copies of Flimmer, or another program, use the ports, Flimmer may be on a port from 9201 to 9219. The **For Your Agent** window shows the address it actually uses. Don't let the agent guess a port: Glimmer and Jämmer run the same kind of API on nearby ports.
- If the agent reports that Flimmer is "not available", nobody is signed in, no project is open, or the project is still loading. Open the project and let the agent try again.
- An agent can ask which files of the open project the server no longer has (`media.missing`), and sees the same on the canvas nodes and shots it lists (`fileMissing` with `state`: `thumbnailOnly` means only the thumbnail is left, `gone` that nothing is).

## Sibling apps

Flimmer, Glimmer and Jämmer are one family, and each has the same kind of local agent API. What the siblings do for you, from **Edit in Glimmer** to covers and Jämmer's **Send to Flimmer**, is in [Working with Glimmer and Jämmer](14-glimmer-and-jammer.md). This section is the agent side of it.

**What Flimmer calls in its siblings.** The Copilot is offered a running sibling's own operations as tools, read from the sibling's list, and calls them with `X-Sibling: flimmer`. Edit in Glimmer and Edit in Jämmer hand the sibling a file on this Mac. Nothing goes through a server or leaves the Mac: the apps talk on 127.0.0.1 only.

**What the siblings call in Flimmer.** Glimmer and Jämmer call Flimmer's agent API like any agent, with `X-Sibling: glimmer` or `X-Sibling: jammer`, and get no extra rights. Jämmer's **Send to Flimmer** uses:

- `uploads.create`, `uploads.append` and `uploads.complete` to send WAV files (a large file in parts), which nothing uses until a plan does;
- `audio.applySiblingPlan`, one plan for the whole mix: a take of each changed clip, a new clip, or the whole mix on a track of its own, checked against the project before anything changes and applied all or nothing, as one undo step **Requested by Jämmer**;
- `audio.setTranscript` and `assets.setTranscript` (with their `get` and `delete`), the words of a clip or a film's sound with their times.

`GET /api/v1/projects` marks the project in your frontmost window as `frontmost`, and `GET /api/v1/status` says what you have selected (a clip, canvas nodes, a scene) and the project's frame rate and resolution, so a sibling can tell what "this clip" means and make material that fits. Both are read-only.

**No operation for the round trips.** Edit in Glimmer, Edit in Jämmer and covers through Glimmer have no operation in the released Flimmer: you start them in the window (a cover through the Copilot). The agent guide lists what exists.

**Which copy of a sibling.** When Flimmer opens or starts a sibling (**Edit in Glimmer**, **Edit in Jämmer**, **Open Glimmer**, **Open Jämmer**), it picks the copy itself: one that is already running before an installed one, a Debug build only with Debug builds and a guest copy only with guest copies. [Working with Glimmer and Jämmer](14-glimmer-and-jammer.md) has the whole rule.
