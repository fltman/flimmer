# Troubleshooting

Each section starts with the message as Flimmer shows it. The first sections are about a Flimmer server; with **Work on This Mac**, see [Working on this Mac](#working-on-this-mac) further down.

## The server cannot be reached

**Could not reach the server. Check the network and the server address, and that your own Flimmer server is running.**

On the sign-in card, the link **Running Your Own Server** under the message opens [Running your own server](15-running-the-server.md).

1. Check that the server is running: in its terminal you should see it listening on port 3001, and `curl http://localhost:3001/health` should answer. If the server stops at once with a message about missing variables, its `.env` lacks `DATABASE_URL`, `JWT_SECRET` or `JWT_REFRESH_SECRET`, still has placeholder secrets, or sets `SMTP_HOST` without `SMTP_FROM`.
2. Check that the database answers: `curl http://localhost:3001/health/ready` says `{"db":"ok"}`. With the bundled database, `docker compose ps` in the server's folder should list `postgres` as running.
3. Check the address. On the sign-in card, look at **Server Address**; signed in, see **Flimmer › Settings… › Server**. It must include `http://` and the port, for example `http://localhost:3001`.
4. For a server on another computer, check that you can reach it from your Mac, for example by opening the address in a browser.

## The address is not a Flimmer server

**The address answers but does not seem to be a Flimmer server. Check the server address.**

Something answers at the address, but not a Flimmer server: often another web server or app on the same port, or a typo in the port. Correct **Server Address** and try again.

Related messages: **No network connection. Check the network and try again.**, **The server did not answer in time. Try again.**, **The server answered with an error. Try again in a while.**.

**The server redirected to another address (…). The login was not sent there.**: Flimmer never sends your sign-in anywhere but to the server you chose. Check the address (for example `https://` instead of `http://`), and ask whoever runs the server whether it has moved.

## The server is too old

**The server runs Flimmer …, but the app needs at least 1.0.0. Update your server.**

**The server is too old: it states no version, and the app needs Flimmer server 1.0.0 or later. Update your server.**

Flimmer reads the server's version when you sign in or create an account, and when it starts while you are signed in. On the sign-in card the message stops the sign-in; at launch it is an orange banner at the top of the window, which **✕** closes. Update the server ([Updating the server](15-running-the-server.md#updating-the-server)), restart it, and check that `curl http://localhost:3001/health` shows `"version":"1.0.0"` or later.

## You only have read access

**You have read-only access to this project.**

Your role in the project is **Viewer**, and the server refused a change. Viewers can read, comment, resolve comments and chat, but not edit, generate, upload or run AI tools ([Collaboration](16-collaboration.md)). Ask the project's owner to make you **Editor**. If your role was changed while the project was open, close and open the project again so that Flimmer's menus match it.

Related messages:

- **Only an admin or owner of the workspace can do this.** Workspace settings, API keys, models and workspace members ([Workspace and account](17-workspace-and-account.md)).
- **Only the project’s owner can do this.** Adding and removing project members.
- **You are no longer a member here. Ask an owner for access and reload.** An older server's words; a newer server closes the project (below).

## You no longer have access to the project

When you are taken out of a project, or it is put in the trash, while you have it open, the window closes at once with the notice **The Project Was Closed**:

- **You no longer have access to the project “Filmen”. Anna removed you from it.** **The project’s owner can add you again.**
- **You no longer have access to the project “Filmen”: it is in the trash, or you have been removed from it.** when the server only answered "not found" (a server answers somebody outside a project exactly as for a project that does not exist). If the reason arrives afterwards, the notice changes its words.

Before the notice comes, Flimmer stops sending, keeps the canvas changes and screenplay text the server had not taken on this Mac, and waits for a save already on its way. The notice lists what had not been saved and offers **Export the Changes…**, **Export the Screenplay…** when screenplay text had not been sent, and **Close** (the default). After **Close**, the project list offers what is kept ([A project with waiting changes is gone](#a-project-with-waiting-changes-is-gone)).

## Text in the screenplay that was not saved

Everything you type in **Screenplay** is written to this Mac's disk before it is sent, and stays there until the server has stored it ([Screenplay](11-screenplay.md#saving-and-undo)). A crash, quitting, closing the window offline, or losing the connection takes at most the last quarter of a second of typing.

- **When you open the project again**, Flimmer sends what waited and says so: **3 paragraphs of text in the screenplay "Filmen" that had not been saved last time have been sent.** with **Show**. In Manus the band is **Your text that had not been saved has been sent now.**
- **If someone changed the same lines meanwhile**, nothing is written over. What did not collide is merged in, and Manus says **The screenplay changed while your text waited (2 places).** Click **Show…** for the sheet **Your Text and the Server’s**, and choose **Keep Mine** or **Keep the Server’s** for each place, or **Save My Text as a Branch…**. **Later** leaves it all on this Mac.
- **If the screenplay was replaced on the server** (a version restored, a branch switched or merged, the AI writer or an import), your text is never merged into it: **The screenplay was replaced on the server … while your text waited.** The same sheet then also offers **Put My Text Back** and **Discard My Text…**.
- **If the screenplay was deleted**, the sheet **The Screenplay Is No Longer There** offers **Save as New Screenplay…**.
- **If you can only read it now**, or **the change is too large to send at once**, the text stays on this Mac and Manus says so.
- **Every one of these bands and sheets has Exportera…** (Export…), which saves your text as a Fountain file and keeps it on this Mac too.
- **If the project is gone** (in the trash, or you were taken out of it), see the next section.
- **Signing out** with text waiting asks one question for the canvas and the screenplays: **Changes in 2 projects have not been saved on the server.** **Keep** (the default and Esc) sends them after you sign in again as the same user; **Discard** lets them go.

A save or branch from the sheet lets your text go on this Mac only after it has been read back from the server; if that fails, the sheet says **The saved text did not read back the same. Your text is still on this Mac.** Another user on the same Mac never sees your text. With Work on This Mac, text the helper has stored stays on this Mac a minute more, and the next open checks that the helper has it.

## A project with waiting changes is gone

When the server no longer has a project for you (it was put in the trash, or you were removed) while changes for it are kept on this Mac, the project list says so, for example **Canvas changes are waiting on this Mac for 1 project the server no longer has.** **Show…** asks what to do:

- **Save as New Project** makes a new project, **”…” (recovered)**, in the same workspace, with the project's whole canvas, your changes on top, and every screenplay whose text waited. Each part is read back from the server before it is let go on this Mac.
- **Export…** saves the canvas and changes in a file you choose (and each screenplay as Fountain), and keeps them on this Mac.
- **Cancel** (also Esc) keeps them, for example until the project has been restored from the trash: then they are sent the next time you open it.

Nothing is chosen for you, and Return chooses nothing.

## Working offline

When the server stops answering, the canvas's and the screenplay's status say **Connecting…** within a few seconds, even when the connection itself has not closed, and go back to live by themselves when the server answers again.

If the server goes away while you are working, Flimmer switches to its **offline copy** and says **Offline – showing the last saved state** in the sidebar, on the start page and in the project window's subtitle.

- You can browse the project list and open projects you have opened before, as they were last saved on this Mac. Everything is **read-only** meanwhile, and the prompt bar is hidden.
- When the connection is back, Flimmer leaves offline mode by itself.
- Canvas changes the server did not take stay in the window, and the subtitle says **Not saved: …**. Flimmer sends them again every two seconds. They are also kept on this Mac until the server confirms them ([The canvas](04-canvas.md)), so quitting does not ask about them: Flimmer sends them one last time, waits at most 8 seconds, and sends the rest when you open the project next time. Only when they could not be written on this Mac either (a full disk, for example) does the quit question name them.
- **Leaving a project** (closing its window, opening another project, switching workspace, signing out, switching between Work on This Mac and a server) first saves its canvas changes, waiting at most 8 seconds. If the server does not take them, Flimmer asks **The changes could not be saved**: **Try Again** (the default), **Cancel** (also Esc) stays in the project, **Close Anyway** goes on, and the changes are kept on this Mac and sent when the project opens again. If they could not be kept on this Mac either, the question says so and has **Export the Changes…**, and the project closes only when that file has been written and read back.
- **Waiting for the previous save to finish…** when you open a project: you closed one of its windows while its last save was on its way, and Flimmer waits for the server's answer before it reads the canvas. **Stop** opens the project at once; nothing is lost.

The offline copy helps only during a session. If the server cannot be reached when Flimmer starts, you get the sign-in card with the message above. The copy lives in `~/Library/Containers/com.brattoo.flimmer/Data/Library/Application Support/com.brattoo.flimmer/OfflineCache/`, one folder per server and account, with only the project list, structures and canvases (never passwords, tokens or keys). It is at most 96 MB, left out of Time Machine, and deleted when you sign out.

## The session has expired

**The session has expired. Sign in again.**

Flimmer renews your sign-in by itself. When that fails, for example because the server's sign-in secrets have changed, you are returned to the sign-in card. Sign in again; nothing saved on the server is lost, and changes kept on this Mac are sent when you open the project after signing in with the same account.

**Wrong email or password.** means just that. Use **Forgot Your Password?** ([Running your own server](15-running-the-server.md#forgotten-password)).

**Too many attempts. Wait a while and try again.** on the sign-in card: the server allows 20 wrong sign-ins in 15 minutes for one address from one computer, and 50 from one computer. Wait, and check the password.

## An API key is missing or invalid

Where a key goes, and which provider does what, is in [AI services, keys and costs](07-ai-services-keys-and-costs.md).

- **This needs a key from …**, instead of the price question, with **Add the Key…**: Flimmer works on this Mac and you have not added that provider's key. Nothing was sent. The button opens **Settings › Way of Working › AI Keys** at the provider's row.
- **This needs a key from …** against a server: neither the workspace nor the server has a key for that provider, so nothing was sent. A workspace owner or administrator gets **Add API Key…**, which opens **Workspace Settings → API Keys**; anyone else reads **Ask the workspace’s owner to add a key**. For text features the message says which service the workspace's text model is at; a workspace key for that service, or the server's own, covers it. Flimmer asks the server again each time, so a key that was just added counts at once.
- **The … key is missing. Add it under …**: the server's own answer, naming where the key goes.
- **The … key is invalid.**: the provider rejected the key. Paste a new one.
- **The credits at the provider have run out.** or **The budget or the quota is used up.**: top up or raise the limit with that provider.
- **No voices in Voice-over:** voices need your own ElevenLabs key with Work on This Mac; a server offers none ([Audio tools](13-audio-tools.md)).

## Rate limits

**Too many requests right now. Wait a moment and try again.**

The AI provider is limiting how fast you may send. Wait a minute, or pause the queue and let running jobs finish. Flimmer already runs at most two images and one video at a time.

## A generation never finishes

**The server has not answered for 2 minutes, so Flimmer stopped waiting for this generation. It may still finish on the server and cost money.**

When the server stops answering altogether, Flimmer waits 2 minutes and then stops waiting for the generation with the message above. The generation may still finish on the server, and the provider may still charge for it. A long generation is not cut short: while it runs the server keeps answering, and a job the server keeps calling running fails only after 15 minutes, with **Timed out: no answer from the server**. Check the server's terminal for errors from the provider. If Flimmer was quit while a job was running, it picks the job up again when you return within 15 minutes.

## Play starts a moment late with Bluetooth headphones

With Bluetooth headphones that have gone to sleep, play on the timeline can take about a quarter of a second to start when a sound clip is under the playhead, because Flimmer waits for the headphones so that sound and picture start together.

## The sibling apps

- **No Edit in Glimmer or Edit in Jämmer in the menus, or no Glimmer is not running / Jämmer is not running in the Copilot.** Flimmer doesn't find the sibling on this Mac. Install it, or open it once from where it is so that macOS knows about it.
- **Jämmer / Glimmer is not running.** Click **Open Jämmer** or **Open Glimmer** in the Copilot panel, or open the app yourself, and send the message again. If the sibling is running, it was too busy to answer even the second time (Flimmer waits up to about four seconds in all): wait until it has finished, and try again.
- **Could not reach the sibling app: …** or **Unexpected answer from the sibling app: …**: the sibling quit or was restarted during the call. Flimmer looks for it again on the next call; run the card again.
- **The tools from … number N together, but Copilot takes at most 64 per question. The question was not sent. Ask about one app at a time.**: ask for one app at a time.
- **The wrong copy of a sibling opens, or none does.** Flimmer prefers a running copy, then the highest build. Quit the copy you don't want, or delete old builds. Flimmer pairs only with the same kind of build: the released app with released siblings, a Debug build with Debug builds, and a **guest copy** (a Debug build copied for a test, `com.brattoo.flimmer.debug.guest`) only with guest copies of Glimmer and Jämmer. A copy of another kind is never chosen, also when it is the only one running ([Working with Glimmer and Jämmer](14-glimmer-and-jammer.md#which-copy-flimmer-opens)).

## Linked edits (Gl, Jä, Ps)

A picture opened with **Edit in Glimmer** or **Edit in Photoshop**, and a clip opened with **Edit in Jämmer**, carry a small badge while they are linked: purple **Gl**, **Jä**, blue **Ps**.

- **A save in the other app doesn't come back.** Check that the badge is still there: the link ends when you choose **Stop Editing in …** or **Disconnect from Photoshop**, delete the picture or clip, or close the project. Open it again with **Edit in …**. A save made while the link was gone is kept ([Edits that never came back](#edits-that-never-came-back)).
- **The image could not be read** (**The image could not be read**), or the take comes back as **the sound could not be read**: the other app was still writing the file. Save once more there.
- **Couldn’t open the image in Glimmer. …** / **Couldn’t open the sound in Jämmer. …**: the sibling did not take the file. Check that it runs, and that it is the same kind of build as Flimmer (above).
- **Edit in Jämmer is grayed out**: the clip is on a locked track. Unlock the track.
- **⌘Z took back an image version or a take**: each save is one undo step on the canvas or the timeline, and its upload goes to the server's trash. ⇧⌘Z brings it back.

## Edits that never came back

A save in Glimmer, Jämmer or Photoshop reaches Flimmer only while the link is live. The bar **An edit in … never came back to Flimmer** and the list under **File › Edits That Did Not Come Back…** are described in [Working with Glimmer and Jämmer](14-glimmer-and-jammer.md#edits-that-never-came-back). Behind them:

- **Where the working copies are.** In Flimmer's own folder: `~/Library/Containers/com.brattoo.flimmer/Data/Library/Application Support/Flimmer/LinkedEdits`. Beside each copy Flimmer keeps a small record: which project and picture or clip it belongs to, which app it was opened in, the original's name, and a fingerprint of the content that last came back. The record is never sent anywhere and holds no addresses or sign-in details.
- **What counts as not having come back.** The file's content is compared with what the last upload was made from, not its date. A copy that differs is kept until you decide, however old it is. A copy that holds nothing Flimmer doesn't already have is removed when Flimmer starts, once it has not changed for a week.
- **A save that was on its way** when you closed the project or stopped the link is finished anyway: the new image version or take is made, and the copy is not listed. While the upload runs, the copy is not listed at all.
- **If Flimmer quit in the middle of an upload**, it cannot know whether the server got the file. Before every upload it notes in the copy's record what it sends, and the next time you open the project it asks the server (by downloading the few things the upload could have become and comparing them with the file; this costs nothing):
  - it arrived and is in place: the copy is removed, and nothing is listed;
  - it did not arrive: the copy is listed with **Fetch In**;
  - it arrived but was never finished: **The upload was interrupted: the sound is on the server but not in its place. Fetch In puts it right, without another copy.** (for a picture, **… the version is on the server but not shown on the canvas …**);
  - something may be it but cannot be compared (the server converts AIFF and FLAC takes to WAV): **The upload was interrupted and may already have arrived as ”…”. Compare before you fetch it in.**, and **Fetch In** asks first (**Fetch In “…” Anyway?**), since you may get two alike;
  - the server could not be asked: **The upload was interrupted. Flimmer has not been able to ask the server whether it already arrived.**, and **Fetch In** asks the server again first.
- **What the check cannot detect:** a take in AIFF or FLAC is only "may be it", by its name; a picture whose file reached the server but whose version was never recorded is listed as not arrived (**Fetch In** then uploads it once more, and the first upload stays unused in the library); and a picture save that lands after you opened the project again is recorded in **Versioner…** while the canvas you see may still show the earlier picture.

## A file is not on the server any more

A picture or film marked **The original is gone** is one whose original file the server has lost while its thumbnail remains. Flimmer shows the thumbnail with that mark on the canvas, in the lightbox, in the asset library, on shots and takes and on the timeline. Where the thumbnail is gone too, a placeholder says **The file is no longer on the server**. When a node is small on screen, the mark is the warning sign ⚠︎ alone; hold the pointer over the node for the whole message. The lightbox and the timeline preview say so instead of playing a black picture.

In the project list, a project with such files has a small warning mark with the number of files. Click it, or choose **Missing Files…** in the project's right-click menu, for the list **Files that are no longer on the server**, grouped by where each file is used. **Copy List** puts it on the clipboard. Every export says so before it is made, with how many files are missing and in which shots: **Export Anyway** goes on, **Cancel** makes nothing. The render sheet names the affected shots; they are black in the film.

Flimmer cannot fetch the file back, and nothing is deleted because of the mark. Generate the picture or film again, or replace the file with a new upload. Whoever runs the server can put the files back from a backup ([Finding media files that are missing](15-running-the-server.md#finding-media-files-that-are-missing)); the marks then go away by themselves.

## Pictures are gray and films do not play after the server moved

Update Flimmer and the server. Older versions stored some media addresses with the server's old address in front. Current versions read those addresses from the server you are connected to; nothing needs to be changed. If the server's host name changed and some media is still missing, give the old name to the server's `normalize:urls` script with `--also-host` ([After the server has moved](15-running-the-server.md#after-the-server-has-moved)).

## Other messages

| Message | Meaning |
|---|---|
| **Not found – it may have been deleted. Reload and try again.** | Someone else deleted it. |
| **The file is too large.** | The upload is larger than the server accepts. |
| **The file type is not supported** | The canvas accepts only the file types listed in [The canvas](04-canvas.md). The notice above the project names each file that was left out. |
| **The upload failed**, in a notice above the project | One or more dropped files were not added. The notice gives each file's name and the reason; close it with **×**. |
| **Unexpected answer from the server. Try again, or update the app if the error remains.** | The app and the server do not match. Update both. |
| **The screenplay changed while your text waited (N places).** | Your screenplay text and someone else's changes collided: see [Text in the screenplay that was not saved](#text-in-the-screenplay-that-was-not-saved). |

## ⌘Z undoes only the mode in front

Each mode has its own undo history: the canvas, the shots (the storyboard, the shot list and the timeline share one, as they show the same shots), the screenplay and **Production**. **Edit › Undo** and ⌘Z act on the mode in front and say what they will undo, for example **Undo Flytta** on the canvas. To undo something on the canvas, go back to the canvas first. A sheet with its own editor, such as an animatic, has its own history. While you type in a field, ⌘Z undoes your typing there. When **Undo** is gray, there is nothing to undo in this mode, or the project is read-only.

## Logs

Flimmer writes its log messages to the macOS unified log with the subsystem `com.brattoo.flimmer`. Open **Console**, start streaming and search for `subsystem:com.brattoo.flimmer`, or in Terminal:

```sh
log stream --predicate 'subsystem == "com.brattoo.flimmer"'
```

Most errors that come from a server are clearer in the server's own terminal output.

## Working on this Mac

These apply with **Work on This Mac**, when Flimmer runs without a server ([Working on this Mac](22-working-on-this-mac.md)).

While Flimmer starts its own helper it shows **Starting Flimmer** and **Opening the projects on this Mac…**. When the helper does not start, **Flimmer could not start** appears instead of the project browser:

- **Another Flimmer is already using the projects on this Mac. Quit it and try again.** Only one copy of Flimmer can have the projects open. Quit the other one, then click **Try Again**. If no other Flimmer runs, wait a few seconds: a helper left behind by a force-quit Flimmer stops by itself.
- **The local server did not start. Try again, or restart Flimmer.** Click **Try Again**; if it keeps happening, quit and start Flimmer again.
- **This version of Flimmer has no local server built in.** A development build without the helper. Use **Connect to a Server Instead**.

**Show Folder** on the same card opens Flimmer's folder in Finder.

**The projects need to be restored** means that the database is missing or does not open, for example after a power cut. Choose **Restore from the Latest Backup (…)**; see [Working on this Mac](22-working-on-this-mac.md). The backup brings back the database and its media. Nothing is deleted: the database that did not open is moved aside.

**Flimmer is restarting its local server. Your saved work is still there.** is a small notice when the helper stopped unexpectedly. It goes away within a few seconds.

**This needs ffmpeg** appears only in a development build of Flimmer made without ffmpeg; the Flimmer app carries its own.

**A sound file cannot be added** (**… could not be read as sound on this Mac**): the file is not sound Flimmer can read. Flimmer reads MP3, WAV, M4A, AAC, Ogg, FLAC and AIFF.

**A film or sound file is refused** (**The file is in the format "…", which the server does not open**, or **The file could not be read as film, sound or picture**): what is inside the file is not a format Flimmer reads, whatever its name says. Convert it to MP4 or MOV (film) or WAV, MP3, M4A or FLAC (sound). A file refused as damaged (**The file could not be read as a film: it is empty, cut short or not a film file**, **The file has sound but no picture**) was cut short: export or copy it again.

## Resetting Flimmer

To start from scratch on this Mac, quit Flimmer and:

1. **Settings**: in Terminal, run `defaults delete com.brattoo.flimmer`. This resets the server address, view options, recent projects and other local choices.
2. **Sign-ins and keys**: open **Keychain Access**, search for `com.brattoo.flimmer` and delete the items. There is one sign-in per server, named `tokens@<host>` (with the port, such as `tokens@localhost:3001`), one item per AI provider whose key you added on this Mac, named `local-ai-key.<provider>` (up to ten: OpenRouter, fal.ai, OpenAI, ElevenLabs, Anthropic, xAI, Google, Berget, Grunden and Hedra), one `custom-model.<id>` per custom model's key, and `settings-encryption-key`, the key Flimmer's helper encrypts its settings with on this Mac.
3. **Offline copy**: delete the `OfflineCache` folder shown above.

Projects on a server are not affected. Projects you made with **Work on This Mac** are in `~/Library/Containers/com.brattoo.flimmer/Data/Library/Application Support/Flimmer` and are not affected either; deleting that folder deletes them, their media and their backups for good.

If you build Flimmer yourself, a Debug build is a separate app, `com.brattoo.flimmer.debug`, with its own container, settings (`defaults delete com.brattoo.flimmer.debug`) and keychain items; a guest copy of it (`com.brattoo.flimmer.debug.guest`) has its own again. Resetting one never touches another.

Some things are stored only on this Mac and are lost in a reset: custom style presets and camera presets, custom structure templates for the screenplay, which breakdowns were started here (the breakdowns themselves are on the server), and your own ElevenLabs price.

## Uninstalling

1. Quit Flimmer and drag it from the Applications folder to the Bin.
2. To remove its data too, delete its container, `~/Library/Containers/com.brattoo.flimmer`, and, in **Keychain Access**, the items under `com.brattoo.flimmer` (the `tokens@<host>` sign-ins, the `local-ai-key.<provider>` and `custom-model.<id>` items, and `settings-encryption-key`). The container holds every project you made with **Work on This Mac**, with its media and backups: copy the `Flimmer` folder in it somewhere else first if you want to keep them.
3. If you used Flimmer before it was renamed from Spark, an old install also left `~/Library/Containers/se.spark.native` and keychain items named `se.spark.native`. Delete those too.
4. A server is separate, and its projects stay on it. To remove it as well, stop it, run `docker compose down` in its folder (add `-v` to delete the database and every project in it), and delete the folder.
