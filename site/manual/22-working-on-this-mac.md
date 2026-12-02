# Working on this Mac

Flimmer works on its own on your Mac: no account, no server and nothing to install besides the app. This chapter is about that way of working, **Work on This Mac**: what works, what needs a server, where your work is kept, how it is backed up and how you get it back.

You choose it at the first start ([Getting started](01-getting-started.md)) and can change it later under **Flimmer › Settings… › Way of Working** (see [App settings](18-app-settings.md#way-of-working)).

## What needs a server

Only what is about other people:

| | On this Mac | With a server |
|---|---|---|
| Projects, canvas, storyboard, shot list, library | Yes | Yes |
| Screenplay with versions, comments and export | Yes | Yes |
| Timeline, rendering a film file, hand-over to Final Cut Pro, Premiere and DaVinci Resolve | Yes | Yes |
| Production planning and call sheets | Yes | Yes |
| AI features: images, video, upscaling, lip sync, talking portraits, text, the Copilot | Yes, with your own keys | Yes, with the workspace's or the server's keys |
| ElevenLabs voices (voice-over, radio plays) | Yes, with your own key | No |
| The agent API, Glimmer and Jämmer | Yes | Yes |
| Presence: who is online, other people's cursors and selections | No | Yes |
| Members, roles and invitations | No | Yes |
| Team chat | No | Yes |
| **Send to ComfyUI** | No | Yes |

Where a feature needs a server, Flimmer says so in its place, for example **Members, roles and invitations by email are there when Flimmer is connected to a server.** or, in the team chat, **Team chat is for people who work in the same project on a Flimmer server.** Comments and notifications still work, for your own notes. ComfyUI is not there because ComfyUI fetches the picture from the Flimmer server, and on this Mac there is none it can reach.

Without an internet connection, everything except the AI features works.

Switching to a server does not move your projects there. The projects on this Mac stay on this Mac and are there again when you switch back. To take a project along, export it as a project package ([Projects](03-projects.md)). Working together is described in [Collaboration](16-collaboration.md), and the server in [Running your own server](15-running-the-server.md).

## How it works

Flimmer opens straight into the project browser, in a workspace named after you. There is nothing to sign in to. While it starts, the window says **Starting Flimmer** and **Opening the projects on this Mac…**. If it cannot start, it says **Flimmer could not start**, with **Try Again**, **Show Folder** and **Connect to a Server Instead**.

Behind the scenes Flimmer runs the same server program as a Flimmer server, as a helper inside the app, with its own database. The helper starts with Flimmer and stops when you quit. It listens only on this Mac (127.0.0.1) and answers only Flimmer itself: every request must carry a secret that Flimmer makes up anew at each start, and requests from web pages are refused. Other programs on your Mac, Glimmer and Jämmer included, get nothing from it. When Flimmer works with Jämmer or Glimmer, it fetches the sound or picture itself and hands the other app the file. If the helper stops while you work, Flimmer starts it again and says **Flimmer is restarting its local server. Your saved work is still there.**

**Quitting with paid work running.** Paid work is done by the helper, and it stops when the helper does. So while something paid is running, quitting asks first: **Quit Flimmer?** with what is running, for example **2 paid jobs are running on this Mac: 1 radio play and 1 image.** and **If you quit now they are stopped, and what has already been paid for may be lost.** The kinds it names are images, videos, upscales, lip syncs, talking portraits, image analyses, workflows (quick actions), voice-overs, radio plays and runs of the text model; anything else is counted as another job. **Cancel** is the default and Esc; **Quit Anyway** needs a click. If Flimmer cannot tell what the jobs are within a second, it says only how many. Switching to a server stops the helper too, and asks the same, with **Switch Anyway**. A radio play keeps the lines it had made ([Audio tools](13-audio-tools.md)).

**Quitting saves the canvas first.** Changes on the canvas are saved about two seconds after you make them. When you quit, Flimmer first sends what is not saved yet in every open project, and only then stops the helper, so the last edits before ⌘Q are kept. It waits at most 8 seconds for those saves, so quitting never hangs on them. What the helper did not take by then is kept on this Mac and sent when you open the project again ([The canvas](04-canvas.md)). Screenplay text is written to this Mac as you type and kept until it is stored ([Screenplay](11-screenplay.md)).

## Film and sound work on this Mac

The Flimmer app carries its own copy of **ffmpeg**, the program that does the film and sound work on a Flimmer server. So these work on this Mac too, with nothing to install:

- **rendering the timeline to a film file**, as H.264 with AAC sound (MP4) or as ProRes (MOV); the render sheet says **The film is rendered with ffmpeg on this Mac.** See [Timeline](10-timeline.md);
- **lip sync** with your fal.ai key, which trims the shot's video and sound here before they go to fal;
- **thumbnails for video files you upload**;
- **sound files in every format the timeline takes**: MP3, WAV, M4A, AAC, Ogg, FLAC and AIFF. Flimmer converts them to WAV when you add them;
- **the Copilot listening to a part of a sound clip.** The clip is cut on this Mac, but the listening itself is done by a cloud model: the part is sent to OpenRouter, and through it to Google's model, with your own OpenRouter key. Flimmer asks before the first time and sends nothing until you have allowed it ([Copilot and assistants](06-copilot-and-assistants.md)).

On this Mac, H.264 and AAC are encoded by macOS itself; on a server they are encoded by the server's ffmpeg. The films have the same frames and the same sound mix either way, but the files are not identical, and a film rendered on this Mac is usually somewhat larger at the same quality. Set the bit rate in the render sheet if you need a certain size.

If Flimmer says **This needs ffmpeg**, the copy you are running was built without it, which only happens with a development build.

ffmpeg is free software under the GNU Lesser General Public License. **Help › Licenses** shows that license and those of everything else that comes with Flimmer ([Licenses and acknowledgments](23-licenses-and-acknowledgments.md)).

## Your AI keys

Flimmer comes with no AI of its own and no keys. Each AI feature calls a provider with a key that you add, and you pay that provider directly. On this Mac you can add a key for ten providers:

| Provider | What in Flimmer uses its key |
|---|---|
| **OpenRouter** | Text: the Copilot, the screenplay tools (analysis, rewriting, the AI writer, breakdowns, continuity) and suggested scene order. Image analysis. The image models OpenRouter offers, such as Gemini. |
| **fal.ai** | Image and video models, lip sync, upscaling and the canvas's quick actions (**Quick Actions**). |
| **OpenAI** | The image models GPT Image 2.6 Flare and Sunburst. Text, the Copilot and the screenplay tools when your text model is OpenAI's. |
| **ElevenLabs** | Voices: voice-over and radio plays. Only here, on this Mac: the key is your own and may not be shared, so it is never offered against a server. |
| **Google (Gemini)** | The image models Nano Banana 2.1 and Nano Banana 2 Lite, video with sound from Gemini Omni Flash, and text when your text model is Google's. |
| **Anthropic**, **xAI**, **Berget**, **Grunden** | Text, when your text model is at that provider. |
| **Hedra** | Talking portraits: a shot's still image and the sound under it become a film of the person speaking. |

You need only the keys for what you use. A practical start is one OpenRouter key; add fal.ai for video and lip sync, and ElevenLabs for voices. [AI services, keys and costs](07-ai-services-keys-and-costs.md) says what each costs and which have answered a real call.

**To add a key,** open **Flimmer › Settings… › Way of Working**. Under **AI Keys** there is a row for each provider, with what it is used for. Paste the key into the row's field and click **Save**. You can fill in several rows first: **Save** saves every field you have filled in. The same rows are on the **API Keys** tab of the workspace settings.

- **A saved key is never shown again.** Its row shows that there is one, with the last four characters. To replace a key, paste the new one and click **Save**. **Delete** asks **Delete the … key from this Mac?** and then deletes it from the keychain; this cannot be undone.
- **Where the keys are kept:** in the **macOS keychain** on this Mac, one item per provider (`local-ai-key.` and the provider's name) and one per custom model you add (`custom-model.` and its id), and nowhere else. Flimmer hands them to its helper in memory each time the helper starts, and again whenever you change one. They are never written to a file or into the database, they are not in the backups, and a key is sent to nobody but its own provider.
- **A saved key applies at once.** Flimmer hands the new key to its helper while it runs; nothing is restarted. A generation already running goes on with the key it started with, and the next one uses the new key. Removing a key works the same way.

Every paid action asks first and shows the estimated price ([AI services, keys and costs](07-ai-services-keys-and-costs.md)).

### What fal keeps of your material

Under the fal.ai row Flimmer says what happens to your material at fal, with links to fal's own terms and privacy policy. This is what Flimmer does and what fal's own documentation says; Flimmer cannot see into fal, so it promises nothing on fal's behalf.

- **What you generate** (an image, a video, an upscaled image) is kept by fal at an address that anyone who has the address can download from. With every request Flimmer asks fal to remove the result after **one day**, and it fetches the result to your own storage as soon as the job is done. Flimmer never shows or stores fal's address.
- **Pictures you send along** (a reference picture, a picture to make video from, a picture to upscale) go inside the request, not to an address. fal keeps requests in its request history, 90 days by default.
- **Lip sync** uploads the shot's video and sound to fal's storage. Flimmer asks fal to keep them private and removes them after the job.

### When a key is missing

A feature whose key you have not added says so before anything is sent, and nothing is charged: **This needs a key from fal.ai.** **Add the Key…** opens the settings at that provider's row. In the prompt bar the same notice takes the place of the send button; with no video model to choose it says, for example, **Video needs a key from fal.ai eller OpenAI.**

The model menus show only the models of the providers you have a key for.

## What is not there yet

- **Google's Veo video models with a key from Google directly.** That connection never produced a video and has been removed, also from Flimmer servers. Veo is offered through fal.ai. A Google key covers Google's own image models, Gemini Omni video and text (above).
- **The AI features have not all been tried on this Mac in this version.** They are the same server program and the same calls as on a Flimmer server, and each sends your picture, video or sound to the provider itself, so the provider never has to reach your Mac. If one of them fails where it works on a server, that is a fault: please report it.

## Where your work is kept

Everything is in Flimmer's own folder on this Mac:

```
~/Library/Containers/com.brattoo.flimmer/Data/Library/Application Support/Flimmer/
    Local/              your projects
        pgdata/         the database: projects, canvases, scripts, shots, plans, settings
        uploads/        your media: images, video and sound
    Backups/            the automatic backups
        flimmer-<date>.tar.gz       a copy of the database
        flimmer-<date>.media.json   the list of media files that copy goes with
        media/                      the media files of all backups, under their own names
```

To open it, click **Show Folder** under **Settings… › Way of Working**. The line below the button shows the path. You can also choose **Go › Go to Folder** in Finder and paste the path above. The `Library` folder is hidden in Finder, which is why you do not find it by browsing.

Do not change files in `Local` or `Backups` while Flimmer is running.

## Backups

Flimmer backs up your work by itself.

- **How often:** every five minutes when something has changed, and when you quit. When nothing has changed, no backup is made. **Back Up Now** under **Settings… › Way of Working** makes one at once.
- **How many are kept:** the ten latest, and the latest of each of the last seven days. Older ones are removed. The latest copy from before an update of the database (below) is kept until the next update, whatever its age.
- **Before an update of the database:** when a new version of Flimmer needs to update the library's database, it first makes an ordinary backup named after the update, for example `flimmer-20261125T101500123Z-before-0012.tar.gz`, reads it back and checks it, and only then updates. The project browser then says once **The database was updated to version 12. A copy from before the update is in Backups.** If the copy cannot be made, for example because the disk is full, nothing is updated: Flimmer shows **The projects need to be restored** with **Flimmer couldn't make a copy of the database before the update, so it wasn't updated. Your library is as it was.** Make room or fix the folder, then start Flimmer again.
- **What is in them:** the database **and your media**. Each backup is a copy of the database together with the images, video and sound it refers to, exactly as they were at that moment. A file you have deleted since is still in the backups from before, for as long as those backups are kept.
- **Where:** in `Backups`, beside your projects (above).

**Settings… › Way of Working** shows **Latest backup**, with the time, and **The backups take**, with the room they take on the disk. **Show Folder** beside it opens the `Backups` folder.

**A known limit:** a backup notices that a media file has changed by its size and its modification time, not by its content. A file whose content changes while both stay the same (which ordinary programs do not do, but a damaged disk can) is taken to be unchanged.

### The room they take

The backups of your media take almost no room. A backup does not copy an image or a video: on the Mac's file system (APFS) the copy shares its storage with the original, and only takes room of its own for a file that you later delete or change. The same file is kept once, however many backups refer to it.

Should the Mac refuse to share the storage, Flimmer makes ordinary copies instead, so the backup is still complete; the media then take their size once more in `Backups` (once, not once per backup). The settings say which it was: **The latest backup cloned the media files**, or that it **copied the media files**.

What does take room is the copy of the database in each backup: about 5 MB each for a small library, more as the library grows.

Finder counts the shared media in full, so the `Backups` folder looks about as big as your media. The figure in Flimmer's settings is what the folder really takes.

### What backups protect against

- **Flimmer crashes or is force-quit:** nothing you have done is lost, with or without backups. Every change is saved as you make it, and the database repairs itself the next time Flimmer starts.
- **Power loss, or the whole Mac crashes:** this is the one case that is not guaranteed. The database is not forced onto the disk after every change, so the last few changes can be lost, and in the worst case the database does not open afterwards. Then you restore the latest backup and lose at most what you did since that copy: a few minutes of work.
- **A media file that disappears** (deleted by mistake in Finder, lost by a clean-up or sync tool): Flimmer notices and can put it back from the backups ([If media files are missing](#if-media-files-are-missing)).
- **A lost or broken disk, or a lost Mac:** the backups are on the same disk as your projects, so they do not help. Include the whole `Flimmer` folder in your own backups, for example Time Machine.

## Restoring a backup

Flimmer reads every table of the database each time it starts, which takes a fraction of a second, so a part damaged by a power failure is found then and not in the middle of your work. If the database is missing, does not open, or has a part that cannot be read, Flimmer shows **The projects need to be restored** instead of the project browser:

- **Restore from the Latest Backup (…)** (with its date) puts back the newest backup that opens, and Flimmer starts as usual. Both come back: the database, and any media file of that backup that is missing from `uploads`. What was done after that backup is gone.
- A damaged backup (cut short or changed on the disk since it was made) is never offered. Flimmer reads every backup in full against the length and checksum it noted, and says how many are damaged: **1 backup is damaged and is not offered for restoring.** The damaged copy stays in the `Backups` folder.
- **Show Folder** opens the folder in Finder.
- **Start Over with an Empty Library…** starts without projects, after a confirmation.

Nothing is deleted by any of these:

- the database that did not open is moved aside in `Local`, as `pgdata.broken-` and a date;
- a media file that differs from the one in the backup is replaced by the backup's, and the other one is moved to a folder beside `uploads`, named `uploads.replaced-` and a date;
- media files that the backup does not know, for example ones you added after it, stay where they are.

A restore only puts back the files that belong to the backup you restore. A file you had deleted before that backup was made does not come back.

**To go back to an older backup on purpose,** quit Flimmer, move the `pgdata` folder out of `Local`, start Flimmer and choose **Restore from the Latest Backup**. To pick a copy older than the latest, first move the newer copies out of `Backups`: each `.tar.gz` file together with the `.media.json` file of the same name. Leave the `media` folder where it is.

## If media files are missing

Sometimes the database is fine and a media file is gone: an image, a video or a sound that a project uses is no longer in `uploads`. Flimmer checks for this when it starts, before every backup and when you open **Settings… › Way of Working**, by comparing every file your projects refer to with the files on the disk.

When nothing is missing, the settings say nothing about it. When something is, a line appears under the backup figures, for example **3 media files are missing. 2 can be restored from the backup.**, with the names of the files below it.

Click **Restore Missing Files**. Flimmer copies each missing file back from `Backups/media` to its place and then tells you what it did, for example **2 media files were restored from the backup.** Nothing is deleted and nothing is overwritten.

- **A file that cannot be restored** was never in a backup: it was added after the latest backup and lost before the next one. The button is dimmed when none of the missing files is in the backups. If you have the file elsewhere, add it to the project again.
- **A missing file is not forgotten.** As long as a project refers to it, the backups keep their copy, also when the older backups are removed.
- **By hand:** a file is in `Backups/media`, in the same subfolder and under the same name as in `uploads`. Quit Flimmer and copy it back.
