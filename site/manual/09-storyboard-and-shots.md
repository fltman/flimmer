# Storyboard and shots

A project's film is organized in **stories**, **scenes** and **shots**:

- a **story** is a sequence of scenes, such as the film itself or one episode;
- a **scene** is a group of shots in one place and time;
- a **shot** is one camera setup. It has **takes** (the images or videos you could use) and one or more **clips** (the parts of the shot that end up on the timeline).

You see the same shots in four places: the timeline strip on the canvas, the **Storyboard** mode (⌘2), the **Shot List** mode (⌘3) and the **Timeline** mode (⌘4).

## Where each command lives

| Command | Where |
|---|---|
| **New Shot** | **File › New Shot** (File menu, in the canvas, storyboard and shot list); the **+** on the timeline strip; the dashed **New Shot** card in the storyboard |
| **New Scene…** | **File › New Scene…**; **New Scene in …** in the scene picker |
| **New Story…** | **File › New Story…**; the scene picker |
| **Delete Shot** | The right-click menu of a card in the storyboard, a row in the shot list, a card on the board, a shot on the timeline strip and a shot on the timeline |
| **Delete the Scene “…”…** | The scene picker |
| **Delete Story** | The scene picker |
| **Trash…** | The scene picker; **File › Project Trash…** |
| **Create Shots from Selection** (⇧⌘T) | **Arrange** menu; **To the Timeline** on the timeline strip |
| **Storyboard as PDF…** | **File › Export › Storyboard as PDF…**; **Export PDF…** in the storyboard's bar |
| **AI Shot Suggestions…** | **Tools › AI and Rights** |

The **File** items are in the menu bar while the canvas, the storyboard or the shot list is in front, and in the command palette (⌘K).

## Stories and scenes

The **scene picker** on the timeline strip, and at the top of the storyboard and the timeline, shows the current scene. Its menu lists the stories with their scenes. With edit rights it also has:

- **New Scene in …**: the sheet suggests the next name ("Scen 5"); keep it or type your own, and click **Create**.
- **New Story…**: suggests "Story 2" and so on, and creates the story with a first scene, "Scen 1".
- **Delete the Scene “…”…**: the scene goes to the project's trash with its shots and takes.
- **Delete Story**, with a story to choose: the story goes to the trash with all its scenes and their shots.
- **Trash…**: what has been deleted in this project, and **Restore**.

Before a story or a scene goes, Flimmer asks, and says what goes with it: for example **The story, 2 scenes and 5 shots are put in the project's trash. You can restore the story from there, with everything that went with it.** For a story the text ends **Screenplays that belong to the story stay.**: a screenplay is not deleted with its story, and the screenplay list says that its story is in the trash ([Screenplay](11-screenplay.md)). The button is **Put in the Trash**. Afterwards **⌘Z** restores what went, and **⇧⌘Z** puts it back in the trash.

### The trash for stories, scenes and shots

A story, a scene or a shot that you delete is not gone: the server keeps it, and it disappears from the timeline, the film, the storyboard, the shot list, every export, the PDF, the schedule and the AI writer's view of the project until you restore it.

**Trash**, from the scene picker or **File › Project Trash…**, lists the project's deleted stories, and the scenes and shots that were deleted on their own, each with when it was deleted. At the bottom, **Oldest: 12 dagar** says how long the oldest of them has been there. **Restore** puts one back in its place:

- a **story** comes back with the scenes and shots it had when it was deleted;
- a **scene** comes back with its shots, their clips and takes, its canvas, and its characters, locations and props;
- a **shot** comes back in its place, and the audio that followed it follows it again.

What you had deleted on its own earlier stays in the trash: restoring a scene does not bring back a shot you deleted from it last week, and you can restore that shot afterwards. A scene whose story is in the trash, and a shot whose scene is, say which one to restore first (**Restore the scene “…” first.**).

While a scene is in the trash, the audio clips that belonged to it stay on the story's timeline (they are kept with another scene of the story, and go back when the scene is restored). When a whole story is deleted, or a story's only scene, its audio clips wait with it and are heard again after the restore.

A restore is one undo step, like a delete: **⌘Z** puts what you restored back in the trash. Restoring and deleting need edit rights.

