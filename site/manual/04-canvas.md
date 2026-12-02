# The canvas

The **Canvas** mode (⌘1) is an infinite board where a project's images, videos, sound, notes, sketches and references come together. Generated images land here, and from here you turn images into shots. When Flimmer is connected to a server, everyone in the project sees the same canvas, live, with each other's cursors ([Collaboration](16-collaboration.md)).

![The canvas of the demo project Blood on the Linen at 50 %: the tool palette on the left, the strip of scenes with their shots at the top, the minimap, the Setups frame full of stills and the top of the Inserts frame, and the prompt bar at the bottom](../screens/canvas-overview.webp)

## Around the board

- **Tool palette** (left): **Select and Move** (V), **Pan** (H), **Draw**, and buttons for **New Sticky Note**, **New Text**, **New Frame** and **New Portal**.
- **Breadcrumb and filter** (top left): where you are among the sub-canvases, and the **Filter**.
- **Timeline strip** (top): the project's scenes and shots ([Storyboard and shots](09-storyboard-and-shots.md)).
- **Minimap** (top right), and the avatars of collaborators on this canvas.
- **Zoom control** (bottom left): a connection dot, the zoom level and the zoom buttons. A green dot means **Live**: changes are shared at once. An orange dot means **Connecting…**: your changes are kept and sent when the connection is back.
- **Prompt bar** (bottom): AI generation ([Generating with the prompt bar](05-generating.md)). It is shown only if you can edit the project.

An empty canvas says **The canvas is empty** and suggests what to do: describe a picture in the prompt bar, drag pictures and sound in from Finder, or add a note with the tools on the left.

Press **?** on the canvas (with no text field active) to open **Keyboard Shortcuts**, the window that lists every key. It is also under **Help › Keyboard Shortcuts** ([Keyboard shortcuts](20-keyboard-shortcuts.md)).

## Moving around

| To | Do this |
|---|---|
| Pan | Scroll with two fingers; hold Space and drag; use **Pan** (H); or hold ⇧ and turn a mouse wheel |
| Zoom | Pinch, ⌘-scroll or a mouse wheel; ⌘+ and ⌘− (⌘= works as ⌘+ too) |
| See everything | ⌘0 or F, or **Zoom to Fit** in the right-click menu |
| Actual size | **View › Actual Size** (⇧⌘0), or click the percentage |
| Jump | Click or drag in the minimap |

Zoom goes from 5 % to 500 %. A two-finger double-tap on the trackpad toggles between two zoom levels. Each canvas remembers its own position and zoom.

**⌘L** (**View › Write a Prompt**) puts the cursor in the prompt bar, like the address field of a browser.

## Items on the canvas

| Item | Name in the app | How you add it |
|---|---|---|
| Image | **Image** | Drag from Finder, generate, or place from asset search or the library |
| Video | **Film** | Drag from Finder or generate |
| Sticky note | **Sticky note** | **New Sticky Note** (N, or ⌥⌘N) |
| Text | **Text** | **New Text** (T) |
| Frame (group) | **Frame** | **New Frame**, or **Group** (⌥⌘G) on a selection |
| Pen drawing | **Drawing** | **Pen** (P) |
| Arrow | **Arrow** | **Arrow** (A) |
| Rectangle, ellipse | **Rectangle**, **Ellipse** | **Rectangle** (R) and **Ellipse** (O) |
| Line | **Line** | **Line** (L) |
| Portal | **Portal** | **New Portal** (W) |
| Sound | **Audio** | Drag an audio file from Finder |
| 3D model | **3D model** | Drag a GLB or glTF file from Finder, or place one from **3D Worlds** |

New notes are yellow. An image placed from a library entry that has no picture becomes a note: blue for a character, green for a location, yellow for a prop.

### Adding files from Finder

Drag files onto the canvas to upload them to the project. They are placed where you drop them: pictures, videos and 3D models in a row to the right of that point, and sound in a stack under the row, so the files of one drop never lie on top of each other. While they upload, the window's subtitle says **Laddar upp …** (Uploading …).

