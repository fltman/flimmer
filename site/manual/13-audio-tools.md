# Audio tools

Flimmer can give a film its voices before anyone records a line: narration with **Voice-Over**, the dialogue of whole scenes as a radio play with **Radio Play**, and pictures and sound together as an **animatic**. **From Script to Animatic** builds all of it from a screenplay in one go.

You find the tools under **Tools › Sound and Animatic**, and in the command palette (⌘K).

## Voices: only on this Mac

Voices are generated with ElevenLabs, **only when Flimmer works on this Mac** (**Work on This Mac**), with your own ElevenLabs key under **Settings › Way of Working › AI Keys** ([AI services, keys and costs](07-ai-services-keys-and-costs.md)). ElevenLabs' terms make an API key personal: it may not be shared, and on a server a workspace's key would be used by all its members. So against a Flimmer server there are no voices: the voice list, voice-over generation, radio play generation, Eleven v4 and cloned voices are not offered, the server sends nothing to ElevenLabs, and a request that comes anyway is refused with **ElevenLabs is available only when Flimmer runs on its own on this Mac, with your own key.** A key a workspace stored for ElevenLabs earlier is left as it is on the server, unused.

Everything else in this chapter (radio play scripts, placing sound on the timeline, animatics, From Script to Animatic) is free and works in both modes.

## Costs

ElevenLabs charges per character. Before every generation Flimmer shows how many characters will be sent (**Costs ElevenLabs characters: about … characters.**, Costs ElevenLabs characters: about … characters) and an estimate in US dollars, and asks you to confirm with a button such as **Generate (costs about $0.12)**. Nothing is sent before you confirm. The estimate uses ElevenLabs' own price for the voice model, from its API page ($0.08 per 1,000 characters for Text to Speech, in US dollars and the same under every plan), with no conversion ([App settings](18-app-settings.md)). That is Eleven Multilingual v2's price, which Flimmer sends through Text to Speech. Eleven v4 goes through ElevenLabs' Text to Dialogue, which has no listed price, so its price is **unknown**: the line beside the button says **Eleven v4 goes through ElevenLabs’ Text to Dialogue, which has no listed price: the price is unknown.**, and the confirmation is the one for an unknown price. ElevenLabs costs are not included in **Project Costs**.

## Voice-over

**Tools › Sound and Animatic › Voice-over…** (⌥⌘V) generates narration.

1. Under **Voice**, choose the model under **Voice Model**: **Eleven Multilingual v2** or **Eleven v4**, ElevenLabs' newest, which Flimmer sends through ElevenLabs' Text to Dialogue API in parts of at most 2,000 characters that are joined into one clip. Eleven v4 is built from the documentation and not tried with a real call, and the line under the picker says so. Then choose a voice. Your own cloned voices are marked **cloned voice** in the list. **Preview the Voice** plays ElevenLabs' sample, for free. If the voices cannot be loaded, type an ElevenLabs voice ID instead.
2. Adjust **Stability** (Stability: from **Varied**, varied, to **Stable**, stable) and **Similarity** (Similarity to the original voice: **Low** to **High**).
3. Under **Text**, optionally pick the **Scene** the narration belongs to, and write the text, up to 5,000 characters. **Get the Scene’s Dialogue** fills in the dialogue of the scene's shots.
4. Click **Generate…** (⌘Return), check the number of characters, and confirm.

The new clip plays at once and appears in the list on the left. Right-click a clip for **Play**, **Use the Text Again** and **Delete…**. The playback bar at the bottom pauses, resumes and stops.

To use a clip in the film, select it and choose **Put on the Timeline**:

- **At the Start of the Scene**: linked to the scene's first shot, so the sound follows the shot when you re-cut;
- **At the Start of the Timeline**;
- **At the Start of a Scene**: pick a scene.

Placing sound on the timeline copies it into the project's audio tracks and is free. Deleting a voice-over later does not affect copies on the timeline.

## Radio play

**Tools › Sound and Animatic › Radio Play…** (Radio Play…) turns the dialogue in the shots of one or more scenes into a radio play, line by line, with a voice per character.

