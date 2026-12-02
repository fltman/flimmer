# Library

The **library** keeps a project's recurring elements: its characters, locations and props, each with reference images. Mention an entry in a prompt with `@`, and its reference images are sent with the prompt, so a character looks the same from shot to shot.

Open it with **Library** in the side panel: **View › Library** (⌥⌘I).

![The library in the side panel with the character A Dama (Lúcia Varela) open: Name in the Screenplay DAMA under her name, her description, Reference Images with five portraits and Add Selected Image, and States with New State](../screens/library-entity.webp)

## The list

The segmented control switches between **Characters**, **Locations** and **Props**. Each row shows the first reference image, the name, the description, and how many references and states the entry has.

- **Double-click** an entry to insert `@Name` in the prompt bar.
- **Drag** an entry onto the canvas to place its first reference image there. An entry without an image becomes a note with its name.
- Click the chevron to open the entry's details.

Right-click an entry for:

- **Show Reference Images and States**;
- **Edit…**;
- **Insert @Name in the Prompt**;
- **Add Selected Picture as Reference**;
- **Delete…**. Its reference images and states are deleted with it.

## Adding entries

- **The + button** creates a new character, location or prop, depending on the tab. If an image is selected on the canvas, it becomes the first reference.
- **From the canvas**: right-click an image and choose **Define As** › **Character…**, **Location…** or **Prop…**. The image becomes the entry's reference.
- **From the screenplay**: a breakdown creates the script's characters, locations and props in the library ([Screenplay](11-screenplay.md)).

The sheet, **New Character** and so on, asks for the **Type**, **Name** and a **Description** such as appearance, distinguishing features or mood. Click **Create**.

Creating and changing entries needs edit rights.

## Reference images

In an entry's details, under **Reference Images**:

- **Add Selected Image** adds the one image selected on the canvas.
- You can also right-click any image on the canvas and choose **Add as Reference to** and the entry.
- **The library says what it did**: **Added as a reference for Anna**, or **Already a reference for Anna** when the picture already was one, with **Show** to open the entry. While the change is on its way the choice is grayed out, so it cannot be made twice. A refusal says why: **The library did not save the change: …**.
- Click ✕ on a thumbnail, or right-click it and choose **Remove as Reference Image…**, to stop using it as a reference. The image stays in the project.

**Edit…** closes when the change is saved; if the server refuses, the sheet stays open with the reason. The name field has the focus when it opens.

### Name in the screenplay

**Name in the Screenplay**, in **Edit…**, is the name the screenplay uses for the entry when it is not the entry's own name: a character's cue, such as COBRA for Otávio "O Cobra" Valente, or the place in a location's scene heading, such as SUPPER CLUB – ROOFTOP. The entry's details show it under the name. Leave it empty when the screenplay uses the name itself; emptying it removes it. It is one line of at most 200 characters.

![Edit Character for A Dama (Lúcia Varela): Name, Name in the Screenplay with DAMA, Description, and Cancel and Save](../screens/library-edit.webp)

The screenplay's [relationship map and appearances by scene](11-screenplay.md#relationship-map-and-appearances-by-scene) and name suggestions match the name in the screenplay first, then the full name and a first name that no other character has. A cue that matches shows the library's name with the cue under it, so COBRA is Otávio and not a character of its own. Flimmer never guesses a nickname from a name: COBRA is Otávio only when Otávio has COBRA as his name in the screenplay. Two entries may have the same name in the screenplay; then neither is picked, and the map and the grid show the cue on its own with both entries named. Give them different names in the screenplay to tell them apart.

The field needs a Flimmer server that keeps it. With an older server, it is not shown.

### Undo in the library

Adding and removing a reference, renaming an entry and changing a state are undo steps, with names such as **Add Reference to “Anna”** and **Rename “Anna”**. The library is a side panel in every mode, so its steps are kept in the history of **Production**, the one mode history that holds nothing else: ⌘Z on the canvas or in the shots never undoes a library change. Undo it with **Undo** in the library's notice, or with ⌘Z in Produktion.

## States

A **state** is a variant of an entry with its own reference images: a costume, a time of day, a damaged condition. A character can have "Rain jacket" and "Night", a location "Winter", a prop "Broken".

- **New State**: give it a **Name** and a **Description** of how it differs from the usual look, and optionally tick **Use Selected Image as Reference**. Click **Create**.
- Each state's menu has **Edit…**, **Add Selected Picture as Reference** and **Delete…**.

States appear in the @-mention list as "Name (State)". Mentioning a state sends its reference images; if it has none, the entry's own are used.

## The library in other places

- **Name suggestions** in the screenplay come from the library's characters and locations, with their names in the screenplay first. Hold the pointer over a suggestion to see whose name in the screenplay it is.
- **Relationship Map for the Screenplay** and **Appearances per Scene in the Screenplay** in the screenplay link to library entries, by their name in the screenplay first; clicking one opens it in the side panel ([Screenplay](11-screenplay.md)).
- **Location Scouting** writes its reports per library location ([Production](12-production.md#location-scouting)).
- The continuity tool links characters, locations and props to scenes ([Screenplay](11-screenplay.md)).
