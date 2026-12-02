# Working with Glimmer and Jämmer

Glimmer and Jämmer are Flimmer's sibling apps: **Glimmer** edits pictures, **Jämmer** edits sound. They are separate, free apps of the same family, and each is installed on its own. Flimmer works without them; with them on the same Mac, you can:

- open a canvas image in Glimmer and get every save back as a new version ([Edit in Glimmer](#edit-in-glimmer));
- open a clip on the timeline in Jämmer and get every save back as a new take ([Edit in Jämmer](#edit-in-jammer));
- ask the Copilot to have Jämmer process a clip, or to have Glimmer make a cover for the episode ([Through the Copilot](#through-the-copilot));
- mix a film in Jämmer and send the sound back with Jämmer's own **Send to Flimmer** ([Sound back from Jämmer](#sound-back-from-jammer-sibling-plans)).

The apps talk to each other only on this Mac, on the address 127.0.0.1: nothing goes over the network between them, and nothing of the round trips costs anything unless a sibling says that an operation is paid (then Flimmer asks first, as for any paid action, see [AI services, keys and costs](07-ai-services-keys-and-costs.md)). Jämmer and Glimmer have many features of their own; their own manuals describe them.

## Which copy Flimmer opens

When Flimmer opens or starts a sibling (**Edit in Glimmer**, **Edit in Jämmer**, **Open Glimmer**, **Open Jämmer**), it picks the copy itself instead of leaving it to macOS, which may choose an old build:

1. a copy that is already running;
2. otherwise the installed copy with the highest build number;
3. if two have the same build, the one directly in the Applications folder;
4. then the one most recently built or installed.

A copy only counts if it is the same kind of build as Flimmer. Flimmer reads the kind from what macOS (LaunchServices) and the running app say about the copy, not from a file inside the app:

| This Flimmer | Pairs only with |
|---|---|
| the released app (`com.brattoo.flimmer`) | the released Glimmer and Jämmer |
| a Debug build (`com.brattoo.flimmer.debug`) | Debug builds of Glimmer and Jämmer |
| a guest copy of a Debug build (`com.brattoo.flimmer.debug.guest`) | guest copies of Glimmer and Jämmer |

So a test copy never edits in your everyday Jämmer, and the released Flimmer never starts a developer's build. When the sibling is not installed at all, the menu items are not shown, or Flimmer says **Jämmer is not installed.**.

## Edit in Glimmer

Right-click a still image on the canvas and choose **Edit in Glimmer** under **Tools**. The item is not shown when Glimmer is not installed.

It works whether Glimmer is already running or not: if it isn't, Flimmer starts it, and the image opens as soon as Glimmer is up.

- Flimmer writes a working copy of the image and opens it in Glimmer. The format is judged by the file's content, not its name: a PNG stays PNG and a JPEG stays JPEG; every other format (WebP, GIF, HEIC, TIFF) becomes a PNG, because Glimmer saves back in the file's own format.
- While it prepares and opens, Flimmer shows **Preparing the image for Glimmer…**, then **The image is open in Glimmer. Save (⌘S) in Glimmer and it becomes a new version on the canvas.**.
- Glimmer marks the document as being for Flimmer. Edit as usual, with layers, filters, text and Glimmer's assistant. Glimmer asks you itself before anything that costs money.
- Each time you press ⌘S in Glimmer, Flimmer says **Waiting for Glimmer to finish saving…**, checks that the file is a whole image, shows **Uploading changes from Glimmer…** and uploads it as a new version of the image: **New version N**. The canvas shows the new version at once, and **Image Versions…** in the image's menu lists it next to the original (the original is saved there as a version the first time). Several saves make several versions; saving again without changes makes none.
- Each new version is one undo step on the canvas: ⌘Z in Flimmer goes back to the previous version, removes it from **Image Versions…** and puts its upload in the server's trash; ⇧⌘Z brings it all back.
- While it is linked, the image shows a purple **Gl** badge. Its tooltip says that ⌘S in Glimmer becomes a new version.
- **Edit in Glimmer** stays in the menu while the image is linked, and hands Glimmer the same working copy again (for example after you closed the window in Glimmer).

![The Inserts frame on the canvas after a save in Glimmer: the ice-cube still, now in Glimmer's warmer grade, with the small purple Gl badge in its top-left corner](../screens/canvas-glimmer-badge.webp)

**Stop Editing in Glimmer** stops watching and deletes the working copy; a later ⌘S in Glimmer then changes nothing in Flimmer. The link also ends when you delete the image from the canvas or close the project. A working copy with a save in it that never reached Flimmer is kept instead ([Edits that never came back](#edits-that-never-came-back)).

Nothing in this round trip costs anything. Each version is kept on the image's original, also after you restart Flimmer, so **Image Versions…** always shows the whole history of the image.

If something goes wrong, a notice above the canvas says what, for example **Couldn’t open the image in Glimmer. …** or **The image could not be read**. It has a close button and blocks nothing.

### Photoshop

**Edit in Photoshop**, in the same menu, works the same way with Photoshop, or with your default image app when Photoshop is not installed: each ⌘S there becomes a new version, the image shows a blue **Ps** badge while it is linked, and **Disconnect from Photoshop** ends the link and deletes the working copy.

## Edit in Jämmer

Right-click an audio clip on the timeline and choose **Edit in Jämmer**, or use the button of the same name in the clip's mixer (double-click the clip). Flimmer opens the clip's sound file in Jämmer, linked: **Preparing the sound for Jämmer…**, then **The sound is open in Jämmer. Save (⌘S) in Jämmer and it becomes a new take on the timeline.**. Jämmer marks the file as being for Flimmer, and **⌘S** there saves back into it, in the same format (WAV, AIFF or FLAC). It costs nothing.

The item is off on a clip in a locked track: unlock the track first.

![The lower part of a clip's mixer on the timeline: the trim, Follows Shot, Transcript, the Edit in Jämmer button and Delete Audio Clip](../screens/timeline-edit-in-jammer.webp)

- **Every save is a new take.** A moment after you save (**Waiting for Jämmer to finish saving…**, **Uploading changes…**), the edited sound appears as "<clip> (Jämmer)" at the same place on the timeline: the same offset, shot link, fades, volume and trim. The original stays where it is, muted with its own **Muted in Film** switch; its volume, fades and trim are not touched. A later save is another new take: the one before stays, muted like the original, and the newest is the one that sounds. Nothing is replaced, so you can go back to an earlier take.
- **Groups of takes.** On a Flimmer server with groups of takes, the original and its takes become one [group of takes](10-timeline.md#groups-of-takes) at the first save: the new take is the active one, and the notice says which takes were muted. Choose an earlier take in **Takes ▸**.
- **Undo.** Each save is one undo step, **Take from Jämmer**. **⌘Z** in Flimmer undoes one save and puts its upload in the server's trash: the previous take sounds again, and after the first save the original. **⇧⌘Z** puts the save back. With a group of takes, ⌘Z gives the group back exactly as it was before the save; if someone else changed the group meanwhile, ⌘Z changes nothing and says so.
- **While it is linked** the clip and its live take carry a small **Jä** badge. The right-click menu offers both **Edit in Jämmer** (the same working copy again) and **Stop Editing in Jämmer**; in the mixer the button changes to **Stop Editing in Jämmer**. Stopping ends the link; saves in Jämmer after that no longer come back. The link also ends if you delete the clip or close the project. The takes stay.
- **A cloned voice stays marked.** A take of a clip made with a cloned voice carries the same **cloned voice** mark ([Audio tools](13-audio-tools.md)), and the WAV file Jämmer gets says it in its comment.

![The timeline after a save in Jämmer: the verse vocal's group of takes at 0:32, with the new take Verse 1 vocal (Jämmer).wav as take 3 of 3, active and selected, and the two earlier takes muted above it](../screens/timeline-jammer-take.webp)

## Through the Copilot

When Jämmer or Glimmer runs, the Copilot ([Copilot and assistants](06-copilot-and-assistants.md)) also gets the sibling's operations as tools, when your message concerns it: you name the app, you have selected its kind of material (an audio clip brings Jämmer, a canvas image or asking for a cover brings Glimmer), or it was used earlier in the conversation. Nothing runs until you click: the Copilot's plan is shown on a card, and only **Run in Jämmer**, **Run in Glimmer** or **Run in …** carries it out. The whole plan is checked before anything runs.

When a card has run, each call says how it went: **Done**, **Partly Done**, **Not Run**, **Canceled**, **Error in the plan**, or **Undone in Jämmer** when you took it back there.

### Processing a clip in Jämmer

Select a clip on the timeline and ask, for example, "Turn up the volume and add an echo to this clip". After you click **Run in Jämmer**, the clip's audible part opens in a visible Jämmer window, the calls run there in the Copilot's order, and the result comes back exactly like a save in [Edit in Jämmer](#edit-in-jammer): a new take "<clip> (Jämmer)" at the same offset, the original muted with its own flag, and in a group of takes on a server that has them. ⌘Z takes it back in one step, **Take from Jämmer**. Jämmer's document stays open, so you can go on there by hand.

If no clip is selected, the calls go to the document at the front in Jämmer, and nothing comes back to the timeline.

### A cover for the episode, made in Glimmer

Ask, for example, "Make a cover for this episode" (Make a cover for this episode). "The episode" is the story of the scene you have selected; its name is the cover's title (without a story, the project and its name). After **Run in Glimmer**:

1. **The waveform.** If Jämmer runs, Flimmer mixes the episode's sound on your Mac the way the render does and opens it in Jämmer as **Flimmer – <title>**. Without Jämmer, or without sound on the timeline, the cover gets no waveform.
2. **In Glimmer** a new 3000 × 3000 pixel cover is built, each part a layer of its own:
   - **a darkened still of the project** behind everything: the image you have selected on the canvas, else the story's first still, else the project's picture, else plain black;
   - **the project's title graphic** as the title, if the project has one: an image (or a frame) on the canvas whose name contains *title*, *titel* or *logo*. It is set in the lower third at 75 % of the width, and the title is then not written as text as well. Without one, the title is written in bold, in a light or dark color taken from the still, following the project's typography;
   - **the waveform** as a narrow, half-transparent band at the bottom (8 % of the height), in the title's color. If Jämmer's waveform is still silent after 10 seconds, it is left out rather than drawn as a flat line.
3. **The export.** Flimmer exports the cover as a square JPEG of 3000 × 3000 pixels and at most 500 kB (asking for 1400 × 1400 when Glimmer can't get it that small).
4. **On the canvas.** The cover is uploaded to the project (free) and placed beside the story's scenes, selected: **The cover "…" is on the canvas beside the story's scenes. ⌘Z on the canvas undoes it.** The card then offers **Use as Project Image**, which makes it the picture on the project's card.
5. **⌘Z** in the canvas undoes it in one step, **Cover from Glimmer**: the cover leaves the canvas, an earlier project picture comes back, and the image goes to the server's trash. Click the canvas first if the Copilot's field has the keyboard. ⇧⌘Z puts it back.

Glimmer's document and Jämmer's mix stay open. If a part fails, the cover is still made and the card says what is missing, for example **The episode has no audio on its timeline, so the cover has its title only.**.

![A square cover on the canvas, made in Glimmer: a darkened still of the elevator doors from the project, the project's red title graphic BLOOD ON THE LINEN in the lower third and a narrow red band of waveform under it](../screens/canvas-cover.webp)

**A generated background costs money.** Glimmer's paid **generate layer** makes an AI picture through Glimmer's own account. The Copilot uses it only when you ask for a generated background. Flimmer then asks first, with **The price is unknown**, since Glimmer gives no price, and nothing at all is sent if you cancel.

### "Jämmer is not running" and "Glimmer is not running"

If Jämmer is installed but not running, the Copilot panel shows **Jämmer is not running.** when you are in the timeline or have a clip selected, with **Open Jämmer**. For Glimmer, **Glimmer is not running.** and **Open Glimmer** are there in every view. Flimmer starts a sibling only when you click the button. Once it is up, its tools are there the next time you send a message.

If a sibling is running but too busy to answer within a second (Jämmer transcribing, a loaded Mac), Flimmer asks once more and waits up to three seconds before it says that it isn't running.

## Sound back from Jämmer: sibling plans

A film exported from Flimmer as Final Cut XML ([Timeline](10-timeline.md)) can be opened in Jämmer, mixed there, and sent back with Jämmer's **Send to Flimmer**. Jämmer sends one plan, and Flimmer:

- **checks it against the open project** first. The export names its project and story; a plan for another project than the one open, or for a story that isn't in it, is refused. So is the whole plan at the first problem: nothing is changed then.
- **puts a take of each changed clip** on its original's track, at the original's place unless Jämmer moved it, linked to the original. The original is muted with **Muted in Film**; its volume, fades and trim are kept. On a server with groups of takes the take joins its line's group as the active take.
- **puts new sound** that has no origin on the timeline as new clips, or the whole mix as one clip on a new track, **Jämmer mix**, and sets track volume and mute.
- **does it all or nothing.** If a file cannot be placed, or Jämmer cancels, everything already made is taken away again.
- **records it as one undo step**, **Requested by Jämmer**: ⌘Z removes every new clip, puts each original's mute back as it was and puts the track settings back; ⇧⌘Z does it again, without needing Jämmer's files. The first transcript Jämmer sends for each new clip right after the plan is part of the same step.

A notice at the top of the project window says what was made and muted, for example **A new audio clip was put on the timeline.** and **The original was muted; its volume, fades and trim are kept.**. What Jämmer did that is not carried over is listed in Jämmer's own words: **Not carried over: …**, **A clip was removed in Jämmer; in Flimmer it is still there.**. If the server refuses to take something back after a stopped plan, the notice says **The plan was stopped, and N changes could not be taken back. Undo removes them.**.

Sending a plan needs an editor or the owner signed in, with the project open. It costs nothing. Like every change a sibling asks for, it is also shown under **Requested by Jämmer** at the top of the window ([Collaboration](16-collaboration.md#agents-and-sibling-apps-in-a-shared-project)).

## Edits that never came back

A save in Glimmer, Jämmer or Photoshop reaches Flimmer only while the link is live. If you save there after Flimmer has quit, or a save's upload fails and the link then ends, the work is in the working copy only. Flimmer never throws such a copy away, and tells you the next time you open the project.

A bar above the project says so, for example **An edit in Glimmer never came back to Flimmer**, with the original's name and when the file was last changed (**last changed …**). With several, it says how many (**2 edits in other apps never came back to Flimmer**) and **Show All…** opens the list. **Hide** hides the bar; the list stays under **File › Edits That Did Not Come Back…**, also in the toolbar's **Tools › Project** and in the command palette (⌘K), for as long as a copy exists.

Each edit has three buttons:

- **Fetch In** uploads the file now, exactly as the save would have arrived: a picture becomes a new version of the image, a sound a new take of the clip beside the muted original. The original is never overwritten, and it is one undo step. When it has succeeded, the working copy is removed.
- **Show the File** shows the working copy in Finder.
- **Discard** removes the working copy, after the question **Discard the edit of ”…”?**. That cannot be undone.

If the picture is no longer on the canvas, or the clip no longer on the timeline, the bar says so (**The image is no longer on the canvas.** / **The audio clip is no longer on the timeline.**) and offers **Save As…** instead of **Fetch In**. A viewer, who can't change the project, gets **Save As…** too. [Troubleshooting](21-troubleshooting.md#edits-that-never-came-back) has where the copies are and how Flimmer checks an upload that was interrupted.

## Agents and the siblings

The siblings call Flimmer's agent API like any agent, and every change they ask for is shown in the project window with **Requested by Jämmer** or **Requested by Glimmer**. What they can call is in [Agents](19-agents.md) and the agent guide.
