# App settings

Flimmer has two kinds of settings:

- **App settings** belong to this Mac and, with a server, to your own account. They open with **Flimmer › Settings…** (Settings…, ⌘,) and are described in this chapter.
- **Workspace settings** are stored with the workspace (on the server, when you use one) and apply to everyone in it: its name, API keys, default models and members. They open with **Flimmer › Workspace Settings…** and are described in [Workspace and account](17-workspace-and-account.md).

The app settings window has the tabs **General**, **Account**, **Way of Working**, **Server**, **Costs**, **AI** and **Agents**. When Flimmer works on this Mac without a server, **Account** is called **Profile** and there is no **Server** tab.

**Nothing typed here is lost without a question.** A key pasted under **Way of Working** and a name typed under **Account** stay when you switch tabs. Closing the window with one of them not saved (⌘W, the red button or Esc) asks **Save the changes to the settings?** and names what is not saved, for example **Not saved: the name and the keys.** **Save** (the default) saves them as the tabs' own buttons do and closes the window once everything is saved; **Discard** throws them away; **Cancel** (and Esc) keeps the window open. Quitting Flimmer asks the same question first. A pasted key is kept only in memory until it is saved, and is then stored in Flimmer's keychain and nowhere else.

## General

**Updates** has **Check for updates automatically**. Flimmer looks for new versions on flimmer.brattoo.com and asks before anything is installed. **Flimmer › Check for Updates…** looks right away. If Flimmer is on an external disk, macOS asks during an update whether “Flimmer” may access files on a removable volume, and **Don’t Allow** stops the update; keep Flimmer in **Applications** on the startup disk to avoid that. In a build made before the first public release, or one you build yourself without an update key, both are dimmed and say why.

## Appearance

Flimmer is always dark: every window, sheet, panel, menu and alert, the canvas and this Settings window, whatever appearance you have chosen in macOS. There is no setting for it. The screenplay page is a dark page with light text; a screenplay's PDF is still black on white.

Flimmer's accent is the orange of its icon, #FFA630. Orange text, links, symbols and outlines use it, and so do the labels of buttons and menus, the switches, checkboxes, sliders and progress bars. Buttons filled with white text on them, such as the button that Return presses, and the selected segment of a segmented control use a deeper orange, #AE5C00, that white text reads well on. Flimmer keeps its orange when you have chosen another accent color in macOS: only what macOS draws itself follows your choice, which is the focus ring, the text selection, menus and alerts, and the selected tab in the toolbar of this Settings window.

## Account

When Flimmer works on this Mac, the tab is called **Profile** and has only the picture and the name: **Flimmer works on this Mac: there is no account and no password.**

While you are signed in to a server, the tab shows your profile:

- **Profile Picture**: **Choose Picture…** uploads a new picture: PNG, JPEG, WebP or GIF, up to 5 MB. It is only stored as your picture; it is not analyzed and costs nothing.
- **Name**: edit your display name and click **Save**. A name typed and not saved stays when you switch tabs. This is the name your team sees in chat, comments and presence.
- **Email**: shown for reference. It cannot be changed here.
- **Change Password…**: enter your current password under **Current**, the new one under **New** and again under **Repeat**, then click **Change Password**. A password has at least 8 characters.
- **Sign Out…**: asks **Sign out of Flimmer?** and then signs you out. Open projects close: canvas changes not saved yet are saved first, and a project whose changes the server does not take asks **The changes could not be saved** first. If drafts or tool results are kept on this Mac for you, Flimmer asks **There are unsaved drafts in … projects.** with **Keep** (the default) and **Delete**. If canvas changes or screenplay text that the server has not stored yet are kept on this Mac, it asks **Changes in … projects have not been saved on the server.** with **Keep** (the default and Esc: they are sent after you sign in again) and **Discard**. Work already saved on the server is not affected. Signing out also removes the downloaded offline copy from this Mac ([Troubleshooting](21-troubleshooting.md)).

While you are signed out, the tab says **Not signed in**: sign in from Flimmer's main window.

## Way of Working

**Way of Working** chooses how Flimmer runs ([Working on this Mac](22-working-on-this-mac.md)):

- **Work on This Mac**: no account and no server. Your projects are saved on this Mac.
- **Connect to a Server**: your own Flimmer server, for working together with others ([Running your own server](15-running-the-server.md)).