**Nothing leaves this trash by itself.** Only whoever runs the server can empty it, of what has been there longer than an age they choose ([Running your own server](15-running-the-server.md)); that is what **Oldest** is for. What has been emptied cannot be restored.

**When someone else deletes the scene you have open**, it does not just disappear. Flimmer moves you to another scene of the project and shows a notice at the top of the window: **The scene was deleted by Anna. It is in the trash.**, or **The story was deleted by …** when its whole story went. Click **OK** to close the notice. What you had written in the scene's shots before that is kept with them and comes back with the scene; a change that was on its way at that moment is refused by the server and not saved. The canvas and the screenplays are the project's, not a scene's: they stay open and go on working.

**On a server older than the app** there is no trash for stories and scenes. Flimmer asks the server before it asks you, and the question then says so: **The scene and 3 shots are deleted for good, with their takes. The server has no trash for stories and scenes. This cannot be undone.**, with the button **Delete for Good**, and ⌘Z does not bring it back. On such a server the menu offers only **Delete Empty Story**, because that server refuses a story that still has scenes. If the server does not answer the question at all, Flimmer deletes nothing and says **Can’t Delete Right Now**.

Scenes can also be created from the screenplay's scene headings ([Screenplay](11-screenplay.md)), from a breakdown, from a template, or with **From Script to Animatic…** ([Audio tools](13-audio-tools.md#from-script-to-animatic)).

## The timeline strip on the canvas

The strip at the top of the canvas shows the project's scenes and shots as a film strip.

- The chevron collapses it to a single line ("5 shots i scenen · 3 scener") or expands it (**Minimize the Timeline** / **Show the Timeline**). Flimmer remembers the choice.
- Click a scene name to select that scene. New shots go into the selected scene.
- **Double-click** a shot to open its details. Drag a shot onto another shot to put it there, before that shot, or onto **+** to put it last in its scene. It is the timeline's move: linked sound follows the shot, a locked track gives **Unlock the Track and Move**, and **⌘Z** moves it back (**Undo Flytta shot**).
- **+** adds an empty shot to the scene.
- Right-click a shot for **Show Details**, **Status**, **Duplicate Shot**, **Add the Selected Image as a Take** and **Delete Shot**. **Status** and **Add the Selected Image as a Take** are grayed out for a viewer.

### Creating shots from images

Select images or videos on the canvas, then click **To the Timeline** on the strip or press **⇧⌘T**. You can also drag them onto the strip, which says **Drop to create shots**. Each image becomes a shot named "Shot N", in left-to-right order, with the image as its first take and its prompt as the description. If the project has no scene yet, Flimmer creates "Story 1" and "Scen 1".

To add an image to an existing shot, right-click it on the canvas and choose **Add as a Take to** and the shot.

### Undo in the storyboard, the shot list and the timeline

The storyboard, the shot list and the timeline show the same shots, so they share one undo history: a status set in the shot list can be undone on the timeline, and the other way round. It is not the canvas's or the screenplay's: ⌘Z here never undoes something there.

Every change of a shot is one named step in **Edit › Undo**: **Change Status**, **Change Status of 3 Shots** for three marked rows or three cards dropped on a column, **Rename Shot**, **Change Shot Type**, **Change Priority**, **Change Description**, **Change Dialogue**, **Change Shot** (the detail form, one step when you save it), **New Shot**, **Duplicate Shot**, **Move Shot** and **Delete Shot**. ⌘Z of a new shot or a copy puts it in the project's trash, and ⇧⌘Z brings it back. A step is made only when the server has taken the change. If someone else has changed the shot since, ⌘Z leaves their change and says **Someone else has changed the shot since. Undo was skipped.**

## Storyboard

The **Storyboard** mode (⌘2) shows the shots as cards, scene by scene.

![The storyboard of Blood on the Linen: shot cards with stills, status Done, type, length and takes under each scene heading, and New Shot](../screens/storyboard.webp)

- Each card shows the image with its number and status, the name, the description, the dialogue line, and the shot type, length and number of takes.
- Click a card to open the shot's details in the side panel.
- Right-click a card for **Show Details**, **Status**, **Duplicate Shot** and **Delete Shot**.
- The dashed **New Shot** card adds a shot to the scene.
- **Columns** sets 2 to 6 columns. In a narrow window Flimmer uses fewer.

### Exporting the storyboard as PDF