![The Radio Plays sheet before the first radio play: No Radio Plays on the left with New Radio Play, and No Radio Play Selected on the right](../screens/radio-play.webp)

### Creating a radio play

1. Click **New Radio Play** and give it a **Name**.
2. Tick the **Scenes** to include.
3. Click **Create Radio Play**. This is free.

Each speaker's line becomes a line of its own. Write a shot's dialogue as `NAME: line`, one speaker per line, and NAME becomes the speaking character, so a shot where Anna and Erik talk gives one line for Anna and one for Erik. A line without a name continues the previous speaker's line, or is read by **Narrator** when no one has spoken yet in the shot. Directions in parentheses, such as `(tyst)`, are not read.

### Casting and generating

- Under **Casting**, choose a voice for each character, and click **Save Casting**. Characters without a voice of their own get the voice that the sheet names. **Roles you have not saved stay** when you choose another radio play: Flimmer asks **Save the roles in “…”?** with **Save** (the default), **Discard** and **Cancel**, which keeps both the selection and the roles. **Done** and Esc ask the same while something is unsaved. The name is saved with Return or when you leave the field.
- **Voice Model** chooses the model for every line, as in voice-over.
- **Lines** lists every line with its character, voice, text and length. Play a single line with its play button once it has been generated.
- Click **Generate…**. The lines that have no sound yet are sent to ElevenLabs, one at a time. Flimmer shows how many lines and characters that is, and the price of just those (or that the price is unknown, as for Eleven v4), and asks you to confirm. A long radio play can take several minutes.
- **Each line is kept as soon as it is made.** If Flimmer is quit, or its helper stops, in the middle, the lines already made (and paid for) stay with the radio play; only the line that was on its way can be lost. The radio play is then a draft again, and **Generate…** makes only the lines that are still missing, and asks only for them.
- **Generating again makes only what has changed.** A line keeps its sound while its text, its voice and the voice model are the ones it was made with. A line whose voice you have changed, or a voice model you have changed, is made again, and its old sound stays until the new one has come. When every line has its sound, **Generate…** is grayed out.
- **While it is being generated** the button is grayed out and the sheet says **Generating. Lines done: 2 of 5.**, read again after 2, 4 and 8 seconds and then every 15 seconds. This also holds when you open the sheet while a generation is going.
- **Cancel**, beside the button while it is being generated, stops the generation before the next line. The line already on its way is paid for: it is finished and saved, and the sheet says **Stopped. 2 of 5 lines are done and saved.**. **Generate…** later makes the rest.

The status shows **Draft**, **Generating…**, **Done** or **Failed**.

### Using it

- **Play All** plays the lines back to back.
- **Put All on the Timeline** places all lines in order, with the same choices as for a voice-over. It needs every line to have sound.
- **Delete Radio Play…**, at the top of the radio play beside its name and status, deletes the radio play. Generated sound already on the timeline stays. A radio play that an animatic uses cannot be deleted until the animatic is deleted.

### The cloned-voice mark

A voice-over or a radio play line made with one of your own cloned voices is marked when it is put on the timeline: the clip's mixer says that it was **Made with a cloned voice: …**, and **The mark stays with the clip in exports, in the project package and in Jämmer, and a take of the clip gets it too. It cannot be removed.**

## Animatics

**Tools › Sound and Animatic › Animatics…** (⌥⌘A) plays a scene's shots in sequence, with a radio play as sound, and exports the result as a QuickTime film. Everything happens on your Mac and is free.

![The animatic editor with Animatic 1 chosen: the viewer, the transport, the name, the frame rate and the radio play as sound, and the list of shots with how each is shown and its length](../screens/animatic.webp)

### Creating an animatic

1. Click **New Animatic** and give it a **Name**.
2. Choose **Radio Play as Sound**, or **None**.
3. Tick the **Scenes**. Their shots are added in scene order with their lengths, or 3 seconds where none is set.
4. Click **Create Animatic**.

Each shot shows its selected take's image.

### Editing

