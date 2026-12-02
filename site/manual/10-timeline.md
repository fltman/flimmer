# Timeline

The **Timeline** mode, ⌘4, is where shots and sound become a film. It shows one story at a time: the story that contains the selected scene. From here you can render a finished film or hand the edit over to Final Cut Pro, Premiere or DaVinci Resolve.

![The timeline mode of Blood on the Linen: the preview of the elevator doors, the transport with the timecode and the frame rate, the Scene row with the first scene, the video track with its shots, the Music track with the song and the Vocal verse 1 (takes) track, each with its header (M, S, lock and volume)](../screens/timeline.webp)

## The Tidslinje menu

The menu bar has a **Timeline** menu, between **Arrange** and **Format**, while the timeline is in front. Its commands are also in the command palette (⌘K).

| Command | Key | What it does |
|---|---|---|
| **Play** / **Pause** | Space | Plays from the playhead, or pauses |
| **To the Start** | Home | Moves the playhead to the start |
| **To the End** | End | Moves the playhead to the end |
| **Previous Edit** / **Next Edit** | | Moves the playhead to the previous or next cut |
| **Split at the Playhead** | ⌘B | Splits the selected audio clips, or, with none selected, the shot under the playhead |
| **Delete Selected Clips** | ⌫ | Deletes the selected audio clips |
| **Show or Hide Takes** | ⌥T | Collapses or expands the selected clip's group of takes |
| **Previous Take** / **Next Take** | ⌥↑ / ⌥↓ | Makes the previous or next take of the group the active one |
| **Add Sound** | | Adds sound files at the playhead |
| **Sound from Video Takes** | | Whether the sound that video takes carry is heard |
| **Render Video…** | | Renders the story as a film |

Space, Home, End, ⌫ and the take keys work while the timeline has the keyboard and you are not typing in a text field. An item that cannot be used right now is dimmed, and its help says why.

In the **View** menu, while the timeline is in front, **Zoom In** (⌘+, also ⌘=), **Zoom Out** (⌘−) and **Zoom to Fit** (⌘0) zoom the timeline, and **Snap to Edges** and **Follow the Playhead** take the place of the canvas's grid and minimap switches.

## The preview

The top of the window shows the shot or clip under the playhead: the video, in step with the playhead, or the image. A clip without a take says **Klipp 2 Has No Take**; add one in the shot's details. A shot with no picture at all shows its name and **No take – black in the render**.

**The preview never flashes.** It changes picture at most three times a second: a clip that is shorter than a third of a second after the last change is skipped in the preview, which holds the picture it shows and goes straight to the clip that is under the playhead when the third of a second is over. The playhead, the sound and the length are as usual, and the render and every export have every clip.

The sound you hear while playing is the render's mix: each clip's trim, fades, volume and track volume are applied exactly as the render applies them, so a fade sounds the same in the preview and in the finished film. What only the preview does: your solo, and the clips you mute for playback, are heard (or not) only here.

Sound and picture are started against the same clock and stay within a frame of the playhead. When you press play, the playhead waits a moment (at most a quarter of a second) until the clips under it can play. At a cut to a video that has not loaded yet, the picture stands still while it loads and then continues in step.

## Transport

