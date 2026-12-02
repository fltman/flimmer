## What is Flimmer?

Flimmer is a native macOS app for making films with AI. A project holds an infinite canvas for images, video and ideas, a storyboard and a shot list, a timeline that renders a finished film, a screenplay editor in film format, and production planning with shoot days, crew and call sheets. You generate images, video and voices with the AI providers you choose, on your own keys. Flimmer works on its own on your Mac, with no account and no server; with a Flimmer server, your team works in the same project at the same time.

The [manual](manual/01-getting-started.md) describes every part of it.

## What do I need to run it?

- A Mac with Apple silicon.
- macOS 27 or later.
- An API key of your own, if you want the AI features. Everything else works without one.

That is all. At the first start, choose **Work on This Mac**: there is no account to create and no server to install, and your projects are saved on your Mac. See [Getting started](manual/01-getting-started.md) and [Working on this Mac](manual/22-working-on-this-mac.md).

## Do I need a server?

No, not to work on your own. A Flimmer server is for working **together**: several people in the same project at once. Everything else works on your Mac alone.

| | On this Mac | Needs a server |
|---|---|---|
| Canvas, storyboard, shot list, screenplay, production | Yes | |
| Timeline and rendering a film file | Yes | |
| AI features (images, video, upscaling, lip sync, talking portraits, text, the Copilot) | Yes, with your own keys | |
| ElevenLabs voices | Yes, only here | |
| Glimmer, Jämmer and the agent API | Yes | |
| Presence: who is online, live cursors | | Yes |
| Members, roles and invitations | | Yes |
| Team chat | | Yes |
| Sending a picture to ComfyUI | | Yes |