A file that cannot be added does not stop the others. When the upload is done, a notice above the project lists each file that was left out, with its name and the whole reason, for example **The file could not be read as a film: it is empty, cut short or not a film file. Export or copy it again from the source and add it again.** You can select and copy the text. The notice stays, in every mode, until you close it with the **×** at its right edge or start another upload; VoiceOver reads it once when it appears.

- **Images and video**: PNG, JPEG, WebP, GIF, MP4, MOV and WebM.
- **Sound**: MP3, WAV, M4A, AAC, OGG, FLAC and AIFF. The file also becomes an audio clip for the timeline. Double-click a sound card, or click its play button, to listen.
- **3D models**: GLB and glTF. Use GLB if you can. A glTF file must hold everything itself: if its textures or buffers are separate files, Flimmer does not upload it and tells you which files it refers to. Export the model as GLB, or as glTF with embedded data, and drop it again.

### Which formats Flimmer reads

Flimmer takes a file by the ending of its name, and then reads what is inside it.

| | Endings Flimmer takes | What may be inside |
|---|---|---|
| **Images** | `.png`, `.jpg`/`.jpeg`, `.webp`, `.gif` | The image format the name says. |
| **Video** | `.mp4`, `.mov`, `.webm` | H.264, HEVC or MPEG-4 video in an MP4; H.264, HEVC or ProRes in a MOV (what an iPhone and a screen recording on a Mac make); VP8 or VP9 in a WebM. |
| **Sound** | `.mp3`, `.wav`, `.m4a`, `.aac`, `.ogg`, `.flac`, `.aif`/`.aiff` | The sound format the name says, including Opus or Vorbis in an Ogg file, AAC or Apple Lossless in an M4A, and large WAV files (RF64). Sound is converted to WAV when it is added. |

A file with another ending is not taken, and Flimmer says which endings are: **… cannot be used (allowed: PNG, JPEG, WebP, GIF, MP4, MOV, WebM)** for images and video, **… cannot be used (allowed: MP3, WAV, M4A, AAC, OGG, FLAC, AIFF)** for sound. Convert the file first: an MKV, AVI or WMV film to MP4 or MOV, a WMA, CAF or `.opus` sound file to WAV, M4A or FLAC. A conversion program such as HandBrake or ffmpeg does that.

**When the inside is not what the name says.** A server usually has a full ffmpeg, and Flimmer on this Mac carries a small one, so a server reads more kinds of content:

| What is inside the file | Flimmer server | Flimmer on this Mac |
|---|---|---|
| MP4, MOV, Matroska (MKV), WebM, AVI or Ogg; H.264, HEVC, VP8, VP9, MPEG-4 or ProRes video | read | read |
| WAV, AIFF, FLAC, CAF, MP3, AAC, Apple Lossless, Vorbis, Opus | read | read |
| Windows Media (WMV, WMA), MPEG-TS and MPEG-PS (camera and broadcast files), Flash video (FLV), MXF, AC-3, AMR | read, if the server's ffmpeg has them (a full ffmpeg does) | not read |
| Anything else, and files that are really a playlist or a script pointing at other files | not read | not read |

A file that cannot be read is refused when you add it, and nothing of it is kept: **The file is in the format "…", which the server does not open** names what the file really is, and **The file could not be read as film, sound or picture** means that nothing recognized it. Both end with what to do: convert the file to MP4 or MOV (film), or to WAV, MP3, M4A or FLAC (sound), and add it again.

A film file that is damaged is refused in the same way, and the message says what is wrong with it:

- **The file could not be read as a film: it is empty, cut short or not a film file.** The copy or the export did not finish, or the file is something else under a film's name. Export or copy it again from where it came.
- **The file has sound but no picture, so it is not a film.** Add it as sound instead, or export it again with its picture.
- **The file is not a QuickTime film, although its name says so.** Export it again as MP4 or MOV.

**A phone clip filmed upright** is shown and rendered upright: Flimmer follows the rotation the phone wrote into the file.

**An HDR clip** (a newer iPhone films in Dolby Vision, which is HLG underneath; an HDR10 file is PQ) is shown and rendered in SDR. Flimmer tone-maps it to ordinary BT.709 video, the same way in the preview, in its picture on the canvas and in the rendered film, so what you see is what the film gets. Its play mark on the canvas says **▶ HDR** and the shot says **HDR** on the timeline; the clip's prompt information and the shot's takes say **HDR clip, shown and rendered in SDR**, a note above the project names the HDR clips after an upload, and **Render Video** says how many are tone-mapped. The brightest highlights are rolled off rather than kept: the film is not HDR. A server whose ffmpeg is older than version 8 cannot tone-map, and the note then says that the film will look flat.