| Control | What it does |
|---|---|
| **Play** / pause | Space |
| **Go to Beginning** | Back to the start (Home) |
| **Timecode** | Position and total length as minutes, seconds and frames (`m:ss:ff`) at the project's frame rate, the rate itself (for example **23,976**), and the shot or clip under the playhead. See [Frame rate and timecode](#frame-rate-and-timecode) |
| Scissors | **Split at the Playhead** (⌘B) |
| **Add Sound** | Add sound files from your Mac at the playhead |
| Speaker | **Turn Off the Sound in Video Takes**, for example a lip sync's own sound |
| **Snap to Edges** | Snapping while you drag: see [Snapping](#snapping) |
| **Follow the Playhead** | Scroll with the playhead during playback |
| Zoom | 10 to 240 pixels per second; or hold ⌘ and scroll over the tracks; or ⌘+, ⌘− and ⌘0 |
| **Export** | The render and the exports to editing apps: see [Rendering a film](#rendering-a-film) and [Exporting to an editing app](#exporting-to-an-editing-app) |

### Moving the playhead

- Click or drag in the ruler, or click an empty part of a row. The ruler shows a tick for every frame when you zoom in far enough to tell them apart.
- **←** and **→** step one frame back or forward; **⇧←** and **⇧→** step one second.
- **Home** jumps to the start and **End** to the end. **Timeline › Previous Edit** and **Next Edit** jump to the cuts.

An agent can also move the playhead, through Flimmer's agent API ([Agents](19-agents.md)).

### Frame rate and timecode

The timeline counts frames at the project's frame rate, **Frame Rate** in [Project settings](03-projects.md#project-settings-frame-rate-and-resolution): 24 frames per second unless the project says otherwise. The timecode, the frame steps of **←** and **→**, the frame ticks on the ruler and the frames a shot's length snaps to all follow it, and so do the render and the exports. When someone changes the project's frame rate, all of this changes at once for everyone who has the project open.

- A frame rate is exact. 23.976 is 24000/1001 frames per second and 29.97 is 30000/1001; Flimmer never counts with the rounded numbers, so frame 86 314 is where one hour ends at 23.976, in the timeline, in the film and in every export.
- At 23.976 and 29.97 the timecode is **non-drop**: it counts 24 (or 30) frames to each second of timecode and skips no numbers, so a second of timecode is 1.001 seconds long and an hour of timecode is 3.6 seconds longer than an hour on the clock. Flimmer does not write drop-frame timecode anywhere.
- Shot lengths are stored in seconds. Changing the frame rate does not change them: a shot that was 2.5 seconds stays 2.5 seconds, and the film cuts on the frame nearest each cut. Drag a shot's right edge to put its length on the new rate's frames.

## Rows

- **Scene**: one block per scene. Click a block to select the scene and jump to its start. Scenes that have no shots yet are shown after the last shot, as dashed placeholders marked **tom** (empty), in story order.
- **Video**: one block per shot, with its image and name.
- **Audio tracks**: the project's sound, with waveforms, one row per track. Each audio clip sits in one track. A project without sound has no tracks yet: the row says **No audio tracks – add sound or + Track**.

Every edit on the timeline is one step in the undo history: **⌘Z** undoes it and **⇧⌘Z** redoes it. That includes moving, trimming, fading, splitting and deleting audio clips, moving, deleting and restoring shots, moving scenes, and adding, removing and changing tracks. The timeline shares its history with the storyboard and the shot list ([Undo in the storyboard, the shot list and the timeline](09-storyboard-and-shots.md#undo-in-the-storyboard-the-shot-list-and-the-timeline)): the steps for shots stay when you switch between them, while the steps for audio clips and tracks go when you leave the timeline. **⌘B** on several selected clips is one step, **Split 3 Audio Clips**, and ⌥↑ or ⌥↓ pressed several times in a row on a group of takes is one step, **Switch Active Take**, sent when you stop.

### Snapping

With **Snap to Edges** turned on, what you drag snaps to the playhead, to the start and end of every shot, and to the start and end of the other audio clips, when it comes within a few pixels of one. It works when you move or trim audio clips and when you drag a shot's length. Hold **⌘** while you drag to move freely for that drag.

### Shots on the video track

- **Length**: drag a shot's right edge. The length goes in whole frames at the project's frame rate, so the film cuts exactly where the timeline shows. A shot is at least 0.5 seconds; a shot without a length counts as 3 seconds.
- **Slip**: hold ⌥ and drag to choose which part of the video plays, without changing the shot's length (**Slip Video**, Slip Video). A badge such as "+1.5 s" shows the offset.
- **Move**: drag a shot to another place in its scene, or into another scene. It goes where you drop it, among the shots of the scene it lands in. To put it in a scene without shots, drop it on that scene's dashed placeholder on the **Scene** row (it lights up); the scene then takes its place in the story's order with the shot in it. Audio clips linked to the shot move with it; see [Linked sound when shots move](#linked-sound-when-shots-move).
- **Double-click** a shot to open its details.
- **An animated picture**: a shot whose picture is an animated GIF or an animated PNG has a small stack symbol in its corner, and its help says **The image is animated. The film shows its first frame.** The rendered film, and the exports to an editing app, show the animation's first frame for the whole shot. To have the movement in the film, convert the animation to a video (MP4 or MOV) and use that as the take.

Right-click a shot for **Show Details**, **Split at the Playhead**, **Add Clip**, **Delete Clip**, **Duplicate Shot**, **Delete Shot** and, when it can be used, **Lip Sync With…** (see [Lip sync](#lip-sync)).

### Deleting and restoring shots

**Delete Shot** removes the shot from the timeline, the film and every other view (storyboard, shot list, exports, PDF, production). The shots after it move up. Audio clips that followed the shot stay where they are in time, now free.

The shot is not gone for good: the server keeps it. **⌘Z** brings it back in its place, and its audio follows it again. Later, after you have left the timeline or quit Flimmer, **Trash…** in the scene picker's menu, or **File › Project Trash…**, does the same ([The trash for stories, scenes and shots](09-storyboard-and-shots.md#the-trash-for-stories-scenes-and-shots)). **Duplicate Shot** can also be undone: ⌘Z deletes the copy.

### Moving scenes

Drag a block on the **Scene** row sideways to move the scene, with all its shots, to another place in the story. Drop it where you want it to start. ⌘Z puts the scenes back in their old order. The sound linked to the shots of the scenes that change place follows them, as below.

### Linked sound when shots move

Audio clips linked to a shot play where the shot is, so moving a shot (in its scene or to another) or a scene moves them too:

- **No overlaps.** If a linked clip would land on top of another clip in its track, Flimmer puts it in the first track that has room for it at its new time, or in a new track at the bottom if none has. A locked track never gets it.
- **Locked tracks.** If a clip linked to a shot you move is in a locked track, the move isn't made. Flimmer offers **Unlock the Track and Move**: it unlocks the track and moves the shot in one step. **Cancel** leaves everything as it was.
- **Changing a shot's length** (dragging its right edge on the timeline, the **Length** field or **Fit to the Video** in the shot's details, or the length column in the shot list) shifts the linked clips of the shots after it in time, and the same no-overlap rule applies. If one of those clips is in a locked track, the change isn't made: Flimmer offers **Unlock the Track and Change**, which unlocks the track and changes the length in one step. Changing the last shot's length moves nothing, so a locked track doesn't stop it. **⌘Z** puts the length back, every clip back in its old track, removes a track the change made and locks a track you unlocked for it again.
- **One step.** The move, the shots' new order, the clips that change track and a track the move makes are saved together: either all of it or none. **⌘Z** undoes all of it at once.

### Splitting shots into clips

**⌘B**, the scissors or **Split at the Playhead** splits the shot under the playhead into two clips (when no audio clip is selected). The split must be at least 0.2 seconds from a clip's edge. A split shot shows each clip with its own image and length; drag the border between two clips to move it (**Move Clip Boundary**). Each clip is at least 0.5 seconds. Each clip can have its own take, chosen in the shot inspector ([Storyboard and shots](09-storyboard-and-shots.md#clips)).

## Sound

### Audio tracks

The audio tracks are saved with the project and are the same for everyone who works on it. A project gets its first track with its first audio clip (one you add, or a new take from Jämmer), or when you click **+ Track**; a project without sound has no empty tracks. A project that had sound before tracks existed gets its tracks the first time its timeline opens: the clips are put in **Audio 1**, **Audio 2** … just as the rows looked before.

Each track has a header on the left:

| Control | What it does |
|---|---|
| Name | Double-click it to rename the track (or right-click › **Rename…**, Rename…). |
| **M** (**Mute Track**, Mute Track) | Silences the track, for everyone, in playback and in the rendered film. |
| **S** (Solo) | Plays only the soloed tracks. Solo is yours alone: see below. |
| Lock (**Lock Track**, Lock Track) | Locks the track, for everyone: its clips can't be moved, trimmed, faded, split or deleted, and nothing can be moved into it. Locked clips have an orange dashed border and a lock. |
| Volume slider | The track's volume, 0 to 100 %, for everyone. It multiplies the volume of every clip in the track, in playback and in the film. |
| ☰ grip | Drag it up or down to move the track. |

Click **+ Track** under the tracks (or under the empty row, in a project without tracks) to add a track at the bottom. Right-click a track's header for **Rename…**, **Move Up** / **Move Down**, **Add Track** and **Delete Track…**. A track with clips asks which track its clips move to (**Move the Clips to “…”**): removing a track never deletes clips. A locked track with clips can't be removed until you unlock it.

**Solo is local.** It works like solo in any editing app (once any track is soloed, only soloed tracks are heard), but it is only for listening on this Mac. Nobody else sees or hears your solo. It is never saved on the server and never affects the rendered film. Flimmer remembers your solos per project on this Mac. Mute, lock and volume, on the other hand, are shared and saved with the project.

When a collaborator changes the tracks (adds, removes, renames, moves, mutes, locks or changes the volume of one, or moves clips between them), your timeline updates by itself.

### Adding sound

- Drag sound files onto the audio tracks, or click **Add Sound** (also **Timeline › Add Sound**). Supported formats: MP3, WAV, M4A, AAC, OGG, FLAC and AIFF ([Which formats Flimmer reads](04-canvas.md#which-formats-flimmer-reads)). A new clip goes in the first unlocked track that has room for it at that time, or in a new track (the project's first clip makes **Audio 1**).
- Sound files dropped on the canvas are added too.
- Voice-overs and radio plays can be placed on the timeline from their own tools ([Audio tools](13-audio-tools.md)).
- Jämmer can send sound back to Flimmer as a plan; it lands in a track of its own, **Jämmer mix** ([Working with Glimmer and Jämmer](14-glimmer-and-jammer.md)).

### Selecting clips

Click a clip to select it; it gets a colored outline. **⌘-click** or **⇧-click** adds a clip to the selection or takes it out. Click an empty part of a row, or press **Esc**, to clear the selection. **⌫** deletes the selected clips.

The clip you clicked last is also the one the Copilot and Jämmer mean by "this clip".

### Editing sound

- **Move**: drag a clip sideways to move it in time, and up or down to move it to another track. Every selected clip moves with it, by the same time and as many tracks. Right-click › **Move to Track** also moves it, or all the selected clips.
- **Trim**: drag a clip's yellow edges. Trimming the start keeps the sound where it is in time.
- **Fade**: drag the round handle in a clip's top left corner to the right for a fade-in, and the one in the top right corner to the left for a fade-out, in steps of 0.1 seconds. The fade is drawn over the clip as a ramp. If a clip is shorter than its two fades together, they share it, and the ramps show what you hear.
- **Split**: put the playhead in a clip and right-click › **Split at the Playhead**, or select clips and press **⌘B**. The cut must be at least 0.1 seconds from the clip's edges. The left part keeps the fade-in, the right part keeps the fade-out, and there is no fade at the cut.

Clips in the same track never overlap. If you drop a clip on top of another one in the track, Flimmer puts it in the nearest free spot in that track (just before or just after the clip it landed on, whichever is closer) and says so under the transport. To layer two sounds, put them in different tracks.

Double-click a clip, or right-click › **Mix and Trim…**, to open its mixer:

![The mixer popover on the song's clip: Mute in Playback and Muted in Film, the volume, the fades in and out, the trim with its start and end, the shot the clip follows (none: fixed in time), the transcript, Edit in Jämmer and Delete Audio Clip](../screens/timeline-mixer.webp)

- **Mute in Playback**: silences just this clip while you listen on this Mac. Like solo, it is not shared, and the clip is still heard in the rendered film. To keep sound out of the film, mute its track (**M**), or the clip itself with **Muted in Film**.
- **Transcript**: the words spoken in the clip, when it has a transcript (see [Transcripts](#transcripts)).
- **Muted in Film**: silences this one clip for everyone and in the rendered film, and keeps its volume, fades and trim, so turning it off gives back exactly what was there. Exports write the clip as disabled. When a take comes back from Jämmer, its original is muted this way. (Against an older Flimmer server the switch is not there, and a take's original is muted with volume 0 instead.)
- **Volume**, 0 to 100 %.
- **Fades**: **In** and **Out**, the same fades as the round handles.
- **Trimming**: **Start** and **End**, with how much of the file is heard, and **Reset to the Whole File**.
- **Follows Shot**: link the clip to a shot so that it moves with the shot when you re-cut. **None – stays put in time** keeps it where it is.
- **Edit in Jämmer**, when Jämmer is installed: see [Edit in Jämmer](#edit-in-jammer).
- For a clip made with one of your own cloned voices, a footer says that the mark **cloned voice** stays with the clip ([Audio tools](13-audio-tools.md#the-cloned-voice-mark)).
- **Delete Audio Clip**.

A change in the mixer is saved when you let go of the slider, and each one is a step you can undo.

Linked clips are purple and marked with a link symbol; free clips are teal. The right-click menu on a clip has **Split at the Playhead**, **Mute** / **Unmute** (Mute / Unmute, in playback only), **Mix and Trim…**, the take items (**Takes**, **Collapse Takes** or **Expand Takes**, **Ungroup Takes**, or **Group Takes**; see [Groups of takes](#groups-of-takes)), **Edit in Jämmer** and **Stop Editing in Jämmer** while the clip is linked, **Link to “…”** or **Unlink from the Shot**, **Move to Track** and **Delete Audio Clip** (**Delete 3 ljudklipp** when several are selected).

Clips that are not heard right now (their own mute, **Muted in Film**, a muted track, or another track's solo) are drawn faded, and a muted clip has the crossed-out speaker beside its name.

### Transcripts

A clip can have a transcript: Jämmer hands one over, for example when it sends the sound back. In the clip's mixer, under **Transcript**:

- The line at the top says who made it and whether the sound left your Mac, for example **Made on this Mac: the sound never left the computer.**, or to which service it was sent. **Corrected by hand.** shows that someone has corrected it; a transcript made for a file of another length says that it may no longer fit.
- **Search the Transcript** finds words and phrases in it, on your Mac: nothing is sent anywhere.
- **Correct** changes one word's text (its time stays). That marks the transcript as corrected, and **⌘Z** undoes it (**Correct Transcript**). A corrected transcript is never replaced by a machine's without being asked for; when Jämmer replaces one, the notice says so, and **⌘Z** puts it back.
- **Export Subtitles** saves the words of the clip's own part as **SRT…** or **WebVTT…**, in timeline time, made on your Mac: a cue breaks at a pause of more than 0.6 s, at a change of speaker, and after two lines of 42 characters or 7 s. A transcript that may no longer fit its file is not exported.

When you zoom in far enough, the words are written under the clip at their place, following its trim; VoiceOver reads them as **Said in the clip: …**. When you split a clip, the new part gets the same transcript, and each part shows and exports the words of its own part. A take that came back from Jämmer without words of its own, while its original has some, says so: nothing is copied, because the take may be cut differently. A film's own sound has its transcript in the shot's details, under its takes, shown, searched and corrected the same way.

**Subtitles for the whole story**: **File › Export › Subtitles (SRT)…** or **Subtitles (WebVTT)…**, also **Subtitles for the Story** in the timeline's **Export** button. Every clip that is heard in the film and every film's own sound is included, each with the words of its own part, in the story's time (cues of two clips may overlap). The Final Cut package gets the same SRT beside its FCPXML.

**Search Assets** (⇧⌘F) also lists **Said in the Project**: the clips and films whose transcripts say what you typed, searched on the server in the project's own transcripts (no text goes to any service); choosing one takes you to that word on the timeline ([The canvas](04-canvas.md#finding-assets-search-assets)). Transcripts go with the project package, also those of a film's own sound.

### Edit in Jämmer

If Jämmer, the audio editor of the same family, is installed, right-click a clip and choose **Edit in Jämmer**, or use the button of the same name in the clip's mixer. Jämmer opens the clip's sound linked to Flimmer, and every ⌘S in Jämmer comes back as a new **take** at the same place, with the original muted. It costs nothing.

![The lower part of a clip's mixer on the timeline: the trim, Follows Shot, Transcript, the Edit in Jämmer button and Delete Audio Clip](../screens/timeline-edit-in-jammer.webp)

- While the clip is linked, it carries a small **Jä** badge, and the right-click menu has both **Edit in Jämmer** (which hands Jämmer the same working copy again, for example after Jämmer was quit) and **Stop Editing in Jämmer**. In the mixer the button changes to **Stop Editing in Jämmer**.
- **Edit in Jämmer** is dimmed on a clip in a locked track, and for a viewer.
- Without Jämmer, Flimmer says **Jämmer is not installed.**

How the takes work, what ⌘Z does and which copy of Jämmer opens is in [Working with Glimmer and Jämmer](14-glimmer-and-jammer.md).

### Groups of takes

A clip and the takes made of it (from Jämmer, by a plan, the Copilot or **Edit in Jämmer**) can be one **group of takes**: the takes of one line, of which exactly one is heard. The group is shared: everyone who works on the project sees the same takes and the same active take. It needs a Flimmer server from November 2026 or later (Flimmer's own helper on this Mac has it); against an older server there are no groups.

- **One take is heard.** The group's **active take** is the one that sounds; every other take is **Muted in Film**. If the active take is muted too, the whole group is silent. The render, the exports and the preview hear exactly what the mutes say.
- **A new take joins its line's group.** When a new take comes back, the original and every earlier take of it become one group, the new take is the active one, and the one heard until then is muted. The notice says which takes were muted, for example **2 takes were muted: Line (Jämmer) and Line (Jämmer 2).** It is part of the same undo step as the take.
- **Group Takes** on a clip's right-click menu makes a group of a clip and the takes made of it that are not in a group yet. If exactly one of them is heard, it becomes the active take; if several are heard at the same time, the newest of them does and the notice says so; if none is heard, the newest becomes active and stays muted. **⌘Z** gives back exactly the mutes there were.
- **Takes ▸** lists the group's takes with a check at the active one. Choosing another one makes it the active take: it is heard, the others are muted. **⌥↑** and **⌥↓** do the same for the previous or next take of the selected clip's group, while the timeline has the keys. Each switch is one undo step, **Switch Active Take**.
- **Collapse Takes** shows the group as one block where its active take is, with two outlines behind it and the number of takes; its name says **take 3 of 4**. **Expand Takes** shows every take at its place in time, each in a row of its own within the track (oldest on top), in a thin frame, the active one with a check, the others faded. The track grows a row per take and the tracks below move down; nothing moves when you switch the active take, only the check does. With **Reduce Motion** on (System Settings › Accessibility › Display) the track changes height at once, without an animation. Dragging a take sideways in its track changes only its time, never its group or its row; dragging it to another track moves it there (it leaves the group only with **Ungroup Takes**). A click on a take's row selects that take. **⌥T** collapses or expands the selected clip's group. Collapsed or expanded is your own view, kept for you and the project on this Mac, like solo: it is not saved in the project and is no undo step. A collapsed group's hidden takes still count when Flimmer finds room in a track.
- **Ungroup Takes** lets every take go with the mute it has, so nothing starts to sound. One undo step.
- **A group with only one clip left** (the others were deleted, or the group was split) is no group any more. Undoing a change of such a group brings back what is heard and muted, but that one clip shows as a clip of its own. **Group Takes** on it collects it again with the takes made of it.
- **Deleting the active take** leaves the group without one: it stays silent and a collapsed group says **No active take**. Choose a take in **Takes ▸** to hear one again. Undoing the delete puts the take back in its group.
- **Deleting an original while its takes stay** leaves the takes where they are; undoing the delete brings the original back and links its takes to it again.
- **Someone else changed the group.** If an undo or redo of a take change finds that someone else changed the group meanwhile, it changes nothing, the notice says so, and the step leaves the undo history, so you never write over a colleague's choice.
- **Exports** keep every take: the ones that are not active are written disabled, and each take carries its group and whether it is active (`com.brattoo.flimmer.takeGroupId` and `…takeActive` in FCPXML, the clip's comments in the DaVinci Resolve XML, the **Take Group** and **Active Take** columns in CSV, `takeGroupId` and `takeActive` in JSON).
- **VoiceOver** reads a take as **Repliken (Jämmer 2), take 3 of 4, active** (or **not active**). A collapsed group is one element: swipe up or down to switch the active take, and the actions **Next Take**, **Previous Take**, **Expand Takes** and **Ungroup Takes** are in the rotor. Expanded, every take is an element of its own, and a take that is not active also has the action **Make Active Take**. Every take has the action **Takes…**: it opens a small window with the group's takes as radio buttons, the same choice as **Takes ▸** in the clip's context menu. A clip in no group whose takes can be collected has the action **Group Takes**. After a switch it says **Active take: …**.

## Lip sync

**Lip Sync With…** on a shot's right-click menu makes the people in a video take speak in time with an audio clip.

- **Built from fal's documentation, not tried with a real call.** Lip sync says so where its model is chosen: **Built from the documentation, not tried with a real call.**
- The shot's selected take must be a video, and an audio clip must overlap the shot. The menu lists the overlapping clips; without a video take it says **Lip sync needs a video take on the shot**.
- A default lip-sync model must be chosen, under **Workspace Settings › General › Lip Sync** ([Workspace and account](17-workspace-and-account.md)). Flimmer can run three: `fal-ai/sync-lipsync`, `fal-ai/sync-lipsync/v2` and `fal-ai/latentsync`. With any other model stored, Flimmer says that it cannot be run and sends nothing.
- **Lip sync is a paid AI call** with fal.ai's key (when Flimmer works on this Mac, your own fal.ai key, [AI services, keys and costs](07-ai-services-keys-and-costs.md)). When you choose the clip, Flimmer asks **Lip sync “…”?** and shows the model, the length of audio that is sent and the estimated price. The price is fal's own, from the model's page for the shot's length (Sync Lipsync $0.70 and Sync Lipsync 2 $3 a minute, LatentSync $0.20 up to 40 seconds and then $0.005 a second), with the provider's rule and the day the page was read; when no price is stated the dialog says that it is unknown. Nothing is sent until you confirm. It then runs in the jobs strip as "Lip sync: …". The result is added to the shot as a new take.
- **When fal's answer is of no use** (no video in it, a file that is not a video, or a result that cannot be fetched), the job fails as a whole: no take and no asset are made, the shot keeps its picture, and both uploads are deleted at fal.
- **Where the video and the sound go.** Lip sync uploads your own material to fal.ai's storage: the shot's video, cut to the part that is seen and without its sound, and the piece of the audio clip under the shot. The dialog says so every time, before anything is sent:
  - Flimmer asks fal to keep the two files **private** to your fal account and to remove them after an hour, and it removes them itself when the job is over, whether the job worked, failed or was stopped. If a removal fails (a fal key needs the permission `assets:write` for it), it is tried again later.
  - If fal does not accept a private upload, or its model cannot read private files, the job fails and says so. Flimmer never uploads the files publicly instead, unless an owner or admin has chosen **Public with an expiry time** under **Workspace Settings › General › Upload to fal.ai**; the dialog then says that anyone who has a file's address can download it until it is removed.
  - The lip-synced result is at fal at an address that anyone who has it can download from, until it expires. Flimmer asks for one day and fetches the result to your own storage at once.
- Against a server older than 2026-11-16, Flimmer does not start lip sync at all: **Lip sync is turned off for this server**. Update the server.
- Lip-synced takes are ordinary video takes with their own sound; the speaker button in the transport (**Turn Off the Sound in Video Takes**) mutes that sound.

## Rendering a film

**Render Video…** renders the story's timeline as a finished film. It is in the timeline's **Export** button, in **Timeline › Render Video…** and in **File › Export › Render Video…**.

![The Render Video sheet over the timeline: The Project's Format with Frame Rate and Resolution, then Codec and Bit Rate, and the Audio options](../screens/timeline-render.webp)

| Setting | Choices |
|---|---|
| **Frame Rate** | The project's: 23,976, 24 (default), 25, 29,97, 30, 50 or 60 frames per second |
| **Resolution** | The project's: 720p, 1080p (default), 2K (2560×1440), 4K (3840×2160) or **Vertical 1080p** (1080×1920) |
| **Codec** | H.264 (MP4) (default), ProRes 422 (MOV), ProRes 4444 (MOV) |
| **Bit Rate** | **Automatic (constant quality)**, 5, 15, 30 or 50 Mbit/s |
| **Audio** | **Include the Audio Clips on the Timeline**, **Include the Sound in Video Takes (for Example Lip Sync)**, **Audio Codec** AAC or **PCM (uncompressed)** |

**Frame Rate** and **Resolution** under **The Project’s Format** are the project's own settings, the same two as in [Project settings](03-projects.md#project-settings-frame-rate-and-resolution), not settings for this one render. The film is rendered in the format the timeline counts in, so the timecode you see is the film's. Changing them here changes them for the project and for everyone in it; a viewer cannot render. The other settings are for this render only.

The film is SDR, BT.709, and says so in its color tags. An HDR clip (HLG or PQ) is tone-mapped to SDR the way the preview shows it, and the sheet says how many there are (**One HDR clip in the film is tone-mapped to SDR, as it is shown here.**); see [the canvas](04-canvas.md#which-formats-flimmer-reads). A still picture is converted to BT.709 the same way as a video, so its colors in the film match the canvas.

The sheet shows the film's **Length** and **Estimated Size**, and how many audio clips are left out because their track is muted. The list **N picture segments, M audio clips** opens to show what the film will contain, in order: each shot or clip with its start time, scene and length, and each audio clip. A segment without a picture is marked **black** and a clip that will not be heard **muted**.

What the film contains:

- **Picture**: every shot and clip in the timeline's order and at its length, cut on whole frames. A shot or clip without a take is black for its length, so the film keeps the timing you see on the timeline; the sheet lists them under **Without a picture, black in the film** (Without a picture, black in the film).
- **Sound**: the tracks' shared settings apply: a muted track is silent, and each track's volume multiplies its clips' volume, together with each clip's own volume and fades. Your solo and the clips' own playback mutes do not apply. Audio clips from other stories in the project are left out.
- **Length**: the sound is exactly as long as the picture. If the audio clips end before the last shot, the rest is filled with silence; if they run past it, they are cut at the last frame.

### The order of the film

The film has the timeline's order: the scenes in the story's order, and each scene's shots in theirs. Three rules decide the cases where that could be unclear. The exports follow the same rules, so an export's cuts are the film's.

- **Shots with the same place.** A scene's shots are ordered by their place in the scene. Two shots can share a place number if they were made at the same moment and never moved; they then go by name ("Shot 10" before "Shot 2": character by character, not by number), and shots with the same name by their internal id. This is the order the timeline, the storyboard and the shot list show. Moving a shot gives every shot in its scene its own place.
- **A shot or clip with takes but none selected.** The film uses the newest take (the highest take number), which is the one the timeline shows. Select a take to decide it yourself; a selected take always wins.
- **A shot with one clip whose takes were made before the shot had clips.** The film shows the shot's take there, as the timeline does.

Flimmer renders one story, the one on the timeline.

Click **Render**. The film is rendered with ffmpeg: on your Flimmer server, or, when Flimmer works on this Mac, with the ffmpeg that the app carries; the sheet's footer says which (**The film is rendered with ffmpeg on this Mac. It calls no AI service and costs nothing.**, The film is rendered with ffmpeg on this Mac. It calls no AI service and costs nothing). The sound of the film is always 48 kHz stereo, whatever the sample rates and channels of your clips are: the mix is laid over a bed of silence that is exactly as long as the film, so films rendered from Flimmer can be put one after another in an editing app without a gap or an overlap in the sound. You can close the sheet while it works; the **Export** button shows the progress. When it is done, click **Save the Film…** to save it. The film is also saved among the project's assets.

If the render fails, the sheet says why in a sentence you can act on: a file in the timeline could not be read (**A file in the timeline could not be read…**), the disk ran out (**The disk ran out of space during the render…**), a file is in a format the server does not open (with the file's name), ffmpeg could not be started, or, for anything else, **The render failed. The details are in the server’s log.** ffmpeg's own output, which names files and folders on the server, is written to the server's log only and is never sent to the app.

## Exporting to an editing app

**File › Export** has the exports, in this order:

- **Final Cut Package…**: see [A Final Cut package with its media](#a-final-cut-package-with-its-media);
- **Final Cut Pro / Premiere (FCPXML)…** (`.fcpxml`);
- **EDL (CMX 3600)…** (`.edl`);
- **DaVinci Resolve (XML)…** (`.xml`);
- **Subtitles (SRT)…** and **Subtitles (WebVTT)…**: the story's subtitles, see [Transcripts](#transcripts);
- **Storyboard as PDF…**: see [Storyboard and shots](09-storyboard-and-shots.md#exporting-the-storyboard-as-pdf);
- **Render Video…**.

The timeline's own **Export** button has the same formats, the package as **Final Cut Package with Media (zip)…**, and **Subtitles for the Story**.

Each edit file describes the story's edit, made by the server (or Flimmer's helper on this Mac), and is saved where you choose. All have the shots in the timeline's order ([The order of the film](#the-order-of-the-film)), cut on the same frames as a rendered film, at the project's frame rate and resolution. A shot with several clips is exported clip by clip, each with its selected take and its in-point. Deleted shots are left out. Exporting is free.

| | FCPXML | EDL | DaVinci Resolve XML |
|---|---|---|---|
| Picture, in order, with in-points | yes | yes | yes |
| A shot without a take | a gap of its length | a black event | an empty stretch |
| Audio clips with position and trim | yes, as connected clips | no | yes, one track per Flimmer track |
| Volume | clip × track, in dB | no | clip × track |
| Fades | yes | no | no |
| A muted track | its clips are disabled | no | the track is disabled |
| Track names | as audio roles | no | no |
| Media | `media/<file>`, beside the export | file names only | `media/<file>`, beside the export |

- **FCPXML** is version 1.11 and carries the whole timeline. Clips of a muted track are included but disabled, so you can turn them on in the editor. Every take of a [group of takes](#groups-of-takes) is included; the ones that are not active are disabled. Flimmer's own ids and exact values are stored as metadata on each clip, so a Flimmer-aware importer can restore tracks, volumes and links to shots. The file is checked against Apple's document type definition (DTD) for FCPXML 1.11, which says the structure is allowed. It has not been test-imported into Final Cut Pro.
- **Where the media are.** An FCPXML or a DaVinci Resolve XML from a Flimmer server names each media file as `media/<file>`: it expects the files in a folder called `media` beside it, and it never contains the server's own folder paths. The save dialog says so: **The file expects the media files to be in the folder media next to it; choose Final Cut Package with Media (zip) to include them.** The package is the same FCPXML together with that folder. When Flimmer works on this Mac, the media are already on your Mac, and the plain files point straight at them in Flimmer's library, so they open in an editor here without relinking (the dialog says so); use the package to move the edit to another computer. Whether DaVinci Resolve finds media by a relative path has not been tested; if it asks, point it at the `media` folder.
- **EDL** carries cuts only: the picture, one event per clip. A CMX 3600 EDL has no room for tracks, volume or fades, and Flimmer writes no audio events.
- **DaVinci Resolve XML** is the Final Cut Pro 7 XML that Resolve imports. It has not been test-imported into DaVinci Resolve.

How each file states the frame rate:

| Project's frame rate | FCPXML | EDL | DaVinci Resolve XML |
|---|---|---|---|
| 24, 25, 30, 50, 60 | `frameDuration="1/25s"` | timecode counts 25 frames a second | `timebase` 25, `ntsc` FALSE |
| 23,976 | `frameDuration="1001/24000s"`, every time a whole number of 1001/24000 s | timecode counts 24 frames a second | `timebase` 24, `ntsc` TRUE |
| 29,97 | `frameDuration="1001/30000s"` | timecode counts 30 frames a second | `timebase` 30, `ntsc` TRUE |

(The 25 in the first row stands for the project's rate.) The timecode in all three is non-drop at every rate (FCPXML says `tcFormat="NDF"`, the EDL `FCM: NON-DROP FRAME`). An EDL has no field for the frame rate, so at 23,976 and 29,97 Flimmer adds a comment line under the header that names it, for example `* FRAME RATE: 23.976 (24000/1001). NON-DROP TIMECODE COUNTING 24 FRAMES PER SECOND`. Set the same frame rate in the editor's project before you import an EDL.

The FCPXML at 23,976, 25, 29,97 and 50 frames per second, in 1080p, 4K and vertical, is checked against Apple's DTD like the 24 one.

### A Final Cut package with its media

**File › Export › Final Cut Package…** saves the story on the timeline as one zip file that opens on another computer: the same FCPXML as above, and a folder `media` beside it with every picture, video and audio file the timeline uses. The FCPXML refers to the files in that folder, so nothing needs relinking. The same command is **Final Cut Package with Media (zip)…** in the timeline's **Export** button, **Tools › Project › Final Cut Package…** in the toolbar's **Tools** button, and "Final Cut-paket" in the command palette (⌘K).

1. Choose the command in any mode; it exports the story of the selected scene.
2. Choose where to save the zip. The name suggested is the project's, for example "Blood on the Linen – Final Cut-paket.zip".
3. A sheet shows the progress: first **The server is packing the timeline and its media…**, then how much has been fetched, in percent and megabytes. **Cancel** stops it; nothing is left where you were saving.
4. When it is done the sheet says **The package is saved**. **Show in Finder** shows the file. Unzip it and open the `.fcpxml` file in Final Cut Pro.

If the export fails, the sheet says why and the file you chose is not written (a file that was already there is left as it was): the package is too large to fetch in one piece (export one story at a time), you are not a member of the project, the server cannot be reached, or the server is too old to make packages. A media file that is missing on the server is left out and listed in `missing-media.txt` in the zip. Everyone in the project can export, viewers too. The export is made on the server and costs nothing.

A shot whose picture is an animated GIF or PNG is in the package as its first frame, a PNG file named `….first-frame.png`: that is the picture the rendered film shows, and every editing app opens it as a still.

**Media the server left out.** The server puts only your own files on it into an export. A stored media file that is not one of them (another workspace's file, a file missing on the server, or an address outside the server) is left out and never read, and the result says how many, for example **3 media files were left out: they are not your files on the server (another workspace’s files, files missing there, or addresses outside the server), so the server did not read them. The server says how many, not which.** That goes for a rendered film, the edit files, the Final Cut package and batch export. The server says how many files it left out, not which.

## Batch export with presets

**Tools › Production › Export Presets and Batch Export…** (⇧⌘E) exports files per scene with a saved preset.

- **Built-In** presets: **YouTube (1920 × 1080)** and **Cinema (2048 × 858)**. Duplicate a built-in preset to change it.
- **New Preset** under **Your Own**: choose the format (Final Cut Pro XML, EDL, CSV or JSON), **Resolution**, **Quality**, a **File Name Template** (with `{project}`, `{scene}`, `{shot}`, `{take}` and `{date}`), **Include Dialogue** and **Include Shot Details**, and an optional **Watermark** with text or an image address, **Position**, **Opacity** and size.
- **Batch Export**: tick the scenes and click **Export 3 Scenes**. The server makes one file per scene. Save them one at a time, or all at once with **Save All…**.

The presets offer only the formats batch export makes. A storyboard's PDF is made with **Export PDF…** at the top of the storyboard ([Storyboard and shots](09-storyboard-and-shots.md#exporting-the-storyboard-as-pdf)). Presets are shared in the workspace. Exporting is free.