Changing it asks first (**Work on this Mac?** or **Connect to a server?**) and closes the open projects after saving their canvas changes; a project whose changes cannot be saved asks **The changes could not be saved** first, and **Cancel** stops the switch. Nothing is moved or deleted: the projects on this Mac stay here, the server keeps its projects, and each side is there again when you switch back. After the switch the workspaces and the project list are read again from the new side; until they are there, the list shows that it is loading, never the old side's projects. A project from the server's list is not opened on this Mac: the list says **The project is on the server, not on this Mac.** with **Switch Back to the Server**. A project you open while the switch to this Mac is still starting waits until Flimmer is ready here, and says **Switching to this Mac…** if that takes more than a moment.

Switching away from **Work on This Mac** while paid work is still running there (a radio play, an image …) asks once more: **Switch While Paid Jobs Are Running?**, with **Cancel** (the default and Esc) and **Switch Anyway**. The work would be stopped ([Working on this Mac](22-working-on-this-mac.md#how-it-works)).

With **Work on This Mac**, the tab also has the section **On This Mac**:

- **The projects and the backups**: the folder that holds them, with its path and **Show Folder** to open it in Finder.
- **Latest backup**: when the latest backup was made, with **Back Up Now** to make one at once.
- **The backups take**: the room the backups really take on the disk, with **Show Folder** to open the `Backups` folder, and a line that says how the latest backup stored its media: **The latest backup cloned the media files**, or **kopierade mediefilerna** (copied them), when the Mac would not share the storage. See [Backups](22-working-on-this-mac.md#backups).
- Missing media files, only when there are any: for example **3 media files are missing. 2 can be restored from the backup.**, the files' names, and **Restore Missing Files**, which copies them back from the backups without deleting or overwriting anything ([If media files are missing](22-working-on-this-mac.md#if-media-files-are-missing)).
- **AI Keys**: your own keys, one row per provider, ten in all: **OpenRouter**, **fal.ai**, **OpenAI**, **ElevenLabs**, **Anthropic**, **xAI**, **Google (Gemini)**, **Berget**, **Grunden** and **Hedra**. Each row has the provider's name, what in Flimmer uses its key, a field, **Save** and, when a key is stored, **Delete**. [AI services, keys and costs](07-ai-services-keys-and-costs.md) has the table of what each key is used for.

![Two views of Settings on the Way of Working tab, scrolled down to the AI Keys list: on the left fal.ai, OpenAI, ElevenLabs and the start of Anthropic, with the notes about what fal and ElevenLabs keep of your material, on the right Anthropic, xAI, Google (Gemini) and Berget; every row says what its key is used for and has an empty Paste the key field and a dimmed Save](../screens/settings-ai-keys.webp)

About the key rows:

- **Terms notes.** Under some rows Flimmer says what the provider does with what you send, with links to its own terms: **fal.ai** (results at a public address until they expire, which Flimmer asks to be one day; pictures you send kept in fal's request history, 90 days by default; lip sync's uploads kept private unless the workspace chose public), **ElevenLabs** (your rights follow your ElevenLabs plan; and that the key is your own and may not be shared, which is why ElevenLabs is only here and never against a server), **Google (Gemini)** (for professional use and people of 18 or older, with limits in the EEA), **Berget** and **Grunden** (where their open models run), and **Hedra** (upload only pictures and sound of yourself; Hedra gets a license to what you make).
- **Untried services.** Under a service that has never answered a real call from Flimmer the row says **Built from the documentation, not tried with a real call.**, or names the uses that have not been.
- **Saving.** Paste a key and click **Save**, or press Return in the field. **Save** saves every field you have filled in, so you can paste several keys first. A typed key not yet saved shows **New key typed in, not saved**.
- **A stored key is never shown.** The row shows that there is one, with its last four characters, and VoiceOver reads **Key saved, ends in …**. A row without a key says **No key saved**.
- **Deleting.** **Delete** asks **Delete the … key from this Mac?** and then removes it from the keychain; this cannot be undone.
- **Where they are kept.** In the macOS keychain on this Mac, one entry per provider, never in a file, the database or the backups; each is sent only to its own provider. A saved key applies at once: Flimmer hands it to its helper while the helper runs, nothing is restarted, and a generation already running goes on with the key it started with.
- A feature whose key is missing says which, and its **Add the Key…** button opens this tab at that row.

## Server

Shown when Flimmer is connected to a server.

**Server Address**: the Flimmer server you sign in to. You can change it only while signed out; while signed in, the address is shown read-only, because each server has its own accounts (**Flimmer connects to your own server. Sign out to change servers; each server has its own sign-in.**). The default is `http://localhost:3001`. See [Running your own server](15-running-the-server.md).

When whoever runs the server has turned on automatic image descriptions, the tab also says so while you are signed in: **This server analyzes new images automatically: every image that is uploaded or generated is then sent to … and costs money.** Then the price per image (unknown, since OpenRouter bills that model per token), whose key pays (the server's, or the workspace's own when its owner or an admin has turned on **Use Our Key for Automatic Image Analysis**), that you are not asked for each image, that each new image is one analysis, and that versions coming back from other apps are not analyzed. When the server has no key of its own for the service, a warning says that no image is analyzed and nothing is charged, except in a workspace that uses its own key. A line above every project says the same in one sentence. The line is not there when the server has descriptions off, or is too old to say.

## Costs

Flimmer shows an estimated cost before every paid AI action. Most prices come from the server, which states a model's price when the provider's own price page or list says it ([AI services, keys and costs](07-ai-services-keys-and-costs.md)). One value can be set here, under **Cost Estimates**:

- **ElevenLabs, US$ per 1,000 characters**: used only when the server states no ElevenLabs price (an older server). The server's register has ElevenLabs' own price, and that is the one used. Empty (**No price**, no price) by default; with neither, a voice-over or radio play has an unknown price, and Flimmer asks before it runs.

**Restore Defaults** empties the ElevenLabs price. It is only used for estimates in the app and is stored on this Mac. It does not change what a provider charges. Every price in Flimmer is shown in US dollars, the provider's own price, with no conversion.

## AI

What Flimmer has told you, and what you have accepted, about requests to the AI services, on this Mac (in both ways of working):

- **Notices for Text Requests**: one row per service that has shown the notice **Send to …?** before its first text request, with **Notice shown**, or **Notice shown, with pictures** when the notice said pictures go too, and **Show Again**. After **Show Again** the next text request to that service shows the notice again. Text requests are the Copilot, the AI writer, the rewrite conversation and the tools that only give text; pictures, video and voices ask every time ([AI services, keys and costs](07-ai-services-keys-and-costs.md)). With no row yet the list says **No notice has been shown yet.**
- **Unknown Price**: the services you have ticked **The price is unknown – I want to continue anyway** for, each with **Take Back**. After that, the next action with an unknown price from that service needs the tick again.

## Agents

- **Address for agents**: where the local agent API answers on this Mac, the address to give an agent ([Agents](19-agents.md)). If the API could not start, the row says **The agent API is not running right now.** Restart Flimmer.
- **Folders for Project Packages**: the folders where an agent may export and import project packages. **Add Folder…** approves one, **Remove** takes the approval away after a question; the folder and its files are not touched. Without a folder an agent cannot export or import a package at all (**No folder yet: an agent cannot export or import project packages.**), and an approval lasts until you remove it, also after Flimmer restarts. See [Project packages](19-agents.md#project-packages).

## Accessibility

Flimmer works with VoiceOver and other assistive apps:

- **Every control has a name.** Buttons, fields, toggles and menu items, including the icon-only ones in the toolbars, have a label that VoiceOver reads, in the language Flimmer is in,, and a help text where the label alone isn't enough.
- **The canvas can be read.** The canvas draws its items itself, so Flimmer describes each visible item to VoiceOver: its kind and its text or prompt, for example "Bild: …" (Image), "Film: …" for a video, "3D-modell: …" or "Lapp: …" (Note), and whether it is selected. Activating an item selects it, and an image has the action **Open** and a video **Open the Film**, which open it in the lightbox; a portal is a button that takes you into its sub-canvas, and a group's open and close and a sound's play button are buttons of their own. VoiceOver's show-menu command (VO-⇧-M) opens the item's right-click menu, and Return opens a selected image, video or 3D model in the lightbox.
- **Sliders say their value.** The timeline's zoom, the track and clip volumes, the fades and the trim sliders read their value in words, such as a percentage or a number of seconds. So do steppers such as the one in the relationship map, and a track's **M** and **S** say whether they are on.
- **The timeline can be read.** Each shot is read with its name and length, each audio clip with its name and whether it is selected, and the ruler with the playhead's position.
- **Contrast** holds in Flimmer's dark windows: text and labels in its orange, and white text on its filled buttons, read at 4.5:1 or more (see [Appearance](#appearance) above).

## Settings stored elsewhere

A few choices are remembered without a settings page:

- **Canvas view options**: whether the grid, snapping to the grid and the minimap are on ([The canvas](04-canvas.md)).
- **The side panel**: whether the inspector is open and which tab it shows, per window.
- **Screenplay view options**: page breaks, typewriter mode, the structure template and the settings of the relationship map ([Screenplay](11-screenplay.md)).
- **Timeline view options**: zoom, following the playhead, snapping, and muting video takes' sound.
- **The last image and video models** chosen in the prompt bar, your custom style presets and camera presets.

To reset all of these together with the app settings, see [Troubleshooting](21-troubleshooting.md).