**Export PDF…** in the storyboard's bar, or **File › Export › Storyboard as PDF…**, opens **Export Storyboard as PDF** for an A4 landscape PDF:

- **Title**;
- **Dialogue** and **Shot details (type, camera, length)** turn those on or off;
- **Columns**: 2 or 3;
- **Scenes**: which scenes to include.

Click **Export PDF…** and choose where to save it. The sheet then says **Exported …** with **Show in Finder**; Flimmer opens nothing by itself, only when you press the button. The PDF is made on the server (or by Flimmer's own helper when it works on this Mac) and costs nothing.

A shot's picture that is not one of your files on the server (another workspace's file, or a file missing there) is left out of the PDF, and the sheet says how many, for example **2 shots’ pictures were left out: they are not your files on the server, and their frames in the PDF say so.** The server says how many, not which; the empty frames show where.

## Shot list

The **Shot List** mode (⌘3) shows the same shots as a table or as a status board. Switch with the picker: **Table** or **Board**. **Only the Selected Scene** shows only the scene that is selected on the timeline strip.

### Table

![The shot list as a table: the scenes as headings, and for each shot its number, still, name, type, status, length, description and dialogue](../screens/shot-list-table.webp)

The table is grouped by scene. Its columns:

| Column | Contents |
|---|---|
| **#** | The shot's number (sortable) |
| **Image** | The selected take's image |
| **Name** | Name (edit in place) |
| **Type** | Shot type: **Wide**, **Medium**, **Close-up**, **Extreme Close-up**, **Over the Shoulder**, **POV**, **Aerial**, **Custom** |
| **Status** | **In Progress**, **In Review**, **Approved**, **Done** (sortable) |
| **Length** | Length in seconds (edit in place; one undo step that also moves the later shots' linked audio, see [Linked sound when shots move](10-timeline.md#linked-sound-when-shots-move)) |
| **Deadline** | Red when it has passed (sortable) |
| **Description** | What is seen in the shot (edit in place) |
| **Dialogue** | The shot's lines (edit in place) |

The columns have fixed widths and a fixed order. **#**, **Image**, **Type**, **Status**, **Length** and **Deadline** always have the same width; **Name** takes between 120 and 200 points, and **Description** and **Dialogue** share what is left, so a row always fills the list's width. A text that does not fit in its cell ends with **…**; click the cell, or open the shot's details, to read all of it. When the list has less room than the columns need (about 1050 points), it keeps that width and scrolls sideways.

Edits are saved when you press Return or leave the cell. **Esc** gives back what the cell had and saves nothing; while a cell has changed text, Esc belongs to it, and the next Esc closes the inspector. A **Length** that is no length (such as "abc") gets a red frame and the help **Type the length in seconds, for example 4.5 or 1:30.** and is not saved; "4,5", "4.5" and "1:30" (90 seconds) are lengths. Double-click a row, or press Return, to open its details. Right-click for **Show Details**, **Duplicate Shot**, **Status** and **Delete Shot**; the status can be set on several selected rows at once.

### Board

The board, **Board**, has one column per status: **No Status**, **In Progress**, **In Review**, **Approved** and **Done**.

![The shot list as a status board: the columns No Status, In Progress, In Review, Approved and Done, with the shot cards under Done](../screens/shot-list-board.webp)

- **Drag a card to another column** to change its status. A viewer cannot drag the cards.
- Each card shows the image, the scene and number, a flag for priority (red for high), the name, the description, the type, length and deadline.
- Right-click a card for **Show Details**, **Status**, **Priority**, **Duplicate Shot** and **Delete Shot**.

## The shot inspector

The shot inspector opens in the side panel when you open a shot's details. The arrows at the top go to the **Previous Shot** and **Next Shot**. The **⋯** menu, **More Actions**, has **Duplicate Shot**.

Changes are saved automatically a moment after you stop typing. Viewers can read but not change anything here.

**A change the server refuses goes back, and says why where it happened**: **The change was not saved: …** on the storyboard's card, on the board's card, as a mark on the shot list's row and on the timeline strip's cell, and under the inspector's header with **Close**. The inspector keeps what you wrote, and the next change tries again. The next change of the shot that goes through takes the line away.

From the top:

- **The preview**: the selected take, as an image or a playable video.
- **Generate from the Shot…**: fills the prompt bar on the canvas with a prompt built from the shot (its description, its framing and camera movement, or the original prompt) and its original model, and switches to the canvas. **Nothing is sent until you press send**, and the prompt bar shows the price.
- **Name**, **Status** and **Priority** (**None**, **Low**, **Medium**, **High**).
- **Assignee**: a project member, or **None**.
- **Deadline**: switch it on and pick a date. A red mark shows that it has passed.
- **Type** and **Length** in seconds. **Length** is saved when you press Return or Tab or leave the field, not while you type, and it reads lengths as the shot list does: "4,5", "4.5" and "1:30" (90 seconds); anything else gets a red frame and the help **Type the length in seconds, for example 4.5 or 1:30.** and is not saved. **Fit to the Video** gives the shot the video take's length. A new length moves the shots after it and their linked audio, as dragging the shot's edge on the timeline does: it is one step for **⌘Z**, and if linked audio of a later shot is in a locked track Flimmer offers **Unlock the Track and Change** (see [Linked sound when shots move](10-timeline.md#linked-sound-when-shots-move)).
- **Camera Movement**, **Description** and **Dialogue**.
- **Clips**, when the shot has more than one: see below.
- **Takes**.
- **Comments**.
- **References**.

![The shot inspector beside the storyboard for 01 Elevator doors: the take's player, Generate from the Shot, name, status, priority, assignee, deadline, type, length, camera movement and description](../screens/shot-inspector.webp)

### Takes

A take is an image or video that could be used for the shot. Under **Takes**:

- **Drop files from Finder** (PNG, JPEG, WebP, GIF, MP4, MOV, WebM) to add them as takes. An animated GIF or PNG as a take is a still picture: the film shows its first frame.
- **Add the Selected Canvas Image as a Take**.
- Right-click a take for:
  - **Choose This One**: makes it the take that is shown and used on the timeline;
  - **Use as Reference Image** or **Use as Video Source**: puts the take on the canvas, selected, with the prompt bar ready in image or video mode;
  - **Copy Address**;
  - **Delete Take…**. The media file stays among the project's assets.

### Clips

A shot can be split into several **clips** on the timeline (with ⌘B), for example to use two parts of the same video. When a shot has more than one clip, the inspector shows them under **Clips**:

- Select a clip to see and change its takes; each clip has its own take.
- Set each clip's length. **Fit** gives the clip its video's length from the start.
- **Add Clip** and **Delete Clip**. A shot always has at least one clip.

### Comments on a shot

Type in **Write a comment…** and click **Send**. The comment stays in the field until the server has it (a spinner shows meanwhile), and a second Return sends nothing. A comment you have begun stays when you switch to another shot and back, and so does a reply: **Reply** on another thread never empties one you have begun. Each comment can be answered (**Reply**) and resolved (**Resolve**); you can edit and delete your own. **Show Resolved** shows resolved threads too.

### References on a shot

Collect material for the shot under **References**: a **Title or Note** with an optional **Link**, or **Selected Pictures**. Edit a reference's title, description, tags and mood color with the pencil (**Edit Reference**), drag to reorder, and remove with **Remove Reference**.

## AI suggestions for shots

**Tools › AI and Rights › AI Shot Suggestions…** has a language model read the scenes and the shot list and suggest what is missing: **Missing Shot**, **Transition**, **Coverage Gap**, **Pacing** and **Continuity**.

1. Choose **Current Scene** or **All Scenes**.
2. Click **Analyze…**. This is one paid AI call, a text request: the first time for a service Flimmer shows what is sent and where, then it runs without asking ([AI services, keys and costs](07-ai-services-keys-and-costs.md)). Earlier suggestions are replaced.
3. Suggestions are grouped by priority. **Add Shot** creates the suggested shot in its scene, for free. **Dismiss** hides one; **Dismiss All** hides all.

The analysis may take the model a few minutes, and Flimmer waits for it longer than the server does. When the answer is lost on the way (the connection broke, or the sheet was closed), click **Analyze…** again for the same scenes: when nothing in them or their shots has changed, the server has kept the answer and gives it back, and the model is not paid a second time. Other scenes, or a shot changed meanwhile, are a new question and a new call.

Suggestions are kept while the project is open, so reopening the sheet does not cost again.