**A still picture** goes into the film through the same color-managed conversion to BT.709 as a video, so its colors in the film are the ones you see on the canvas.

**An animated GIF or an animated PNG** on the canvas plays as it is. Used as a shot's picture, it is a still: the film shows its **first frame**, and the timeline marks the shot ([Timeline](10-timeline.md#shots-on-the-video-track)).

## Selecting, moving and editing

- **Click** to select, **⇧-click** to add or remove, or drag a rectangle on empty canvas. ⌘A selects everything. Esc deselects and goes back to **Select and Move** (V).
- **Drag** to move. Locked items stay put. Dragging a frame takes its contents along.
- **Resize** with the handle in the bottom-right corner of a single selected item. Images and videos keep their proportions; hold ⌥ to free them. For other items, hold ⇧ to keep the proportions. The handle belongs to the select tool: with **Pan**, with the space bar held or with a drawing tool, a press on it pans or draws.
- **Edit text**: double-click a note, a text, or the name of a frame or portal, or select it and press Return. ⌘Return or a click outside saves. **Esc cancels**: the note keeps the text it had, as when you rename a file in Finder, and nothing is saved.
- **Delete**: ⌫. ⌘Z brings it back.

When you drop items inside an open frame, they join it; drag them out to leave it.

**Text that can't be saved is not thrown away.** If the note you are typing in is deleted, locked or becomes read-only while you type, Flimmer keeps your text and says so: **The text couldn't be saved: the node was deleted while you were typing. Copy it so that it isn't lost.**, or the same for a node that was locked or a canvas that became read-only. Copy the text before you close the message.

### Undo on the canvas

- ⌘Z and ⇧⌘Z undo and redo, up to 200 steps. Every step has a name, and **Edit › Undo** says what it takes back: **Undo Flytta** (Undo Move), **Undo New Sticky Note**, **Undo Ta bort 2 objekt** (Undo Delete 2 Items), **Undo Edit Text**. A whole drag is one step, and so is **Snap to Grid** on many items. A note or picture that the Copilot, an agent or a finished generation adds is a step of its own, also when it lands in the middle of your drag.
- **The canvas has its own undo history.** ⌘Z on the canvas never undoes something in another mode, and ⌘Z in the storyboard, the timeline or the screenplay never undoes the canvas. While you type in a note, ⌘Z undoes your typing; the text becomes one step, **Edit Text**, when you finish.
- **Other people's changes are not part of your undo history**, and an undo takes back only what your own step changed: if someone else wrote in a note after you moved it, ⌘Z moves it back and keeps their text.
- **Folding a frame up or open is not a step.** It is how the frame is shown (the others see it too), and ⌘Z never folds or opens a frame.
- **A result that lands keeps your selection.** A finished generation selects its pictures only when you have not selected something else since you started it and are not dragging.

## Drawing

Click **Draw** in the tool palette, or press P, A, R, O or L.

- Tools: **Pen** (P), **Arrow** (A), **Rectangle** (R), **Ellipse** (O) and **Line** (L).
- **Color**: **Black, White, Red, Blue, Green, Yellow, Purple** or **Orange**.
- **Line Width**: **Thin**, **Medium** or **Thick**.

Choose color and width before you draw. Esc or V goes back to selecting.

## Frames and groups

A frame (**Frame**) holds items together.

- **Arrange › Group** (⌥⌘G) puts the selection in a frame. **Ungroup** (⌥⇧⌘G) removes the frame and keeps the contents.
- **Collapse Group** shrinks a frame to a small card with its name and a summary such as "3 bilder, 1 lapp". **Expand Group**, or a double-click, opens it again. The small arrow on the frame does the same.
- Right-click a member and choose **Remove from the Group** to take one item out.

## Stacking order and locking

In the **Arrange** menu, or under **Order** in the right-click menu:

