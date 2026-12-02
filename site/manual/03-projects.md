# Projects

Everything you make in Flimmer lives in a **project**, and every project belongs to a **workspace** (**arbetsyta**). A workspace is a team: its members share the projects, the keys of the AI services (on a server), the default models and the prompt history. When Flimmer works on this Mac alone, you have one workspace, named after you.

The project list on the left of the window, its account menu and the toolbar are described in [The window](02-the-window.md#the-project-browser).

## The start page

**Home** at the top of the project list shows the start page. It greets you and shows the workspace at a glance:

![The project browser: the project list on the left, and the start page with its greeting Good morning, Maja, New Project and From Template, the note that generating needs an API key, the four tiles, the Blood on the Linen card and the recent activity](../screens/start-page.webp)

- tiles with the number of **Projects**, **Assets**, **Generations** and generations in the **Last 7 Days**;
- **Recent Projects**: up to nine project cards, the ones you opened most recently on this Mac first. Each card shows a picture, the name, your role (**Owner**, **Editor** or **Viewer**: Owner, Editor, Viewer), the description and when it was last changed. Right-click for **Open** and **Rename…**;
- **Recent Activity**: the latest events in the workspace.

A project card shows the project picture if one is set (**Use as Project Image**, see [The canvas](04-canvas.md)), otherwise the first picture on its canvas.

In an empty workspace the start page says **Welcome to Flimmer** and, under **Start Here**, offers **New Project** and **From Template**. If no key for an AI service is there yet, it also says **Generating needs an API key**, with **Open API Keys…**, which opens the place where keys go: **Settings › Way of Working › AI Keys** on this Mac, **Workspace Settings → API Keys** on a server. Everything except the AI features works without a key ([AI services, keys and costs](07-ai-services-keys-and-costs.md)).

A viewer of the workspace sees instead: **You are a viewer in this workspace: you can open and comment on the projects you are a member of, but not create new ones.**

## Creating a project

### An empty project

Choose **File › New Project…** (⇧⌘N), click **New Project** at the top of the project list, or choose **Empty Project…** under the arrow beside it. Type a **Name** and, if you want, a **Description**, then click **Create**. If you belong to several workspaces, the sheet says which one the project is made in (**Created in …**, Created in …). The new project opens at once.

### From a template

Choose **File › New Project from Template…**, **From Template…** under the arrow beside **New Project**, or **From Template** on the start page. The sheet **New Project from a Template** opens.

![The New Project from Template sheet with the template Music Video chosen on the left, its scenes listed on the right under Main Story, the Project Name field and Create Project](../screens/template-gallery.webp)

1. Pick a template. **Category** at the top filters them: **Commercials**, **Music**, **Fiction**, **Film**, **Documentary**, **Animation** and **General**. The templates are **Commercial, 30 Seconds**, **Music Video**, **Short Film (5 min)**, **Documentary Segment**, **Animation Project** and **Blank Project** (a 30-second commercial, a music video, a five-minute short film, a documentary segment, an animation project and an empty project).
2. The right side shows the template's stories, scenes and shots, with shot types and lengths. Expand a scene to see its shots.
3. Type a **Project Name**. Flimmer suggests the template's name.
4. Click **Create Project**.

Creating projects needs edit rights in the workspace.

## The project's menu in the list

Right-click a project in the list for:

- **Open**;
- **Rename…**;
- **Export Project…**, see [Moving a project](#moving-a-project-to-another-mac-or-a-server);
- **Missing Files…**, when the server no longer has some of the project's original files: the list of which;
- **Put in the Trash…**, for the project's owner and the workspace's administrator, against a server that has the project trash ([below](#putting-a-project-in-the-trash)).

Viewers cannot rename or export. Projects cannot be duplicated from Flimmer, and cannot be removed for good from it.

## Lines at the top of the project list

The project list can show a line at its top when something needs your attention:

- **The project is no longer on the server**: canvas changes are waiting on this Mac for a project the server no longer gives you. **Save as New Project** makes a new project, named **… (recovered)**, with the whole canvas, and lets the waiting changes go only once the new project has been read back with all of them. **Export…** saves them in a file you choose; they stay on this Mac.
- **The project is on the server, not on this Mac.**: you opened a project from the server's list while Flimmer was switching to **Work on This Mac**. Nothing was opened. **Switch Back to the Server** is there when Flimmer knows that it can work: the server answered and you were signed in there.
- **The database was updated to version … A copy from before the update is in Backups.**, on this Mac, after an update of Flimmer changed its database ([Working on this Mac](22-working-on-this-mac.md)).

## Putting a project in the trash

A whole project can be put in the workspace's trash and taken out again. Only the project's **owner** and an **administrator (or the owner) of the workspace** see the commands; the server refuses everyone else. Against a server without this trash, the commands are not there.

- **Put in the Trash…** in the project list's right-click menu, or **Put the Project in the Trash…** in the open project's **Tools** button in the toolbar. It is not in the menu bar or the command palette. (The palette's **Project Trash…** is the project's own trash of stories, scenes and shots, see [Storyboard and shots](09-storyboard-and-shots.md).)
- Flimmer asks first, **Put the project “…” in the trash?**, with the server's own count: **With the project go … Nothing in it changes, but nobody can open it while it is there, and it closes for everyone who has it open.** and how it comes back. **Put in the Trash** is not the default button: Return does not press it. **Cancel** or Esc.

- Nothing in the project is changed. While it is in the trash, nobody can open it or change anything in it, it is in no list, and the workspace's analytics, generation list, prompt history, activity and notifications leave it out.
- **Nothing is removed for good.** The question says that the project stays until whoever runs the server empties the trash, and that nothing is removed automatically. The server cannot remove a project for good yet: its `npm run purge:projects` only lists what is in the trash ([Running your own server](15-running-the-server.md)).

**Trash…** in the account menu lists the workspace's projects in the trash: the name, who put it there and when, and what it holds. You see the projects you own; an administrator sees all. **Restore** puts a project back.

An AI agent can list these projects (`trash.list`), and can neither put a project in the trash nor take one out.

## When an open project closes

Flimmer closes a project you have open when the server stops handing it out to you: it was put in the trash (by you or by someone else), you were removed from it, or it is gone. The sheet **The Project Was Closed** says which, for example **The project “…” was put in the trash by Anna.**, **You no longer have access to the project “…”. Anna removed you from it.** or **You no longer have access to the project “…”: it is in the trash, or you have been removed from it.**

- If something had not reached the server, the sheet lists it under **This was not saved in time and is not on the server:**: new or changed objects on the canvas, files that were still uploading, screenplay text. Otherwise it says **Nothing unsaved was on the canvas and no upload was in progress.**
- **Export the Changes…** saves the canvas changes the server did not take in a file you choose. **Export the Screenplay…** saves the screenplay with the text that was not sent, as a Fountain file. Each is there only when there is something to save.
- **Restore** is there when you put the project in the trash yourself: it takes it back out.
- A line says where the project is and who can bring it back. **Close** closes the sheet.

[Collaboration](16-collaboration.md) says what the others in a shared project see.

## Moving a project to another Mac or a server

A project can travel as one file, a **project package** (`.flimmerproject`): from a server to Flimmer on your Mac alone, from your Mac to a server, or between two servers. The package is made for another Flimmer to import, not for other programs; for those, see the exports in [Timeline](10-timeline.md).

### Exporting

**File › Export Project…**, or **Export Project…** in the project list's right-click menu, exports the project shown in the window. The project's **owner** and its **editors** can export; for a **viewer** the command is off, with the reason **Only the project’s owner and editors can export it.**

1. Choose where to save. The name is the project's, with the extension `.flimmerproject`. The save panel asks before it replaces a file of the same name.
2. A sheet shows the progress: **Preparing…**, while Flimmer first saves the canvas's latest changes on the server; **Packing the project…**, while the server writes the package; then **Downloading the package…**. **Cancel** stops it at any point; nothing is then saved.
3. **The project was exported to “…”.** with a button to show the file in Finder.

The export is refused, and nothing is saved, when the canvas's latest changes could not be stored on the server, since the package would lack them: **The project was not exported: the canvas’s latest changes could not be saved on the server (…)** (try again when the server answers), or **The project was not exported: the node “…” points at a file you cannot reach…** (a node points to a file you can't reach: change or remove the file in that node and export again). The change stays on this Mac either way.

Before the package is downloaded, Flimmer checks that the disk you save to has room for it, with some to spare; the server checks its own disk before it starts.

### What the package holds, and what it leaves out

It holds the project with its frame rate and resolution, its stories, scenes, shots, clips and takes, the assets with their details (the prompt, the model and the seed of a generated picture), the canvas with every node and which picture was made from which, the screenplays, the timeline's tracks and audio clips with their transcripts, the project's library (its characters, locations and props, with their looks, reference pictures and names in the screenplay), the workspace's own export presets, and every picture, film and sound all of that uses, each file once.

It never holds members or anyone else (no names, no email addresses, no assignees), comments, team chat, share links, keys or other settings, what is in the trash, the generation history, the screenplays' saved versions and branches, which characters, locations and props each scene has (the breakdown's links), or anything that points at a provider, a server or a folder on a disk. The package's manifest counts what was left out, so nothing goes missing without a word.

A media file that is not one of your files on the server (another workspace's file, a file missing on the server, or an address outside the server) is not packed: the server leaves it out without reading it, and the sheet's result says how many media files were left out and why. The server says how many, not which.

A package made by an older Flimmer server has no characters, locations or props: export the project again from an up-to-date server to bring them along. A reference picture that cannot travel (in the trash, or a file that is gone) is left out of its character, location or prop, which still comes with its name and description.

### Importing

**File › Import Project…**, or a double-click on a `.flimmerproject` in Finder. Flimmer first asks **Import “…”?** with what comes with the package (**It brings 1 story, 4 scenes, 23 shots, …**), its size, what is not included (**Not included: members, comments, team chat, share links, the trash and the generation history.**), and **Nothing is written over: a new project is made in the workspace “…”, and you become its owner.** (and you become its owner.) Nothing happens until you press **Import**.

- The import always makes a **new project**, with new ids, in the workspace shown in the window. An existing project is never changed, also when it came from the same package. An export preset of a name the workspace already has is not added again.
- You need to be able to create projects in the workspace: **You can't import projects into this workspace, because you can only read it.**
- The progress sheet shows **Sending the package…** and **Checking and importing…**, with **Cancel**. A canceled or failed import leaves nothing behind: no project and no files. **Cancel** counts at every moment, also after the server has received the whole package and before Flimmer has heard back: the stop reaches the server's import at once and no project is made.
- The server checks the whole package before anything is made: that it is a Flimmer project package, that it holds nothing but its own entries, that every file is the one its manifest names (by its SHA-256 checksum and its kind), and that there is room on the disk. A damaged or altered package is refused with the reason, and nothing is imported.
- A package made by a newer Flimmer is refused if this one cannot read its format: update Flimmer, or the server. A package that only has some details this Flimmer does not know is imported without them, and the sheet says which.
- **Open Project** opens the new project when it is done.

When Flimmer works on this Mac alone, the imported files are in the next backup and in the check for missing files like any others ([Working on this Mac](22-working-on-this-mac.md)).

An AI agent can export and import packages too, but only in folders you have approved under **Settings › Agents**, see [Agents](19-agents.md).

## Roles

| Role | In a workspace | In a project |
|---|---|---|
| **Owner** | Everything, including settings and keys | Everything, including members |
| **Admin** | Settings, keys, models and members | — |
| **Editor** | Create projects | Create and change everything in the project |
| **Viewer** | — | Read, comment on the canvas, follow along |

Being in a workspace does not show you all its projects. The workspace's own lists and figures (the generation history and its exports, search, **All Assets in the Workspace…** with its search and trash, tags, prompt history, **Workspace Analytics…** and the activity log) show an editor or viewer of the workspace only the projects they are a member of, and what they made themselves outside any project: another project's prompts, files, transcripts and costs are not in them, and anything of it opened by its id is not found either. The workspace's settings, models and export presets are shared by every member. 3D models have no creator yet, so for now they count as the whole workspace's: every member of the workspace sees them, whichever project they were made for. The workspace's owner and admins see every project.

While you are a viewer, or while Flimmer is offline, the project is read-only: the prompt bar is hidden, and editing commands are off, with the reason **You can only view this project.** The server enforces the roles too ([Workspace and account](17-workspace-and-account.md)). Roles exist only with a server; on this Mac alone you own everything.

## Project settings: frame rate and resolution

**Tools › Project › Project Settings…** has the project's format. In the command palette (⌘K), type "frame rate" or "resolution".

![The Project Settings sheet: Format with Frame Rate 25 fps and Resolution 1080p (1920×1080), and the note that they apply to the whole project and everyone working in it](../screens/project-settings.webp)

| Setting | Choices |
|---|---|
| **Frame Rate** | 23,976, 24 (default), 25, 29,97, 30, 50 or 60 **fps** (frames per second) |
| **Resolution** | 720p (1280×720), 1080p (1920×1080, default), 2K (2560×1440), 4K (3840×2160), **Vertical 1080p** (1080×1920) |

The format belongs to the project, not to a window or a person. It is used by:

- the timeline: the timecode, the frame steps of ← and →, the frame ticks on the ruler and the frames a shot's length snaps to ([Timeline](10-timeline.md));
- the render: the film has this frame rate and size;
- every export: FCPXML, EDL, DaVinci Resolve XML, the Final Cut package and batch export.

At 23,976 and 29,97 the sheet adds a note: the timecode counts 24 or 30 frames a second without skipping any (non-drop), so an hour of timecode is 3.6 seconds longer than an hour on the clock, and the exports write the same timecode.

A change is saved at once, and everyone who has the project open sees it at once: their timecode and frame steps change while they look. Nothing else changes: shots keep their lengths in seconds.

- **Who can change it.** The project's owner and editors. A viewer sees the two values with **You have read-only access. Owners and editors can change the project’s frame rate and resolution.**; so does everyone while the project is shown offline (**The project is shown offline and cannot be changed.**).
- **Exact rates.** 23,976 is stored as 24000/1001 and 29,97 as 30000/1001, never as the rounded number.
- **Existing projects** are 24 frames a second and 1080p until someone chooses another format.
- **An older server.** If the server is from before this setting, Flimmer says **The server does not support the project’s frame rate and resolution yet. Update the server.**, and the project stays at 24 frames a second.

Animatics keep their own frame rate ([Audio tools](13-audio-tools.md)).

## Project members

**Tools › Project › Project Members…** lists, under **Members**, who has access to the project and their role.

The project's owner can:

- add a person under **Invite**: type the email address of their account, choose **Editor** or **Viewer** and click **Add**. The person needs an account on the server already (**The person must already have an account on the server.**); someone without one can join the workspace with an invite link ([Workspace and account](17-workspace-and-account.md));
- remove a member. Flimmer asks first, **Remove … from the project?**, with **Remove**: they lose access to the project at once and can be added again later.

Members and roles exist only with a server ([Collaboration](16-collaboration.md)).