Every team runs its own server; there is no hosted server and no account with us. See [What needs a server](manual/22-working-on-this-mac.md#what-needs-a-server) and [Running your own server](manual/15-running-the-server.md).

## Which AI features work without a server?

All of them. On this Mac each AI feature uses a key of your own, which you add under **Flimmer › Settings… › Way of Working**, in the **AI Keys** section. There is a row for each of ten providers: **OpenRouter**, **fal.ai**, **OpenAI**, **ElevenLabs**, **Anthropic**, **xAI**, **Google (Gemini)**, **Berget**, **Grunden** and **Hedra**. Each row says what its key is used for, and [AI services, keys and costs](manual/07-ai-services-keys-and-costs.md) has the whole table.

ElevenLabs voices are only offered here, never against a server: ElevenLabs' terms make a key personal, and a server would share it with everyone in the workspace.

The keys are kept in the macOS keychain on this Mac and are sent to nobody but their own provider. A feature whose key is missing says which key it needs, before anything is sent, with a button that opens the settings at that row.

Film and sound work does not need a server either: the app carries its own copy of ffmpeg, so rendering the timeline to a film file, thumbnails for video you upload, and sound in MP3, WAV, M4A, AAC, Ogg, FLAC and AIFF all work on your Mac alone.

## What does the server need?

The server is a Node.js application (Node.js 26.13.1) that you run yourself; its code is at [github.com/fltman/flimmer-server](https://github.com/fltman/flimmer-server). To try one on your own Mac, it can use its embedded database, with no Docker and no PostgreSQL. To run it for a team, it uses PostgreSQL, for example in Docker, which downloads its image the first time. You fill in a `.env` file, install and build the server, create its tables (`npm run db:migrate`) and start it; it listens on `http://localhost:3001`, which is where Flimmer looks by default. Media is stored on disk in the server's `uploads` folder.

Step-by-step instructions, both for trying it and for operating it, are in [Running your own server](manual/15-running-the-server.md).

## Which server version do I need?

Flimmer needs Flimmer server **1.0.0** or later. The server reports its name and version at `/health`:

```sh
curl http://localhost:3001/health
```

Flimmer checks the version when you sign in or create an account, and when it starts while you are signed in. An older server, or one that reports no version, stops the sign-in with a message, or shows a banner at the top of the window, each with a link to the instructions. Update the server whenever you update Flimmer.

## What does it cost?

Flimmer is free and open source under the MIT License, and so is its server. There is no subscription and no account with us, and no hosted server to pay for.

The AI features cost what your providers charge you, on your own keys, billed directly by each provider; Flimmer adds nothing on top. **Start with one OpenRouter key**: it covers text, the Copilot, the screenplay tools, image analysis and image models such as Gemini. Add fal.ai for video and lip sync, and ElevenLabs for voices, when you want them. On this Mac the keys go under **Flimmer › Settings… › Way of Working**; with a server, in the workspace's settings, under **API Keys**.

Source code: the app's is at [github.com/fltman/flimmer](https://github.com/fltman/flimmer), and the server's at [github.com/fltman/flimmer-server](https://github.com/fltman/flimmer-server). Questions and bug reports go in the app repository's issues.

If you want to support the work, you can do so on [Patreon](https://www.patreon.com/AndersBjarby).

## How do I keep AI costs under control?

- Nothing paid ever starts on its own. Every paid call is started by you.
- Flimmer shows an estimated price before you spend: on each model in the model menu, on the send button, and next to every tool that calls a paid service.
- Pictures, video, voices, lip sync, talking portraits, upscaling and quick actions ask you first, every time, in a dialog that says what will be sent and confirms with a button such as **Run (costs about $0.42)**. Pressing send in the prompt bar opens the same dialog.
- When the price cannot be estimated, the dialog says **The price is unknown**, and you tick **The price is unknown – I want to continue anyway** before the button works. You tick it once for each service; after that the dialog still asks every time. **Flimmer › Settings… › AI** lists the services you have ticked, each with **Take Back**.
- Text requests do not ask every time: messages to the Copilot, the AI writer and the rewrite conversation, rewrites and analyses. The first one to a service shows **Send to …?**, which says what is sent there; after **Send** they go without a dialog. **Settings… › AI** lists those services, each with **Show Again**.
- Rendering, 3D worlds, ComfyUI and everything Glimmer and Jämmer do on your Mac cost nothing. A paid operation in a sibling app, such as a generated background in Glimmer, asks the same way before the Copilot runs it.
- An AI agent never sees these dialogs. It is refused every paid action unless it says you asked for it.
- **Project Costs** and the workspace analytics show what generations have cost so far.

The details are in [AI services, keys and costs](manual/07-ai-services-keys-and-costs.md).

## Are any API keys included?

No. Flimmer comes with no API keys, and none are shared between users or bundled with the app.

- **On this Mac**: you paste your own keys under **Flimmer › Settings… › Way of Working**, one for each provider you use. They are stored in the macOS keychain, handed to Flimmer's helper in memory, and never written to a file, to the database or to the backups.
- **With a server**: the workspace's owner or an admin adds keys in **Workspace Settings… › API Keys** on your own server, where they are stored (encrypted when the server has an encryption key) and never shown in full. A workspace without its own key uses the server's, if the server has one.

## Where is my data, and what leaves my computer?

With **Work on This Mac**, your projects, scripts and media are stored on your Mac, in `~/Library/Containers/com.brattoo.flimmer/Data/Library/Application Support/Flimmer`: the projects and their media in `Local`, the automatic backups in `Backups`. **Show Folder** under **Flimmer › Settings… › Way of Working** opens it in Finder. With a server, they are stored on your Flimmer server, which you host yourself. Either way, data goes to an outside service only:

- **when you run an AI action**: Flimmer sends what that action needs (a prompt and reference images, a script, a text to be spoken) to the provider you chose, using your key;
- **when you ask the Copilot to listen to a sound clip**, and only after it has been allowed: a part of the clip's sound goes to OpenRouter and through it to Google's model, which answers in text;
- **when you add a key on this Mac**: Flimmer's helper asks that provider, with that key, for its list of models and, where the provider publishes one, its prices, so that the model menus and the price estimates are the provider's own. That is OpenRouter's model list with prices, fal.ai's model list and price list, OpenAI's model list, and the model lists of Anthropic, xAI, Google, Berget and Grunden. Each request goes to the key's own provider only and carries nothing from your projects. A server does the same with the workspace's keys;
- **automatic image descriptions**, only if whoever runs the server has turned them on. Then every new image is sent to OpenRouter (Gemini 2.5 Flash) so that it can be searched. This is off by default, and when it is on, a line above every project and **Flimmer › Settings… › Server** say so.

When Flimmer works with Jämmer or Glimmer, the sound and pictures go between the apps on your Mac, over 127.0.0.1, and nowhere else.

The app connects only to your server (or, on this Mac, to its own helper on 127.0.0.1, which answers nobody but Flimmer) and to the media addresses the server gives it; a generated file may be fetched straight from the provider that made it. Flimmer has no analytics or tracking of its own.

**Updates.** Flimmer checks for new versions with Sparkle, about once a day, by fetching the list of versions from `https://flimmer.brattoo.com/appcast.xml`. The request names the app and its version and Sparkle's version (such as `Flimmer/1.0 Sparkle/2.10.1`), and nothing else: Sparkle's system profile (your macOS version, Mac model, processor, memory and language) is not sent, and nothing about you or your projects is. As with any web request, the site sees your IP address. When there is a new version, Flimmer asks before anything is installed. Turn the check off with **Check for updates automatically** under **Flimmer › Settings… › General**; **Flimmer › Check for Updates…** checks once when you choose it.

## Is my work safe without a server?

Against crashes, yes: every change is saved as you make it, and if Flimmer crashes or is force-quit, nothing you did is lost.

What is not guaranteed is a power loss or a crash of the whole Mac: the last few changes can be lost, and in the worst case the database does not open. Flimmer then offers **Restore from the Latest Backup**, and you lose at most the few minutes since that copy. See [What backups protect against](manual/22-working-on-this-mac.md#what-backups-protect-against).

## How is my work backed up without a server?

Automatically, with your images, video and sound: every five minutes when something has changed, and when you quit. Flimmer keeps the ten latest backups and the latest of each of the last seven days. The media in the backups share their storage with the originals, so the backups take little room. **Back Up Now** under **Flimmer › Settings… › Way of Working** makes one at once.

If the database does not open, Flimmer shows **The projects need to be restored** and offers the latest backup; if a media file disappears, **Restore Missing Files** copies it back. The backups are on the same disk as your projects, so include Flimmer's folder in your own backups, for example Time Machine. See [Backups](manual/22-working-on-this-mac.md#backups).

## Is my screenplay text lost if Flimmer crashes or goes offline?

No. Text you type in the screenplay is written to this Mac first, a fraction of a second after you type it, and kept there until the server has stored it. If Flimmer crashes, the Mac loses power, or the connection goes, the text is sent the next time the project opens.

If someone changed the same screenplay while your text waited, Flimmer merges the two. Where both changed the same place, it keeps your text and says **The screenplay changed while your text waited**, and the sheet **Your Text and the Server’s** lets you choose per place, save your text as a branch, or export it. If the screenplay was deleted meanwhile, you can save your text as a new screenplay. Nothing is thrown away without your say. See [Screenplay](manual/11-screenplay.md).

## I edited a picture in Glimmer while Flimmer was closed. Where did it go?

It is still on your Mac, in the working copy Glimmer saved into, and Flimmer will not throw it away. Open the project: a bar above it says **An edit in another app never came back to Flimmer**, with the picture's name and when the file was last changed. **Fetch In** makes it a new version of the image, as the save would have; **Show the File** shows the file in Finder; **Discard** removes it, after asking. If you closed the bar, the list is under **File › Edits That Did Not Come Back…**. The same goes for sound saved in Jämmer (it becomes a new take) and pictures saved in Photoshop. See [Working with Glimmer and Jämmer](manual/14-glimmer-and-jammer.md).

## What happens when I delete an image or video?

It goes to the trash, not away for good. In **Assets**, **Move to the Trash** hides it everywhere in Flimmer, and **Trash** with **Restore** brings it back. An asset that is still in use can't be moved there: Flimmer says what uses it, for example **Used by: 2 nodes on the canvas, 1 take**. On a server, files only leave it when whoever runs it empties the trash ([Running your own server](manual/15-running-the-server.md)).

## What happens when I delete a story, a scene or a shot?

It goes to the project's trash, with what is in it: a story with its scenes and shots, a scene with its shots. Flimmer says how many before you confirm. It disappears from the timeline, the film and every export, and **⌘Z**, or **Trash…** with **Restore**, puts it back in its place with its takes and its sound. **File › Project Trash…** opens the same trash. See [Storyboard and shots](manual/09-storyboard-and-shots.md).

## Can the AI writer delete or change my project without asking?

It cannot delete anything: not a story, a scene or a shot. It can create and change them, and Flimmer lists every change under the answer that made it. When it replaces a script's text, the text as it was is saved first as a version, which you restore under **Versions**. See [Screenplay](manual/11-screenplay.md).

## Does it work offline?

On this Mac (**Work on This Mac**), yes: everything except the AI features works without an internet connection.

With a server, partly. Flimmer needs its server, and AI features need the internet. If the server becomes unreachable while you work, Flimmer switches to a **read-only offline copy** of the projects you have opened on this Mac, as last saved, and switches back by itself when the connection returns. Screenplay text you typed is kept on this Mac meanwhile (above). See [Troubleshooting](manual/21-troubleshooting.md).

## Can several people work on the same project?

Yes, with a Flimmer server that everyone connects to; on one Mac alone there is nobody to share with. Invite people to your workspace or to a single project as editors or viewers. Everyone needs an account on the same server; someone without one can join with an invite link ([Workspace and account](manual/17-workspace-and-account.md#invite-links)).

- **Who sees what.** The project window's toolbar shows who else has the project open, and the list of who is online says where each person is. Everyone sees each other's changes, cursors and selections live on the canvas and in the screenplay, and the project has a team chat, comments and notifications.
- **An agent's work.** An AI agent works in the session of the person who started it, so the others see its changes as that person's. When Glimmer or Jämmer asks Flimmer for a change, the window says so with **Requested by …**, and the undo step has the same name.
- **Losing access.** If you are removed from a project, or it is put in the trash, while you have it open, its window closes at once and says why. Nothing you had not saved is lost: it is kept on this Mac, and the window offers to export it.

See [Collaboration](manual/16-collaboration.md).

## What can a viewer do, and who can change the settings?

Everyone has a role in each project and each workspace, and the server enforces it on every request and every live connection, whatever app or agent sends the change.

- A project **Viewer** can read everything, follow the others live, chat and comment, but cannot change the canvas, generate, upload or run AI tools. Flimmer hides the prompt bar and dims those commands.
- A project **Editor** can do all of that, and change the project's frame rate and resolution; the project's **Owner** can also add and remove its members.
- Only a workspace **Admin** or **Owner** can change the workspace's settings, API keys and members.

An AI agent working through Flimmer has your role, no more. See [Roles](manual/17-workspace-and-account.md#roles).

## What are Glimmer and Jämmer?

Flimmer's sibling apps in the same family, also free and open source: **Glimmer** edits images and **Jämmer** edits sound. They are separate Mac apps, installed separately if you want them. Flimmer works fully without them.

When they are installed, Flimmer can use them:

- **Edit in Glimmer** opens a picture from the canvas in Glimmer; every ⌘S there becomes a new version of the picture in Flimmer, which is marked **Gl** while it is linked.
- **Edit in Jämmer** opens a sound clip from the timeline in Jämmer; every ⌘S there comes back as a new take, at the same place, with the original muted, and the clip is marked **Jä**.
- The Copilot can ask Jämmer to process a clip (for example louder, with an echo): the result comes back as a new take. It can also ask Glimmer for a cover for the episode: a darkened still from the project, its title graphic or its title, and a narrow band of the episode's waveform, placed on the canvas.
- Jämmer's **Send to Flimmer** sends a mix back to the timeline in one step that ⌘Z takes back.

Everything stays on your Mac: the apps talk to each other over 127.0.0.1 only. Nothing runs until you click, Flimmer starts a sibling only when you click **Open Glimmer** or **Open Jämmer**, and every step can be undone with ⌘Z. Flimmer opens the right copy by itself: one that is already running before an installed one, and if you build the apps yourself, a Debug build only with Debug builds and a guest copy only with guest copies. Jämmer's own features are described in Jämmer's manual. See [Working with Glimmer and Jämmer](manual/14-glimmer-and-jammer.md).

## Can I use Flimmer with VoiceOver?

Yes. Every button, field and menu item has a name that VoiceOver reads, including the icon-only buttons. The canvas describes each item on it to VoiceOver, and sliders such as volume, fades and zoom read their value as a percentage or in seconds. Flimmer is always dark, and its orange labels and the white text on its filled buttons read at 4.5:1 or more. The labels are in English or Swedish, like the rest of the interface. See [Accessibility](manual/18-app-settings.md#accessibility).

## Can an AI agent control Flimmer?

Yes. While Flimmer is running, it offers a local HTTP API at `http://127.0.0.1:9002/flimmer` (or, if that port is taken, the first free port from 9201 to 9219) that an AI agent on the same Mac can use to see and change what you have open. It listens only on your own computer, works inside your session without passwords or tokens, refuses paid actions unless you asked for them, and its canvas changes can be undone with ⌘Z.

At start, a small **For Your Agent** window shows the text to give your agent, with **Copy**. Tick **Don’t show at launch** to stop it opening, and open it again with **Help › For Your Agent…**. See [Agents](manual/19-agents.md) and the [agent guide](agents.md).

## Which languages is Flimmer in?

English and Swedish. Flimmer follows your Mac's language: it is in Swedish when Swedish comes before English in your Mac's preferred languages (**System Settings › General › Language & Region**), and in English otherwise. To use another language for Flimmer alone, choose it for Flimmer under **Applications** in the same pane. The manual and this site are in English and name the labels as the English interface shows them, for example **Work on This Mac**. The **Help** menu's search field finds any menu command by its name in the language Flimmer is in.

## How do I uninstall it?

Quit Flimmer and drag it from Applications to the Bin. Then, if you want to remove everything it left on this Mac:

- **Its folder.** Delete its container, `~/Library/Containers/com.brattoo.flimmer`. It holds the settings, the offline copy and, if you worked on this Mac, your projects: `Data/Library/Application Support/Flimmer/Local` (the projects and their media) and `…/Flimmer/Backups` (the backups). Copy the `Flimmer` folder somewhere else first if you want to keep them.
- **Its keychain items.** In Keychain Access, delete the items of `com.brattoo.flimmer`:
  - `tokens@<host>`, one for each server you have signed in to, named by its address and port, such as `tokens@localhost:3001`;
  - `local-ai-key.<provider>`, one for each of the ten providers you added a key for on this Mac;
  - `custom-model.<id>`, one for each custom model's key;
  - `settings-encryption-key`, the key Flimmer's helper encrypts its settings with, made the first time you work on this Mac.

An install from before the rename from Spark used `se.spark.native` for both; delete those as well if they are there.

A server's data stays on the server: uninstalling the app does not touch it. To remove a server too, stop it and delete its database and `uploads` folder, which deletes every project on it ([Running your own server](manual/15-running-the-server.md)).

## Which frame rates and resolutions can a project have?

23.976, 24, 25, 29.97, 30, 50 or 60 frames per second, and 720p, 1080p, 2K, 4K or vertical 1080×1920. Set them in **Project Settings…**; the timecode, the render and every export follow, for everyone in the project. 23.976 and 29.97 are stored exactly (24000/1001 and 30000/1001), and the timecode at those rates is non-drop. A project that has never been changed is 24 frames per second and 1080p. See [Projects](manual/03-projects.md).

## Can I import or export my work?

Yes:

- scripts import from Fountain, plain text and Final Draft (FDX), and export to Fountain, FDX and PDF;
- the timeline renders a finished film (H.264 or ProRes) and exports FCPXML for Final Cut Pro and Premiere, EDL, DaVinci Resolve XML and subtitles (SRT and WebVTT), all at the project's frame rate and resolution, from **File › Export**;
- **File › Export › Final Cut Package…** saves the timeline as a zip with the FCPXML and all its media, to open on another computer;
- **File › Export Project…** saves the whole project as a `.flimmerproject` for another Flimmer to import (below);
- the storyboard exports as a PDF (**File › Export › Storyboard as PDF…**);
- animatics export as QuickTime films;
- every image and video can be saved in its original quality from the lightbox.

## How do I move a project to another Mac or to a server?

Export it as a project package and import it at the other end:

1. Open the project and choose **File › Export Project…**, or right-click it in the project list. Its owner and editors can do this; a viewer cannot.
2. Move the `.flimmerproject` file to the other Mac (AirDrop, a disk, a shared folder).
3. In Flimmer there, signed in to the server or working on that Mac alone, choose **File › Import Project…**, or double-click the file. Flimmer says what comes with the package and how large it is, and imports only when you say so.

The import makes a new project in the workspace you have open, owned by you; nothing already there is written over. The package carries the stories, scenes, shots, takes, canvas, screenplays, timeline, the library's characters, locations and props (with their looks, reference pictures and names in the screenplay) and every picture, film and sound they use. A package made by an older Flimmer server has no library; export it again from an up-to-date server. It does not carry members, comments, team chat, API keys, the trash or the generation history, so invite the team again on the new server. See [Projects](manual/03-projects.md).

## What does Flimmer include that others wrote?

Flimmer comes with open source software from others, among it Sparkle, Node.js, ffmpeg and the libraries the server uses for images, text, PDFs and passwords. **Help › Licenses** in the app shows all of it with every license, and [Licenses and acknowledgments](manual/23-licenses-and-acknowledgments.md) in the manual has the short version.

This product includes software developed by Niels Provos. This software is based in part on the work of the Independent JPEG Group. Portions of this software are copyright © 2025 The FreeType Project (www.freetype.org). All rights reserved.
