# The window

Flimmer has one kind of main window: the **project browser** with a list of projects on the left. Open a project and the right side becomes the **project window**, with its toolbar, its six modes and the side panel. This chapter is a tour of both, and of the menu bar.

## The project browser

The list on the left has, from the top:

- **Workspace**, a picker that switches workspace. It is only there when you belong to more than one.
- **Home**, which shows the start page. Clicking it closes the open project.
- **Recent**, shortcuts to the three projects you opened most recently, when the workspace has more than five projects.
- **Project** or **All Projects**, every project you can open. A number shows unread team chat messages; **Viewer** marks a project where you are a viewer; a warning triangle with a number marks a project with files the server no longer has (click it for the list).
- **Filter projects**, a search field that narrows the list by name.

The button at the top of the list hides it, to give the project more room, and brings it back. [Projects](03-projects.md) has the start page, the project menus and everything about creating, moving and putting projects in the trash.

### The account menu

The person button at the top of the list, with your name, opens the account menu:

- under your email address (or **Work on This Mac** when Flimmer works on this Mac alone): **Settings…**, the app settings ([App settings](18-app-settings.md));
- under the workspace's name: **Workspace Settings…**, **Workspace Analytics…**, **All Assets in the Workspace…**, see [Workspace and account](17-workspace-and-account.md), and, against a server that has it, **Trash…**, the workspace's trash of projects ([Projects](03-projects.md#putting-a-project-in-the-trash));
- **Sign Out**, only when Flimmer is connected to a server. There is nothing to sign out of when Flimmer works on this Mac.

The bell beside it, **Notifications**, lists what has happened in the workspace's projects ([Collaboration](16-collaboration.md)). An open project has its own bell in its toolbar.

## The project window

![A project open in Canvas mode: the project list on the left, the toolbar with the mode switcher, the presence avatars and the Tools button, the strip of scenes, the whole canvas of Blood on the Linen fitted to the window with the minimap, and the prompt bar at the bottom](../screens/project-window.webp)

### The toolbar

From left to right:

- **The mode switcher**, with the six modes:

  | Mode | Shortcut | What it is |
  |---|---|---|
  | **Canvas** | ⌘1 | The infinite board ([The canvas](04-canvas.md)) |
  | **Storyboard** | ⌘2 | Shots as cards per scene ([Storyboard and shots](09-storyboard-and-shots.md)) |
  | **Shot List** | ⌘3 | Shots as a table or a kanban board ([Storyboard and shots](09-storyboard-and-shots.md)) |
  | **Timeline** | ⌘4 | The edit ([Timeline](10-timeline.md)) |
  | **Screenplay** | ⌘5 | The screenplay editor ([Screenplay](11-screenplay.md)) |
  | **Production** | ⌘6 | Shoot days, crew and call sheets ([Production](12-production.md)) |

  In a narrow window the buttons shrink to icons, with the title kept on the current mode. Flimmer remembers the last mode for each project. While you type in a screenplay, ⌘1–⌘6 are the screenplay's elements instead ([Screenplay](11-screenplay.md)).

- **Presence**: who else in the workspace is online, and where. Only with a server ([Collaboration](16-collaboration.md)).
- **Search and Commands** (⌘K): the command palette, below.
- **Notifications**: the project's bell.
- **Tools**: every project tool, grouped by subject, as in the menu bar's **Tools** menu. It also has **Prompt History**, **Final Cut Package…** and **Edits That Did Not Come Back…** under **Project**, **Workspace Settings…**, **All Commands…** (which opens the palette) and, for the project's owner and the workspace's administrator, **Put the Project in the Trash…**.
- **Show / Hide Side Panel, ⌥⌘0**.

### The side panel

The side panel on the right has four tabs:

| Tab | Shortcut | What it is |
|---|---|---|
| **Library** | ⌥⌘I | The project's characters, locations and props ([Library](08-library.md)) |
| **Chat** | ⌥⌘T | The project's team chat ([Collaboration](16-collaboration.md)) |
| **Copilot** | ⌃J | An AI assistant that reads the project ([Copilot and assistants](06-copilot-and-assistants.md)) |
| **Prompts** | ⌥⌘P | Earlier prompts in the workspace ([Generating with the prompt bar](05-generating.md#prompt-history)) |

Some things open in the side panel in place of the tabs: a shot's details, a screenplay tool, a picture's prompt information, a library entry or a canvas item's **Item History**. They have a close button at the top, and Esc closes them too.

## The menu bar

The menu bar is built from the same list of commands as the toolbar's **Tools** button and the command palette, so a command has the same name, the same shortcut and the same rule for when it works everywhere. **An item that is off says why**: hover over it, and its help says, for example, **Applies to the timeline. Switch to Timeline (⌘4).** or **Select something on the canvas first.**.

| Menu | Contents |
|---|---|
| **Flimmer** | **Check for Updates…**, **Settings…** (⌘,), **Workspace Settings…** (⌥⌘,), **Quit Flimmer** (⌘Q) |
| **File** | macOS's new window (⌘N); **New Project…** (⇧⌘N) and **New Project from Template…**; **New Shot**, **New Scene…**, **New Story…** and **Project Trash…** (the stories, scenes and shots in the project's trash), which work in the canvas, the storyboard and the shot list; **Export ›** (below); **Edits That Did Not Come Back…** (work saved in Glimmer, Jämmer or Photoshop that never reached the project, see [Working with Glimmer and Jämmer](14-glimmer-and-jammer.md)); **Export Project…** and **Import Project…**, see [Projects](03-projects.md#moving-a-project-to-another-mac-or-a-server) |
| **Edit** | Undo and redo, named after what they undo, and the standard edit commands |
| **View** | The six modes (⌘1–⌘6); the side panel's tabs and **Show Side Panel** / **Hide Side Panel**; **Command Palette…** (⌘K); **Zoom In** (⌘+, also ⌘=), **Zoom Out** (⌘−), **Actual Size** (⇧⌘0, canvas only) and **Zoom to Fit** (⌘0), for the canvas or the timeline, whichever is in front; then the view's own switches: on the canvas **Show Grid**, **Snap to Grid** and **Show Minimap**, on the timeline **Snap to Edges** and **Follow the Playhead**; **Back to the Parent Canvas** (⌘↑); **Write a Prompt** (⌘L), which puts the cursor in the canvas's prompt bar |
| **Arrange** | The canvas: **Duplicate** (⌘D), **Group** (⌥⌘G), **Ungroup** (⌥⇧⌘G), **Collapse Group** / **Expand Group**, the stacking order (⌘], ⌥⌘], ⌥⌘[, ⌘[), **Lock** / **Unlock** (⇧⌘L), **Snap to Grid**, **Arrange Automatically ›**, **New Portal**, **Create Portal from Selection**, **Move to Canvas ›** and **Create Shots from Selection** (⇧⌘T); see [The canvas](04-canvas.md) |
| **Timeline** | **Play**, **Go to Beginning**, **To the End**, **Previous Edit** and **Next Edit**; **Split at the Playhead** (⌘B); **Delete Selected Clips**; **Show or Hide Takes**, **Previous Take** and **Next Take**; **Add Sound** and **Sound from Video Takes**; **Render Video…**. The items show only ⌘B: Space, Home, End, ⌫, ⌥T and ⌥↑ ⌥↓ are the timeline's own keys ([Keyboard shortcuts](20-keyboard-shortcuts.md)) |
| **Format** | In the screenplay: **Bold**, **Italic** and **Underline** (⌘B, ⌘I, ⌘U), and **Script Element ›** with **Scene Heading**, **Action**, **Character**, **Dialogue**, **Parenthetical** and **Transition**, ⌘1–⌘6 while you type in the screenplay |
| **Tools** | **New Sticky Note** (⌥⌘N), **Search Assets…** (⇧⌘F), **Snapshots and Saved Canvases…** (⌘Y), **Moodboards, Style References and Palettes…** (⌥⌘L); **Screenplay ›** with the screenplay's eight tools (**AI Writer**, **Dramaturg**, **Rewrite**, **Breakdown**, **Branches**, **Scene Overview**, **Versions**, **Comments**), which open beside the open screenplay; **Sound and Animatic ›** (**Voice-over…** ⌥⌘V, **Radio Play…**, **Animatics…** ⌥⌘A, **From Script to Animatic…**); **Production ›** (**Location Scouting…**, **Time Report…**, **Export Presets and Batch Export…** ⇧⌘E, **Project Costs…**); **AI and Rights ›** (**AI Shot Suggestions…**, **Manage Prompt History and Templates…**, **Change Propagation…**, **Chain of Title…**); **Integrations ›** (**ComfyUI…**, **3D Worlds…**, and the comment pins on the canvas); **Project ›** (**Project Settings…**, **Project Members…**); **Workspace Analytics…** and **All Assets in the Workspace…** |
| **Window** | The standard window commands |
| **Help** | The search field, which finds every menu command; **Flimmer Manual**, which opens this manual on flimmer.brattoo.com in your browser; **Keyboard Shortcuts** ([Keyboard shortcuts](20-keyboard-shortcuts.md)); **For Your Agent…** ([Agents](19-agents.md)); **Licenses** ([Licenses and acknowledgments](23-licenses-and-acknowledgments.md)) |

### Arkiv › Exportera

| Item | What it makes |
|---|---|
| **Final Cut Package…** | The FCPXML together with a `media` folder of every file it uses, and the story's subtitles, as one zip |
| **Final Cut Pro / Premiere (FCPXML)…** | The timeline as FCPXML |
| **EDL (CMX 3600)…** | An edit decision list |
| **DaVinci Resolve (XML)…** | The timeline for DaVinci Resolve |
| **Subtitles (SRT)…** and **Subtitles (WebVTT)…** | The story's subtitles, from the transcripts of the clips and films that are heard |
| **Storyboard as PDF…** | The storyboard as a PDF (in Storyboard mode) |
| **Render Video…** | The film itself, H.264 or ProRes |

The timeline exports work while the timeline is in front, the PDF while the storyboard is. [Timeline](10-timeline.md) describes each format and the render.

## The command palette

**Search and Commands** in the toolbar, or **⌘K**, opens the command palette over the window: one field, **Command, scene, shot, screenplay or asset**, over every command, the project's scenes, shots and screenplays, and the workspace's other projects. With an empty field it lists what you chose recently under **Recent** and then **All**. Type part of a name, in Swedish or English, move with ↑ and ↓, and press Return. The last row searches the workspace's assets for what you typed.

![The command palette (⌘K) open over the canvas: the search field Command, scene, shot, screenplay or asset, then commands with their group and shortcut (the six views, the side panels, Zoom to Fit, Search Assets…), and the keys to choose, run and close at the bottom](../screens/command-palette.webp)

A command that cannot run where you are is not hidden: it is dimmed, with the reason under its title, such as **Applies to the screenplay. Switch to Screenplay (⌘5).**. Choosing it plays the alert sound and leaves the palette open. Esc closes the palette.

Some commands are only in the palette: **Relationship Map for the Screenplay**, **Appearances per Scene in the Screenplay** and **Spatial Lens (Dramaturg)**, which open the screenplay's lenses ([Screenplay](11-screenplay.md)).
