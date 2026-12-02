# Screenplay

The **Screenplay** mode, ⌘5, is a screenplay editor in standard film format. Several people can write in the same script at once. From the script you can create scenes for the storyboard, break it down into characters, locations and props, run AI analyses, and export to Fountain, Final Draft and PDF.

![The Screenplay mode with the screenplay of Blood on the Linen: the script list on the left, a formatted page with scene headings, action, the cues COBRA and DAMA and their dialogue, and the status bar](../screens/screenplay-editor.webp)

## The script list

The column on the left, under **Screenplay**, lists the project's scripts. If a script is tied to a story, the story's name appears under it.

- **New Screenplay**, at the bottom, asks for a name (the default is "Manus 1", "Manus 2" and so on) and opens the new script.
- Right-click a script for:
  - **Rename…**;
  - **Story**: tie the script to one of the project's stories, or **No Story**. The story is used by scene sync and the story clock;
  - **Delete Screenplay…**. The script, its versions, branches and comments are deleted for everyone. This cannot be undone.

The same three commands are also at the bottom of the **Screenplay** menu in the editor's top bar.

**A script stays when its story is deleted.** Deleting a story puts the story, its scenes and its shots in the project's trash ([Storyboard and shots](09-storyboard-and-shots.md)), but not its scripts. A script whose story is in the trash has a line with a trash symbol under its name, **The story “Hamnen” is in the trash**, and under it **Restore Story**, which brings the story back with everything that went with it; ⌘Z puts it back in the trash. The same command is first in the script's right-click menu. Restoring needs edit rights.

You can also open a script from the command palette (⌘K): every script is listed with the subtitle **Open Screenplay**.

Creating, renaming and deleting scripts needs edit rights in the project.

## The top bar

From left to right:

- **The element picker**: **Scene Heading**, **Action**, **Character**, **Dialogue**, **Parenthetical** and **Transition**. It shows, and sets, the element of the paragraph the caret is in. In a narrow window it becomes a pop-up menu.
- **Screenplay** menu: export, scene sync, view options, and the script's rename, story and delete commands.
- **Screenplay Tools** menu: the writing and analysis tools described below.
- **Avatars** of the co-writers who have the script open.
- **Comments** and **Versions**: open those panels beside the script.
- **Connection status**: a green **Live** when you are connected and can write, a green **Read Only** when you can only read, an orange **Connecting…** while connecting.

When the window is narrow, the bar gives up words before it gives up controls: the element picker becomes a pop-up menu, then the menus and the two panel switches show only their icons. In the narrowest bar, a narrow window with the inspector open, **Screenplay**, **Screenplay Tools**, **Comments** and **Versions** are in one **More** menu (…) beside the element picker and the connection status, and the co-writers' avatars are left out. The commands in it are the same as in the wider bar.

## Writing

The page uses Courier 12 pt in a 6-inch column, like a printed screenplay. Each paragraph has one element:

| Shortcut | Element | Layout |
|---|---|---|
| ⌘1 | **Scene Heading** | bold, capitals, extra space above |
| ⌘2 | **Action** | full width |
| ⌘3 | **Character** | capitals, indented |
| ⌘4 | **Dialogue** | indented, narrow column |
| ⌘5 | **Parenthetical** | indented between character and dialogue |
| ⌘6 | **Transition** | capitals, right-aligned |

The same six are in the menu bar under **Format › Script Element**. While the page has keyboard focus, ⌘1 to ⌘6 set the element. Outside the page they switch the project's mode as usual.

### Return and Tab

**Return** starts a new paragraph with the element that conventionally comes next:

| After | Return gives |
|---|---|
| Scene heading | Action |
| Action | Action |
| Character | Dialogue |
| Parenthetical | Dialogue |
| Dialogue | Action |
| Transition | Scene heading |

**Tab** changes the element of the current paragraph: Action and Character switch with each other, Dialogue and Parenthetical switch with each other, and Scene heading and Transition become Action. If a name suggestion is showing, Tab accepts it instead.

**Shift-Return** (⇧⏎) inserts a line break inside the same paragraph.

### Typing conventions