- The viewer shows the current frame. **Play**, **Go to Beginning**, and drag the position slider. Beside the timecode, the frame number (**frame 48**) counts at the animatic's own frame rate.
- **Frame Rate**: 12, 24, 25, 30 or 60 fps.
- **Sound**: change the radio play.
- Each shot row has a transition, **Cut** or **Dissolve**, and a length in steps of 0.5 seconds. Drag rows to reorder them, and remove them with the minus button (**Remove from the Animatic**). Double-click a row to show it in the viewer.
- **The viewer never flashes.** It changes picture at most three times a second, and so does the marked row: a shot that comes less than a third of a second after the last change is skipped in the viewer, which goes straight to the shot that is due when the third of a second is over. The time, the sound and the length are as usual, and the exported film has every shot. A shot shorter than a third of a second has a small warning triangle in its row: **Shorter than a third of a second. The viewer may skip it so that the picture does not flash too fast. The export keeps it.**
- **Add Shot** adds one shot, or **All Shots in …** (a scene), after the selected row.
- **Update Pictures** fetches each shot's current take image, without changing the lengths.
- **Save** (⌘S) saves; **Revert** throws away unsaved changes, as a step that ⌘Z takes back.
- **Undo**: every change is a step in the animatic's own undo history, named in **Edit › Undo** while the animatic is open: **Remove shot**, **Change Order**, **Change Length**, **Change Transition**, **Add Shot**, **Rename**, **Change Frame Rate**, **Change Sound** and **Update Pictures**. Several clicks on a length in a row are one step. ⌘Z here never undoes something in the project window behind the sheet. Saving keeps the history: ⌘Z after **Save** makes the animatic unsaved again.
- **Done**, Esc, and choosing another animatic in the list ask **Save the changes to “…”?** when something is unsaved: **Save** (the default), **Discard**, or **Cancel**, which leaves the animatic open with your changes.
- **More › Mark as Done** sets the status. **More › Delete Animatic…** deletes it; the shots and the radio play are not affected.

### Exporting a film

**Export Video…** makes an H.264 QuickTime film (`.mov`) at 1280×720 and the chosen frame rate, with the radio play mixed in, on this Mac. Images are fitted on black; shots without an image show their name. Flimmer shows the progress, and when the film is done it says **Exported …** with **Show in Finder**. Finder opens only when you press the button: Flimmer never brings another app forward by itself. **Cancel Export** stops it.

## From script to animatic

**Tools › Sound and Animatic › From Script to Animatic…**, also in the screenplay's **Screenplay Tools** menu, turns a screenplay into scenes, shots, a radio play and an animatic in one go. It calls no AI model (**Free – no AI model is called**, Free – no AI model is called): the screenplay is read as it is saved, on your Mac.

1. **Screenplay**: choose the screenplay and a **Name of Radio Play and Animatic**. If the project has several stories, choose where **Put New Scenes In**.
   - **Make shots of the action too (without a line)**.
   - **Merge consecutive action into one shot**.
2. **Review scenes and shots**: every scene heading becomes a scene and every line of dialogue a shot, with an estimated reading time as its length. Each item is tagged **new**, **exists** or **skipped**. Untick what you do not want, and edit names and lines.
3. Click **Create Scenes, Shots, Radio Play, and Animatic**. Progress is shown for scenes, shots, the radio play and the animatic.
4. **Done**: the summary, and **Open Radio Play…** and **Open Animatic…**.

Things that already exist are matched by name and content, so running it again never creates duplicates, and **Try Again** continues where it stopped.

The only step that costs is generating the voices (**The only thing that costs: generating the voices**), which this tool does not start. The last page shows the ElevenLabs estimate; open the radio play to cast and generate it, when Flimmer works on this Mac.

## Processing a clip in Jämmer

Flimmer doesn't edit sound itself, but Jämmer, the audio editor of the same family, does. Two ways lead there, both free in Flimmer:

- **Edit in Jämmer** on a clip on the timeline opens it in Jämmer; every save there comes back as a new take ([Timeline](10-timeline.md#edit-in-jammer)).
- With Jämmer running, select a clip and ask the Copilot, for example "Turn up the volume and add an echo to this clip" (turn it up and add an echo). The result comes back as a new **take** of the clip at the same place, in its group of takes, with the original muted; ⌘Z takes it back in one step.

Both are described in [Working with Glimmer and Jämmer](14-glimmer-and-jammer.md).