| Command | Shortcut |
|---|---|
| **Bring to Front** | ⌘] |
| **Bring Forward** | ⌥⌘] or ] |
| **Send Backward** | ⌥⌘[ or [ |
| **Send to Back** | ⌘[ |
| **Lock** / **Unlock** | ⇧⌘L |
| **Duplicate** | ⌘D |

On a Swedish keyboard, [ and ] are ⌥8 and ⌥9; Flimmer accepts them however you type them. Portals always lie at the bottom.

A locked item can't be deleted: **⌫** on a selection with locked items deletes the others and says **The 2 locked nodes were not deleted. Unlock them first.**

## Grid and minimap

In the **View** menu, while the canvas is in front:

- **Show Grid**, or G, shows a dot grid.
- **Snap to Grid** snaps items to the grid every time you drop them. **Arrange › Snap to Grid** snaps the selection once.
- **Show Minimap**, or M, shows the minimap. It shows images, frames, portals and the visible area; click or drag in it to move there. **Zoom to Fit** puts the content beside or below the minimap, never under it.

Flimmer remembers these settings between launches. When the timeline is in front, the same place in the **Show** menu has the timeline's **Snap to Edges** and **Follow the Playhead** instead ([Timeline](10-timeline.md)).

## Arranging automatically

**Arrange › Arrange Automatically**, also in the right-click menu, lays items out as **Grid**, **Horizontal Row**, **Vertical Column**, **Circle**, **Storyboard**, **Group by Type**, **Scatter** or **Timeline**.

With two or more items selected, only those are arranged; otherwise the whole canvas. Frames, portals and locked items stay where they are. The whole layout is one undo step.

## Portals and sub-canvases

A **portal** is a door to a sub-canvas: a canvas of its own inside the project, useful for keeping each scene, character or idea on its own board.

- **New Portal** (W) adds a portal. **Create Portal from Selection** moves the selected items into a new sub-canvas and leaves a portal in their place.
- **Go in**: double-click the portal, or right-click it and choose **Go Into …**.
- **Move items in**: drag them onto a portal and let go, or choose **Move to Canvas** and pick a canvas.
- **Go back**: ⌘↑, the back button, **View › Back to the Parent Canvas**, or click a level in the breadcrumb (for example "Canvas › Akt 1").
- The stack icon beside the breadcrumb lists **Canvas (Top Level)** and all **Sub-canvases** with their item counts.

A sub-canvas is named after its portal. Duplicating a portal gives a second door to the same sub-canvas.

## Filter

The **Filter** button at the top left finds things on a busy canvas.

- Type in **Search the canvas**. It matches text, names, prompts, file names and descriptions.
- Choose a type: **Images, Videos, Sticky Notes, Texts, Sound, Shapes, Drawings, Arrows, Lines**, or **All Types**.
- "3 av 12" shows how many items match. **Clear the filter**, or Esc in the search field, shows everything again.

Frames and portals are always shown.

## The right-click menu

What the menu offers depends on what you click. An item that calls a paid AI service shows **Paid** (Costs) or an estimated price, and its help says which service it calls.

**On empty canvas:**

- **New Sticky Note, Text, Frame, Portal Here**.
- **Comment Here**.
- **Arrange Automatically**, **Select All**, **Zoom to Fit**, **Zoom to 100 %**.
- In a sub-canvas: **Back to …**.

**On an item**, from the top:

- **Edit Text** or **Rename**; **Go Into …** for a portal; **Play** / **Pause** for sound.
- **Timeline**, for images and video: **Create Shot in the current scene** or **Create N Shots in …**, and **Add as a Take to** a shot in the scene ([Storyboard and shots](09-storyboard-and-shots.md)).
- **AI Tools**, for a single still image: **Quick Actions**, **Upscale** and **Create 3D World**. See below. While an upscale or a 3D world is being made from the image, the menu has **Cancel Upscale** or **Cancel 3D World** instead.
- For a single image or video: **Prompt Information**, **Compare with the Original** (for an upscaled image) and **Use as Project Image**.
- **Define As** **Character…**, **Location…** or **Prop…**, and **Add as Reference to** an existing entry ([Library](08-library.md)).
- **Tools**: **Item History**, **Comment Here**, and for still images **Image Versions…**, **Edit in Photoshop**, **Edit in Glimmer** (when Glimmer is installed) and **Send to ComfyUI** (with a server).
- **Arrange**: duplicate, group, ungroup, collapse, stacking order, arrange automatically, lock, make a portal, move to another canvas.
- **Delete**, in red; **Delete 3 objekt** when several are selected.

![The right-click menu on a still image on the canvas: the Timeline items, the AI Tools section with Quick Actions and Upscale marked Paid and Create 3D World without a mark, Prompt Information and Use as Project Image, the Library items, the Tools section with Item History, Comment Here, Image Versions…, Edit in Photoshop, Edit in Glimmer and Send to ComfyUI, then Arrange and Delete](../screens/canvas-context-menu.webp)

## AI tools on an image

**Quick Actions** and **Upscale** are paid jobs. When you choose one, Flimmer first shows what will run and its estimated price, with a button such as **Run (costs about $0.20)**; when it cannot tell the price, the button says **(the price is unknown)** and you tick **The price is unknown – I want to continue anyway** before it works. Nothing starts until you confirm. Progress then shows in the jobs strip above the prompt bar. The tools need edit rights in the project, and are grayed out for viewers. What is paid, and how Flimmer asks, is in [AI services, keys and costs](07-ai-services-keys-and-costs.md).

- **Quick Actions** generate a set of variations from one image: **Scene Coverage (Camera Angles)**, **Character in Different Poses**, **Dialogue Coverage**, **Time Jump (Time of Day, Weather)** (Time Jump), **Location Jump**, **Story Beats**, **B-Roll and Inserts** and **Character Sheet**. Each run makes six images with the image model chosen in the prompt bar, and each image is billed. The results land in a frame under the source image.
- **Upscale** **2×** or **4×** replaces the image with a larger version made by fal.ai's upscaler. The original is kept: **Compare with the Original** shows them side by side, and ⌘Z undoes the swap.
- **Create 3D World** costs nothing and asks nothing: it starts at once. The server, or Flimmer itself when it works on this Mac, builds a point cloud from the image; no AI provider is called and nothing is sent anywhere. Progress shows as **Building 3D world… N %**, and the 3D viewer opens when it is done.

### Comparing an upscale

**Compare Upscale** has three **View** modes: **Divider**, **Side by Side** and **Overlay** (with a slider for how much of the upscaled image shows). Zoom with + and −, reset with 0, close with Esc. The lightbox has the same comparison for an upscaled picture, behind its compare button.

## Lightbox

Double-click an image or video (or select it and press Return) to open it full size in the lightbox.

![The lightbox showing the ice-cube insert with the Prompt Information panel open: the picture, that it was uploaded, Analyze…, its type and size](../screens/lightbox-info.webp)

- ← and → step through every image and video on the canvas, top to bottom and left to right. Esc closes.
- Zoom with pinch, ⌘-scroll, + and −, or double-click; 0 resets. Drag to pan when zoomed.
- **Info** (I) shows the prompt information beside the picture (see below). Flimmer remembers whether it is open.
- **Save…** saves the original file to your Mac.
- The caption under the picture shows the prompt, the model and who generated it.
- For an upscaled picture, the compare button shows the picture before and after the upscale.
- Video plays with standard controls.

### 3D models

A GLB or glTF model opens in a 3D viewer in the lightbox. Drag to turn it, pinch or scroll to zoom, and ⌥-drag to pan. Animations and skins are not played, and models that use Draco, meshopt or Basis compression cannot be shown.

## Prompt information

Right-click an image or video and choose **Prompt Information**, or press I in the lightbox. Three tabs:

- **Details**: the **Prompt** with **Copy** and **Reuse Prompt** (which puts it in the prompt bar); the negative prompt, the style preset (by its name) and reference images; an **AI Description** with keywords; and facts such as when and by whom it was made, size, model, provider, seed and cost. If the image has no description yet, **Analyze…** asks an AI image model to write one. This is one paid call: it is a text request, so Flimmer shows its notice the first time per service instead of asking every time ([AI services, keys and costs](07-ai-services-keys-and-costs.md)). It needs edit rights, because the description is saved on the file.
- **Workflow**: the chain from reference images and prompt through the model to the result.
- **Provenance**, for generated items: earlier generations this one was made from, upscales, and the total cost of the chain.

## Item history

Right-click an item and choose **Item History** to see what is known about it, in the side panel:

- **Events**: when it was generated or uploaded, upscaled, saved as an image version, included in a saved canvas, or had its image replaced, with who and when.
- **Restore** on an image version, a saved canvas's copy or a previous image puts that back on the canvas, keeping its position. ⌘Z undoes it. Unlock a locked item first.
- **Related To**: the source image, variants from the same generation, and images made from this one. Click one to show it on the canvas.

The server keeps no change log per item, so the history is built from the item's own data, its image versions and the eight newest saved canvases of the current scene.

![Item History in the side panel for A Dama's picture: the picture, then Events with Version 2 saved and Version 1 saved, each with Restore, and Uploaded, with who and when](../screens/item-history.webp)

## Image versions

Right-click a still image and choose **Image Versions…** under **Tools**.

- **Save the Current Image as a New Version**.
- **Restore** puts a version back on the canvas. ⌘Z undoes it.
- Each version's menu has **Make Main Version**, **Archive** and **Delete…**; the image file itself is kept.
- **Compare**: select two versions with ⌘-click and compare them with a wipe slider.

Versions also come from **Edit in Glimmer** and **Edit in Photoshop**: every save there is a new version ([Working with Glimmer and Jämmer](14-glimmer-and-jammer.md)).

![The Image Versions sheet for A Dama's picture: Version 2 and Version 1 with their size, date and Restore, and Save the Current Image as a New Version at the bottom](../screens/image-versions.webp)

## Comments on the canvas

Right-click and choose **Comment Here** to pin a comment to that spot. Viewers can comment too.

- On an image, the comment is attached to the image (**Comment on the Image**, Comment on the Image). On empty canvas it is attached to the current scene (**Comment on the Scene**, Comment on the Scene); if the project has no scene yet, Flimmer creates "Scen 1".
- Type `@` and a name to notify someone. Click **Send**. The text stays in the field until the server has it; a second Return sends nothing.
- A click outside the popover closes it but **keeps what you wrote**: the **+** stays on the canvas (**Draft comment. Click to go on writing.**, Draft comment. Click to go on writing.), and a click on it opens the draft again. **Cancel** with text in the field asks **Discard the comment?**, with **Keep Writing** as the default, also for Esc.
- A reply begun in a thread stays when the thread closes.
- Pins show a number; nearby pins are grouped. Click a pin to read the thread, **Reply**, **Resolve** or **Reopen**. You can edit and delete your own comments.

**Tools › Integrations › Comments on the Canvas** has **Show Comments**, **Show Resolved Comments** and **Refresh Comments**.

## Making shots from the canvas

Select images or videos and:

- click **To the Timeline** on the timeline strip, or press ⇧⌘T (**Arrange › Create Shots from Selection**, Create Shots from Selection);
- drag them onto the timeline strip (it says **Drop to create shots**, Drop to create shots);
- or right-click and choose **Create Shot in the current scene**.

Each image becomes a shot in the selected scene, in left-to-right order, with the image as its first take and its prompt as the description ([Storyboard and shots](09-storyboard-and-shots.md)).

## Finding assets: Search Assets

**Tools › Search Assets…** (⇧⌘F) searches every image, video, reference and 3D model in the workspace.

- Type in **Search by file name or prompt**, and choose a type: **All, Images, Video, References** or **3D**.
- Tick **Date** to search a period; **From** and **To** then appear.
- Click a tag (`#name` with its count) to search by it.
- **Said in the Project** lists the sound clips and films whose transcripts say what you typed. The search runs on the server, in the project's own transcripts; no text is sent to any service. Choosing a hit takes you to that place on the timeline.
- ⌘-click or ⇧-click to select several results. Type in **Add a tag** and click **Tag** to tag them. Right-click a result for **Remove Tag**.
- **Put on the Canvas**, or a double-click, places the selected items on the canvas.

The command palette's last row, **Search the assets: “…”**, opens this search with what you typed.

## Snapshots and saved canvases

**Tools › Snapshots and Saved Canvases…** (⌘Y) has two tabs:

- **Project Snapshots**: a snapshot saves the whole project, including structure, canvas, scripts and production data.
  - Type a name and click **Save Snapshot**. **Automatic** saves one every 15 minutes up to every 4 hours, or **Off**.
  - **Restore…** replaces the project with the snapshot for everyone. A safety snapshot is saved first. Members are not changed.
- **Saved Canvases**: saved copies of the canvas, per scene. Type a name and click **Save the Canvas**. **Restore…** replaces the whole canvas for everyone; ⌘Z undoes it.

![The Snapshots and Saved Canvases sheet on the Project Snapshots tab: the name field, Save Snapshot and Automatic, and two snapshots, Verse one approved and Rough cut locked, each with its size and contents and Restore…](../screens/snapshots.webp)

![The same sheet on the Saved Canvases tab: the scene, the name field and Save the Canvas, and two saved canvases, Setups only and Whole board, before the dance, each with Restore…](../screens/saved-canvases.webp)

## 3D worlds

**Tools › Integrations › 3D Worlds…** is the project's 3D library.

- **Upload…** accepts point clouds (PLY), USDZ, OBJ, GLB, glTF and splat files. Splat files are stored but cannot be shown in Flimmer. A file must be what its name says, and a GLB or glTF model must be glTF 2.0 with nothing in separate files; otherwise the upload is refused with the reason. The largest file is 500 MB (64 MB for a `.gltf`).
- **Open** shows a model or point cloud in the viewer. Drag to orbit. **Focal Length** sets the lens from 14 to 135 mm.
- **Capture Image** (⌘Return) puts the current view on the canvas as a new image, with the focal length and camera position saved with it.
- **Put on the Canvas** puts a GLB or glTF model on the canvas as a 3D card.

## Editing in Photoshop

Right-click a still image and choose **Edit in Photoshop**. Flimmer downloads a working copy and opens it in Photoshop, or in your default image app if Photoshop is not installed. Each time you save (⌘S), Flimmer uploads the change as a new version and updates the image on the canvas. The image shows a blue **Ps** badge while it is linked.

**Disconnect from Photoshop** stops watching and deletes the working copy. Links end when you close the project. A working copy with a save in it that never reached Flimmer is kept instead (see below).

## Editing in Glimmer, and covers

If Glimmer, the image editor of the same family, is installed, **Edit in Glimmer** under **Tools** in an image's right-click menu opens the picture in Glimmer, and every ⌘S there becomes a new version on the canvas, marked with a purple **Gl** badge while it is linked. The Copilot can also have Glimmer make a cover, which lands on the canvas beside the story's scenes as one undo step, **Cover from Glimmer**. Both are described in [Working with Glimmer and Jämmer](14-glimmer-and-jammer.md).

## Edits that never came back

If you save in Glimmer, Jämmer or Photoshop while the link to Flimmer is gone (Flimmer had quit, or an upload failed), the work is kept in the working copy, and the next time you open the project a bar says so, for example **An edit in Glimmer never came back to Flimmer**. Each edit has **Fetch In** (: a picture becomes a new version, a sound a new take), **Show the File** (in Finder) and **Discard** (which asks first). The bar can be hidden; the list stays under **File › Edits That Did Not Come Back…** for as long as a copy exists. Where the copies are kept and how Flimmer checks a save that was on its way is in [Troubleshooting](21-troubleshooting.md).

## Changes kept on this Mac

Changes on the canvas are saved on the server about two seconds after you make them (when Flimmer works on this Mac, the server is Flimmer's own helper). Until the server has confirmed a change, Flimmer also keeps it on this Mac, for you, per workspace and project: it is written before each save is sent, at most five times a second while you drag, and at once when you close the window, quit or sign out. A save the server refuses or never answers (you are offline, it answers with an error, your session has ended, Flimmer quits or crashes) is therefore not lost: the next time you open the project, Flimmer sends it. This also holds for what an agent changes on the canvas through the agent API. A change is removed from this Mac only when the server has confirmed it, or when you choose so yourself.

When the project opens, each kept change is compared with the canvas on the server:

- **Unchanged on the server**: everything is sent in one save, and nothing is asked.
- **Changed or deleted by someone else meanwhile**: **The canvas changed on the server while your changes were waiting** lists the items, and nothing of them is sent until you choose. For each item, or for all (**Keep Mine for All**, **Take the Server’s for All**): **Keep Mine** sends your change, and on an item the server deleted it makes the item again (the row says so); **Take the Server’s** lets your change go and keeps the server's. Nothing is chosen for you, and Return chooses nothing. **Cancel** (also Esc) keeps your changes for the next time: the project then says **3 canvas changes are waiting for your choice.**, and **Show…** opens the list again.
- **Offline, or signed out**: they wait, and are sent when the server answers again or after you sign in again with the same account.
- **The project is gone from the server**: the project browser offers to save the changes as a new project or export them ([Troubleshooting](21-troubleshooting.md)).

When you open a project again whose window you closed while its last save was still on its way, Flimmer first waits for the server to answer that save, and only then reads the canvas, so the window never shows the canvas from before your change. If it takes more than a moment, the window says **Waiting for the previous save to finish…** with **Stop**. **Stop** opens the project at once: the kept changes are sent as usual, and nothing is thrown away.

Beside the changes, Flimmer keeps the whole canvas as the server had it when the first change began to wait, so that a project the server loses can still be saved as a new project with all of its canvas. Only you see these copies: another account on the same Mac, or another workspace, never does, and nothing with a key or a password is kept. If the kept changes cannot be read (a damaged file), the file is moved aside and kept, and the project says where it is.

**A save the server refuses because of a file.** If a node points at a file you cannot reach (one of another workspace's files, for example), the server refuses the save, and the project says **The node "…" points at a file you can't reach, so the server didn't take the change.** The change stays on this Mac and is not sent again until you change the node. **Select Node** selects it, so you can replace or remove the file.

**Closing with changes that could not be saved.** If you close a project whose canvas changes the server has not taken, and they could not be kept on this Mac either, Flimmer asks **The changes could not be saved**, with **Try Again**, **Close Anyway** and **Export the Changes…**, which saves them to a file first.

**Signing out** asks first when changes on the canvas or text in a screenplay are kept on this Mac: **Changes in 2 projects have not been saved on the server.** **Keep** (the default, and Esc) keeps them for the next time you sign in; **Discard** removes them. **Discard** never lets a change reach the server behind your back: what has not been sent yet is never sent. A save that is already on its way cannot be called back, so Flimmer waits for the server to answer it before it signs you out; if the server took it, Flimmer says **2 changes were saved before you discarded**, with **Show** (which stops the sign-out and opens the project with those items selected) and **Sign Out**. Signing out exists only when Flimmer is connected to a server.

## ComfyUI

If your studio runs ComfyUI, a Flimmer server can send images to it. This needs a server: when Flimmer works on this Mac, **Send to ComfyUI** is not in the menu ([Working on this Mac](22-working-on-this-mac.md)). Open **Tools › Integrations › ComfyUI…**.

- **Connection**: whether the server is connected to ComfyUI, and at which address. The connection is shared by everyone on the server, so only a **server administrator** can change it: an administrator enters the ComfyUI **Address** (default `ws://localhost:8188/ws`) and clicks **Connect**, or **Disconnect…**. The server must also allow the address. For everyone else the buttons are not there, and the panel says **Only the server’s administrators can connect or disconnect ComfyUI.**, or, on a server that has named no administrators, that the connection is set where the server is started ([Running your own server](15-running-the-server.md#comfyui)).
- **Send the Selected Image**: choose a workflow and click **Send to ComfyUI**. You can also right-click an image and choose **Send to ComfyUI**. A workflow that needs no picture is started with **Queue Without an Image**.
- **Jobs**: follow progress, then **Import to the Canvas** to place the results next to the source image.
- **Saved Workflows**: add your own ComfyUI workflows in API format (JSON), with `__IMAGE_URL__` and `__NODE_ID__` as placeholders. Workflows are shared in the workspace. A workflow is passed on to ComfyUI as it is and can do anything ComfyUI can; [Running your own server](15-running-the-server.md#comfyui) says what that means for where ComfyUI should stand.

ComfyUI runs on your own hardware, so Flimmer does not count it as a paid call.