Flimmer recognizes the usual Fountain conventions while you type:

- An action line that starts with **INT.**, **EXT.**, **INT./EXT.** or **I/E.** becomes a scene heading. The full stop is needed.
- An action line in capitals that ends with a colon, such as `CUT TO:`, becomes a transition.

Scene headings, character names and transitions are drawn in capitals whatever you type. The text keeps what you typed, and exports write capitals. Automatic curly quotes and dashes are switched off, as screenplays expect.

### Name suggestions

When the caret is at the end of a character or scene heading line, up to six suggestions appear in the status bar at the bottom. Click one, or press Tab to take the first.

- For a character line, Flimmer suggests names from the project's library, with the entries' names in the screenplay first, and names already used in the script. When what you typed matches a name exactly, it also offers the name with **(V.O.)**, **(O.S.)**, **(O.C.)** and **(CONT'D)**.
- For a scene heading, after `INT.` or `EXT.` it suggests the library's locations. It stops once you have written a time of day, such as DAY, NIGHT, CONTINUOUS or the Swedish DAG, NATT, KVÄLL.

### Bold, italic and underline

The **Format** menu in the menu bar has **Bold** (⌘B), **Italic** (⌘I) and **Underline** (⌘U). They work in the Manus mode only.

- With text selected, the command formats it, or removes the formatting if all of it already has it.
- With just a caret, it applies to what you type next.
- A tick in the menu shows which formatting the selection already has.

Formatting can be undone, syncs to co-writers, survives changing a paragraph's element and is kept in all three export formats.

### Page breaks and the status bar

Dashed lines mark where a new page starts, with the page number in the right margin. The page count is an estimate of about 55 lines per page; the exact layout is decided when you export a PDF. Turn the lines off with **Screenplays › Show Page Breaks**.

The status bar shows the current element, **Page X of Y** and the word count.

## Saving and undo

There is no Save command. What you type is sent to the server within a fraction of a second and appears for everyone with the script open.

**Your text is written to this Mac first.** Every open script keeps a journal on this Mac: what you type is written to disk at most a quarter of a second after you type it, and always before it is sent. It stays there until the server has said that it has stored it. So text is not lost when Flimmer crashes or quits, when the window is closed while you are offline, or when the connection breaks or your access changes while text is on its way: at most the last quarter second of typing goes with a crash. The journal is kept per account, workspace, project and script, readable only by you.

When the text gets through, it is **merged** with what others wrote meanwhile, paragraph by paragraph, not written over it. When you open a project whose text did not get through last time, Flimmer sends it and says so in a line at the top of the project window, for example **3 paragraphs of text in the screenplay "Filmen" that had not been saved last time have been sent.**, with **Show** and **OK**. With a server older than the app, the text stays on this Mac until the next time you open the project and Flimmer has checked that the server has it.

When text cannot be sent as it is, the editor shows a band above the page. The text is still on this Mac, and the band has **Export…**, which saves it as a Fountain file, and **OK**, which only closes the band:

| Band | When |
|---|---|
| **Your text that had not been saved has been sent now.** | information only |
| **The screenplay changed while your text waited (N places).** | the same place was changed on the server: see the sheet below |
| **The screenplay was replaced on the server (a version was restored or the text was swapped) while your text waited.** | someone restored a version, switched branch or replaced the text |
| **The screenplay is no longer on the server. Your text is still on this Mac.**, or **… deleted the screenplay from the server.** with the person's name | the script was deleted |
| **You can only read the screenplay now. Your text that was not sent is still on this Mac.** | your role became viewer |
| **The change is too large to send at once – it is still on this Mac.** | a paste far larger than the server takes in one go |

The bands for a collision, a replaced script and a deleted script also have **Show…**, which opens the sheet where you choose.

### Your text and the server's: the choice sheets

**Your Text and the Server’s** opens when your text and the server's collided, or when the script was replaced while your text waited.

- **After a collision** it lists each place that collided, under its scene heading (**Before the first scene**, Before the first scene, for text above the first heading), with **Your text** and **On the server** side by side. **(nothing here – removed)** means that side removed the passage. For each place, choose **Keep Mine** or **Keep the Server’s**. Nothing is chosen by itself.
- **After a replaced script** it shows both whole texts. **Save My Text as a Branch…** is marked **Suggested**. Two more buttons are offered: **Put My Text Back** replaces the server's text with yours (the server's text can be had back with ⌘Z and under **Versions**), and **Discard My Text…** asks **Discard your text?** before it removes the text that exists only on this Mac. That cannot be undone.
- **Save My Text as a Branch…**, with the name in **Branch name**, saves all of your text as a new branch of the script ([Branches](#branches)). The server's text is not changed. Your text is let go on this Mac only once the branch has been read back from the server.
- **Export…** saves your text as a Fountain file. It stays on this Mac too.
- **Later**, or Esc, closes the sheet and leaves everything on this Mac.

The sheet has no default button: Return chooses nothing.

**The Screenplay Is No Longer There** opens when the script has been deleted on the server but the project is still there. Type a name in **Name of the new screenplay** and click **Save as New Screenplay…** to make a new script in the project with your text; it is let go on this Mac only once the new script has been read back. **Export…** saves it as a file, and **Cancel**, or Esc, leaves it on this Mac.

If a save or the read-back fails, the sheet says so and your text stays: **The saved text did not read back the same. Your text is still on this Mac.**.

### Undo

⌘Z and ⇧⌘Z undo and redo. The script has its own undo history: ⌘Z in the screenplay never undoes something on the canvas or in the shots. Every step has a name in **Edit › Undo**: typing, **Move Scene** (in the scene overview), **Restore Version**, **Switch Branch**, **Merge Branch**, **Cut Scene** and **Insert Scene** (Cut Scene and Insert Scene, from the stash), **Use Suggestion**, **Use Rewrite**, **Fill In Name** (a suggested name), **Change to Dialog** (ue, an element), **Bold**, **Italic** and **Underline**. A tool that replaces the whole text, such as a version restored or another branch, is one step: ⌘Z gives the text back as it was. When **INT.** or **EXT.** makes a line a scene heading, that is a step of its own: the first ⌘Z takes the heading back and keeps what you typed, the second takes the character.

When someone else changes the script, your undo history starts again from their change: Flimmer never applies an old step to a text that has changed under it.

## Focus and typewriter modes

Both are toggles in the **Screenplay** menu:

- **Typewriter Mode** keeps the line you are typing in the middle of the window.
- **Focus Mode** shows only the page. The script list and the side panel are hidden, and so are the top bar's menus. Leave it with Esc, the **Leave Focus Mode** button, or the menu.

Flimmer remembers the page break and typewriter settings between launches.

In a narrow window the page first gives up its side margins and then scales down, but lines always break exactly as on the full page.

## Co-writers

Everyone who has the script open appears as a round avatar in the top bar (up to four, then "+N"). The tooltip says whether the person is reading or writing.

On the page, each co-writer's caret and selection are drawn in their color. Their name shows above the caret for a few seconds after it moves, then shrinks to a small flag. Co-writing needs a Flimmer server ([Collaboration](16-collaboration.md)).

## Comments

**Comments** opens the comments beside the script.

1. Select a passage in the script. It appears in quotes at the top of the panel.
2. Type in **Write a comment** and click **Add**.

Each thread starts with the quoted passage. Click it to select that passage in the script again; if the text has since been removed, the quote can no longer be clicked. Reply in **Reply…**. **Delete** deletes a comment written in Flimmer, with its replies, or a reply.

Comments are linked to their passage by its text. They are not highlighted in the script itself.

## Versions

**Versions** opens the version list beside the script.

- **Save a version**: type a label in **Label, for example Draft 2** and click **Save Version** or press Return.
- **Compare**: select a version. **Compare With** is set to **Current Text** or another version. Added lines are green, removed lines red, with a count of each. **Show the Text** shows the version as plain text instead.
- **Restore**: **Restore…** replaces the script with the selected version. The current text is first saved as a version called **Before Restore**, so you can go back. The change appears at once for everyone writing.

Production revisions ([Branches](#branches)) are listed here too, with their color.

![The Versions panel beside the screenplay: the label field and Save Version, the saved version Director's draft, and the note to choose a version to compare](../screens/screenplay-versions.webp)

## Syncing scenes to the project

**Screenplay › Sync Scenes to the Project…** turns the script's scene headings into scenes in a story, so the storyboard, shot list and timeline follow the script. It uses no AI and costs nothing.

1. Choose the **Story**. If the project has no story yet, one named "Main Story" is created.
2. Look at the preview. It lists what **Created**, **Uppdateras** (is updated: type, time and order), **Kopplas bort** (is unlinked: the heading no longer exists, the scene is kept and moved last), and what is moved after the script's scenes.
3. Click **Sync**.

Scenes are matched by name against the headings. INT/EXT, location and time of day are read from each heading. No scenes or shots are deleted.

## Script tools

The script's tools open in the side panel beside the script, so you can read and write while you use them. Open them from the editor's **Screenplay Tools** menu, or from the menu bar under **Tools › Screenplay**, which has the eight panels: **AI Writer**, **Dramaturg**, **Rewrite**, **Breakdown**, **Branches**, **Scene Overview**, **Versions** and **Comments**. The panel's header has a picker to switch tool; **Close** or Esc closes it.

| Tool | What it does | Cost |
|---|---|---|
| **AI Writer** | A chat assistant that builds stories, scenes and shots and writes script text | Paid per message |
| **Dramaturg** | Nine kinds of analysis of the script | Paid per analysis |
| **Rewrite** | Rewrites a scene or a selection to your instructions | Paid per rewrite |
| **Breakdown** | Lists characters, locations, props and scenes; imports script files | The breakdown is paid; import is free |
| **Branches** | Branches, a stash of set-aside text, and production revisions | Free |
| **Scene Overview** | Scene cards you can reorder, and structure templates | Free |

The **Screenplay Tools** menu has more: **Relationship Map** and **Appearances by Scene** replace the page with a view of the script's cast, and **Continuity…** and **From Script to Animatic…** (see [Audio tools](13-audio-tools.md)) open as sheets. The command palette (⌘K) also has **Relationship Map for the Screenplay**, **Appearances per Scene in the Screenplay** and **Spatial Lens (Dramaturg)**.

What every paid call asks before it goes is in [AI services, keys and costs](07-ai-services-keys-and-costs.md).

### Applying changes to the script

Tools that propose new script text (structure templates, the AI writer, rewrites and imports) never change the script directly. They open a preview, **Change the Screenplay**, where you choose the **Placement**:

- **Replace Scenes with the Same Heading**, when the headings match;
- **Replace Scene: …**, for one scene;
- **Add at the End**;
- **Replace the Whole Screenplay**.

The preview shows the difference from the current text. When you click **Change the Screenplay**, the current text is first saved as a version, so you can restore it under **Versions**. The change appears at once for everyone writing.

### AI writer

The AI writer can read the project's structure and your attachments, create and change stories, scenes and shots, and write script text. **It cannot delete anything.** It has three tabs:

- **Chat**: type in **Write to the AI writer…** and click **Send** or press Return. The answer streams in. **Cancel** stops it; changes it had already made stay. Your message stays in the field until the server has it; if sending fails, it stays there with the reason. The draft and a running answer stay when you switch to another script tool and back, and the draft stays when you close the project.
  - **Every answer says what it changed.** Under an answer that changed something in the project, Flimmer lists the changes under **Changed:**, one line each, such as *Skapade scenen ”Fyren”*. The list comes from the server, not from the AI's own text, and each line appears as the change is made. If you cancel, or the answer fails, the changes made so far are listed under **Changed before the answer was interrupted:**, and that list stays in the chat's history. An answer without a list changed nothing.
  - **Deleting is yours to do.** The AI writer has no way to delete a story, a scene or a shot, and it is told to say so and tell you how. If it tries anyway, nothing happens, and its answer ends with **Inget togs bort.** (Nothing was deleted.).
  - It creates and changes things as soon as it decides to, without asking about each change; that is why the list is there. When it rewrites a whole script, the server first saves the text as it was as a version called **Before the AI writer's change** with the date and time, and the line under the answer says so. Open **Versions**, select that version and click **Restore…** to get the text back.
  - **Every message is a paid AI call, and a longer history costs more.** A message is a text request: the first one to the workspace's text service shows the notice **Send to …?** with what is sent, and after **Send** messages go without a dialog. When the price is unknown, the dialog asks until you have ticked **The price is unknown – I want to continue anyway** for that service. When the assistant uses its tools it makes several calls, so a message can cost more than the estimate.
  - Script text it writes is offered with **Preview Suggestion … in the Screenplay…**, which opens the change preview.
- **Structure**: the project's stories, scenes and shots as a tree. Double-click an item, or choose **Insert Reference in the Message**, to point the assistant at it.
- **Attachments**: **Attach File…** adds text, Markdown, PDF, Word, RTF or image files, up to 20 MB. Text documents are free. Images are described by an AI image model so the assistant can read them, which is a small paid call per image, and Flimmer asks first.

The **More Actions** menu has **Refresh** and **Clear History…**. The chat history is your own, per project.

### Dramaturg

Choose an analysis in the menu beside **Analysis** and click **Analyze…**. **Each analysis sends the whole script to an AI model and is one paid call.** Flimmer shows the number of characters it will send and the estimated price, and asks first. Scripts up to 100,000 characters can be analyzed.

| Analysis | What you get |
|---|---|
| **Structure and Pacing** | Acts with scene ranges, turning points (inciting incident, midpoint, climax, resolution), each character's share of the dialogue, and a chart of dialogue against action per scene |
| **Emotional Arcs** | An intensity chart over the script and each character's emotion per scene |
| **Relationships** | The characters and the relationships between them, with type and description |
| **Dialogue Voices** | An overall score, each character's tone, vocabulary and line length, voices that sound alike, and suggestions |
| **Themes** | A heat map of themes per scene |
| **Space Lens** | Spatial energy per scene (from claustrophobic to isolated), a diagnosis, the acts' spaces, per-scene details and visual callbacks |
| **Story Clock** | The story on a clock face with eight beats; see below |
| **What If …** | Type a **Scenario**; you get a summary and its consequences, graded by size |
| **Genre Comparison** | Similar films, strengths and gaps; type a genre in **Genre (Optional)** or leave it empty and the model guesses |

**Results are kept on this Mac**: they are there when you switch to another tool and back, and when you open the project again, also after Flimmer has been quit. An analysis that is still running when you switch, or when you close the project, lands anyway. If Flimmer was quit before it came, the server keeps the answer you paid for, and the next time you open the project Flimmer fetches it. Only when the server does not know the run does the Dramaturg say **Stopped when the window was closed, before the answer came.**, and you can run it again. The same holds for **Rewrite…** and **Talk About the Screenplay**. While one runs, its button is grayed out, so the same analysis is not paid for twice. Run it again with **Run Again…**.

![The Dramaturg panel beside the script before an analysis, with Structure and Pacing chosen under Analysis, the Analyze… button and the notes on what the analysis sends and what it costs](../screens/screenplay-dramaturg.webp)

#### Story clock

The story clock places a story's scenes on a clock face in four acts and eight beats: **Opening Image**, **Inciting Incident**, **Lock-In**, **First Culmination**, **Midpoint**, **Main Culmination**, **Rock Bottom** and **Climax**.

- Choose a story. The result is saved on that story; without a story it is shown but not saved.
- **Analyze…** sends the whole script to an AI model (one paid call, with confirmation). You get a balance chart of the acts, mirrorings and suggestions.
- Under **Beats** you can place a scene on each beat by hand. Showing the saved clock and moving scenes is free.

### Rewrite

**Rewrite** has two modes:

- **Rewrite a Scene**: pick the scene, or turn on **Only the Selected Text** after selecting a passage. Write an **Instruction**, for example "Make the dialogue shorter and more charged", and click **Rewrite…**. This is one paid call, and Flimmer asks first with the estimated price. The result appears under **Suggestion**:
  - for a scene, **Preview and Replace…** opens the change preview;
  - for a selection, **Replace the Selection** replaces it in the editor, and you can undo it with ⌘Z;
  - **Copy** copies the text.
- **Talk About the Screenplay**: discuss the script with an AI dramaturg and ask for rewrites. The whole script is sent with every message, so every question costs. Its messages are text requests, as in the AI writer. Rewritten passages can be previewed and inserted. The conversation is not saved on the server, but it stays as long as the project window is open, also when you switch tools; **More Actions › Clear the Conversation…** clears it.

The script changes only when you approve a preview or replace a selection.

### Breakdown

A breakdown lists the script's characters, locations, props and scenes, which you can then create in the library and in a story.

1. **New Breakdown…**. An AI model reads the whole saved script; this is one paid call and can take a few minutes. Flimmer asks first.
2. Check the result under **Characters**, **Locations**, **Prop** and **Scenes** (Characters, Locations, Props, Scenes). Each item has a checkbox. **Edit** lets you change names, descriptions and scene lists before you apply them.
3. Under **Scenes To** choose only the library (no scenes) or a story.
4. Click **Apply**. Flimmer creates the checked characters, locations and props in the library (existing names are skipped). With a story chosen, it also creates the checked scenes, links them to their characters, locations and props, and makes one shot per line of dialogue.

Applying the same breakdown twice creates the scenes and shots again, so Flimmer asks first.

**Importing a script:** **More Actions › Import Screenplay File (Fountain, TXT, FDX)…** reads a `.fountain`, `.txt` or `.fdx` file of up to 10 MB and opens the change preview, set to replace the whole script. Import is free. PDF files cannot be imported.

The breakdowns themselves are kept on the server. The list shows the breakdowns started on this Mac, because only their ids are kept here; a breakdown started on another computer is not listed.

### Branches

**Branches** has three tabs, all free:

- **Branches**: try another way through the screenplay. A branch is not a version: the screenplay's versions are under **Versions**.
  - Type a name and click **New Branch**.
  - Select a branch to see how it differs from the editor. Its actions menu has **Switch to the Branch…** (: the main text is saved as a version first, and the branch is loaded for everyone), **Overwrite with the Editor’s Text…**, **Merge into the Main Script…** and **Delete the Branch…**. Each asks for confirmation.
  - While a branch is in the editor, a banner says so and offers **Save to the Branch**. Select **Main Script** and **Back to the Main Script…** to return.
- **Stash**: keep scenes, passages and ideas for later.
  - **Put Aside a Scene** and **Put Aside the Selection** each offer **Put Aside a Copy** or **Put Aside and Remove from the Screenplay**.
  - You can also type a line or idea, choose its type (scene, dialogue, action, note) and click **Put Aside**.
  - Each item can be inserted with **Insert at the Cursor** (Insert at the Cursor, or **Replace the Selection** with a selection), **Insert at the End of the Scene** or **Insert at the End of the Screenplay**, copied, or deleted with **Delete…**.
- **Revisions**: a new revision saves a locked, colored copy for production, with a label such as "Shooting script v2". The colors follow the industry order: blue, pink, yellow, green, goldenrod, salmon, lavender, buff. Compare and restore revisions under **Versions**.

### Scene overview

**Scene Overview** shows one card per scene heading, with the first lines of its action. Click a card to jump to the scene. Drag a card, or use **Move Up** / **Move Down**, to move the whole scene in the script; ⌘Z undoes the move.

A structure template can be laid over the cards, so each scene shows the step it falls on. The built-in templates are three-act structure (Syd Field), Save the Cat! (Blake Snyder), the hero's journey (Campbell and Vogler), Dan Harmon's Story Circle, Story Clock (Seth Worley) and five-act structure (Freytag). The **…** menu has:

- **Insert the Template into the Screenplay…**: one scene heading and description per step, through the change preview. A good way to start an empty script.
- **New Custom Template…**: name your steps, set where each falls in percent and describe what happens. Custom templates are stored on this Mac.
- **Delete the Template…**, for your own templates.

### Relationship map and appearances by scene

These two views replace the page with a picture of the script's cast. The script stays open underneath; **Back to the Screenplay** returns to it.

Flimmer reads the cast from the text itself, at no cost: characters from the character cues (and library characters named in the action), places from the scene headings, and library props named in the action. A cue or a place is matched to the library by the entry's **Name in the Screenplay** first, then by its name, and is shown with the library's name and the cue under it ([Library](08-library.md#name-in-the-screenplay)).

**Relationship Map** draws characters, and optionally places (**Locations**) and props (**Prop**), as a graph. A thicker line means more shared scenes. **At least N shared scenes** hides weak links. Drag nodes to arrange them; **Rearrange** lays the graph out again. Click a node to open its library entry in the side panel and see its scenes; click a scene number to jump there.

**Relationship Types…** lets an AI model name each relationship (friend, rival, family, mentor and so on). This sends the whole script and is one paid call, with confirmation. Links found only by the AI are dashed. **Hide Relationship Types** hides the labels. When the answer is lost on the way (the connection broke, or Flimmer was closed), click **Relationship Types…** again for the same script: the server has kept the answer and gives it back without a second call. A changed script is a new question, and a new call.

**Appearances by Scene** is a grid of characters, places or props against scene numbers. For characters, a number is the count of lines in that scene and a dot means mentioned without a line. Totals for scenes and lines are at the end of each row. Click a scene number to jump to it.

![The relationship map of Blood on the Linen with Otávio "O Cobra" Valente selected: his node carries his name in the screenplay, COBRA, and the detail on the right shows Name in the Screenplay COBRA, his scenes and the characters he shares them with](../screens/screenplay-relationship-map.webp)

### Continuity

**Continuity…** in the **Screenplay Tools** menu opens a sheet with two tabs:

- **Issues**: **Run Check…** lets an AI model go through all scenes with their characters, costumes, locations and props and list continuity problems. This is one paid call, with confirmation. Each problem has a severity (error, warning, info) and a type (costume, prop, location, timeline, other). Mark it **Resolve** or **Ignore**, or **Reopen**. Filter by all, open, resolved or ignored.
- **Scene Links**: for every scene, which characters, locations and props appear, added with **Add**. For each link you can note the state, costume, make-up, set dressing, quantity and notes. **Show All of the Character’s Scenes** shows every scene a character is in. This tab is free.

## What is kept on this Mac

Besides the script text itself ([Saving and undo](#saving-and-undo)), what you write in a project window and have not sent, and what the screenplay tools have made, is kept on this Mac for you, per workspace and project: the chat, the Copilot, the AI writer, the rewrite, comments, replies and a new pin, the Dramaturg's analyses with its what-if and genre fields, and the rewrite's suggestion and conversation. It is saved once you stop typing and when the project closes. A draft is removed once it has been sent and has arrived. Nothing with a key or a password is kept.

Only you see it: another account on the same Mac, or another workspace, never does.

**Signing out** (with a server) asks first when anything is kept, one question at a time:

1. **There are unsaved drafts in N projects.** **Keep** (the default, and Esc) keeps them for the next time you sign in; **Delete** removes them, paid analyses too.
2. **Changes in N projects have not been saved on the server.** This one covers canvas changes and script text together. **Keep** keeps them and sends them when you sign in again; **Discard** throws them away.

## Exporting

**Script › Export** has **Fountain…**, **Final Draft (FDX)…** and **PDF…**. Each opens a save dialog with the script's name.

- **Fountain** is plain text with a title line. Headings, cues and transitions are in capitals, and bold, italic and underline are written as `**bold**`, `*italic*` and `_underline_`.
- **Final Draft (FDX)** opens in Final Draft and other screenwriting apps, with a title page and the text styles kept.
- **PDF** is US Letter, Courier 12 pt, black on white whatever the app's appearance, with a title page and page numbers from page 2. It has no scene numbers and no (MORE)/(CONT'D) markers.

## Reading without edit rights

If your role in the project is viewer, the status shows **Read Only**. You can read the script, follow co-writers, compare versions, open the relationship map and appearances grid, and export. You cannot type, format, comment, save or restore versions, or run the tools.
