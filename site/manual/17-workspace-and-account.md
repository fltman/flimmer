# Workspace and account

Your **account** is you on one Flimmer server: your name, picture, email and password. A **workspace** (**Workspace**) is a team on that server: its projects, members, API keys and default models. Every account has a workspace of its own and can be a member of others.

When Flimmer works on this Mac, without a server, there is no account: you have a profile (a name and a picture) and one workspace named after you ([Working on this Mac](22-working-on-this-mac.md)). Everything in this chapter about members, roles and invitations needs a server ([Running your own server](15-running-the-server.md)).

## Your account

Your profile and password are in the app settings, **Flimmer › Settings… › Account** (Settings › Account; it is called **Profile**, Profile, on this Mac). There you change your profile picture and name, change your password and sign out. See [App settings](18-app-settings.md#account).

In server mode, the account menu in the project browser's toolbar also has **Sign Out**. There is no **Sign Out** when Flimmer works on this Mac: there is nothing to sign out of.

Signing out asks first when something would otherwise be left behind:

- an open project whose canvas changes the server did not take asks **The changes could not be saved** before you are signed out;
- drafts and tool results kept on this Mac for you give **There are unsaved drafts in … projects.** with **Keep** (the default and Esc) and **Delete**;
- canvas changes and screenplay text that the server has not stored yet give one question for both: **Changes in … projects have not been saved on the server.** with **Keep** (the default and Esc: they are sent when you sign in again and open the project) and **Discard**.

See [Screenplay](11-screenplay.md) and [The canvas](04-canvas.md) for what is kept on this Mac.

Flimmer has no billing page of its own. Your AI costs are billed by the providers whose keys are used. Flimmer's own estimates are in **Project Costs** and in the workspace analytics below; [AI services, keys and costs](07-ai-services-keys-and-costs.md) says what is paid.

## Roles

Everyone has a role in each workspace and in each project they belong to. Inside a project, your project role decides what you may do; the workspace's own settings follow your workspace role. The server enforces the roles on every request and on the live canvas and screenplay connections.

| Role | What it may do |
|---|---|
| Project **Viewer** | Read everything in the project. Comment, edit and delete your own comments, resolve comments, use the team chat and show presence. No canvas edits, generation, uploads or **Analyze…**. The live canvas and screenplay connections are read-only. |
| Project **Editor** | Everything a viewer may, plus edit, generate, upload, run AI analyses and change the project's frame rate and resolution. |
| Project **Owner** | Everything an editor may, plus add and remove project members ([Projects](03-projects.md)). |
| Workspace **Editor** | Create projects in the workspace. |
| Workspace **Admin** or **Owner** | Change the workspace settings: name and default models, API keys, enabled models, custom models and workspace members. |

Generation and 3D worlds can also be asked for without a project, as a workspace-level request to the server's API that names only the workspace. A workspace **Editor** may make one even when they are only a **Viewer** in a given project, but not on that project: a request that names the project follows the project role. In Flimmer itself generation always runs on a project's canvas, so there the project role applies.

Anyone in the workspace can open and read its settings. When the server refuses something because of your role, Flimmer says so:

- **You have read-only access to this project.**
- **Only an admin or owner of the workspace can do this.**
- **Only the project’s owner can do this.**

If you are removed from a project while it is open, its window closes at once and says why, and nothing you had not saved is lost ([Collaboration](16-collaboration.md)). A change of role reaches the open live connections within about 15 seconds; if a window still behaves as before, close the project and open it again.

## Workspace settings

Open them with **Flimmer › Workspace Settings…**, from the account menu in the project browser, or, in a window that shows the project list, with **Tools › Project › Workspace Settings…** in the toolbar (the toolbar's **Tools** button; the menu bar has it under **Flimmer**). Only the workspace's owner and admins can change them; everyone else can read them and sees **Only owners and admins can change the settings.**

![Workspace Settings on the API Keys tab: the rows for OpenRouter, fal.ai and OpenAI, each with what the workspace's key covers, No key in the workspace, an empty Paste a key field and Save Key](../screens/workspace-settings-api-keys.webp)

The sheet has the tabs **General**, **API Keys**, **Models**, **Members** and **Custom Models**.

**What you have not saved stays when you switch tabs.** A tab with something unsaved is marked **•**. **Done** and Esc ask **Save the changes to “…”?** and name the unsaved parts, for example **Not saved: General and API Keys.** **Save** (the default) saves them in turn and stays on the part that failed, **Discard** throws them away, and **Cancel** keeps the sheet open. A pasted key is kept only in memory until it is saved, and goes with **Discard** and with the sheet.

### General

- **Name**: the workspace's name.
- **Default Models**: the model each feature uses unless you choose another.
  - **Image** and **Video**: the prompt bar's starting models.
  - **Chat and Copilot**, **Screenplay and Moodboards**, **Image Analysis** and **Continuity Check**. Each list offers **Server Default**, the models enabled under **Models**, and **Custom Model ID…**, where you type an id such as `provider/model`. The continuity check uses the chat model if none is chosen.
  - **Lip Sync**: the model lip sync uses, one of `fal-ai/sync-lipsync`, `fal-ai/sync-lipsync/v2` and `fal-ai/latentsync`, or **None Selected**. The server runs only these, so there is no custom id here; a model stored earlier that the server cannot run is shown as **Cannot Be Run (…)**. The line under it says that lip sync has not been tried with a real call.
  - A default that Flimmer does not recognize is shown as **Unknown model (…)**; choose another.
- **Upload to fal.ai**, against a server that has the setting: **The lip sync’s files at fal** chooses how the server uploads a shot's video and sound to fal's storage for lip sync. **Private (default)**: only your fal account can read the files; if fal's model cannot read private files, the job fails and says so, and nothing is uploaded publicly instead. **Public with an expiry time**: whoever has a file's address can fetch it until it is removed. Either way Flimmer asks fal to remove the files after an hour.
- **Sound to a Cloud Service**, against a server that asks for it: whether the Copilot may send part of a clip's sound to a cloud model when you ask it to listen ([Copilot and assistants](06-copilot-and-assistants.md)).
  - **Copilot may send sound to a cloud service** is off until an owner or admin turns it on. The text under it says where the sound goes, what is sent and who pays.
  - **Status** shows **Not allowed**, or **Allowed by** with who allowed it and when.
  - Turning it off withdraws it: from then on no sound is sent. The switch acts at once, without **Save Changes**.
- **Automatic Image Analysis**, against a server that offers it: **Use Our Key for Automatic Image Analysis**, off by default. When whoever runs the server has turned on automatic image descriptions, they run on the server's own OpenRouter key. With this switch on, they run on the workspace's own OpenRouter key instead: every image uploaded or generated in the workspace is then sent to OpenRouter (Gemini 2.5 Flash) on your key and costs money, at a price that is not known per image. A line under the switch says whose key the analysis runs on now, for example **Images are now analyzed on the server’s key.** Only the owner and admins can change it, and it acts at once.
- **Share Links**, for the owner and admins, against a server: how many client links the workspace's projects still have from earlier, and **Revoke All Links…**, which takes back every one of them at once. Flimmer asks first and says how many go; they stop working for everybody who has them, and that cannot be undone. Flimmer no longer makes client links; this is for links made before.
- A note at the bottom says that your own ElevenLabs price is kept on this Mac, under **Flimmer › Settings… › Costs** ([App settings](18-app-settings.md#costs)).

The name and the models are saved with **Save Changes**; **Revert Changes** throws them away.

### API Keys

One row per provider a workspace's key can be used for. Each row says what the key covers, and the text under the rows says how they are used: **The keys are stored on the server and are used for everyone in the workspace, each only at its own service. Without a key of the workspace’s own, the server’s own key is used if there is one. Text, the Copilot and the screenplay tools use the key of the service the workspace’s model is at.**

So a workspace's key for a text service is used for text: the Copilot, the AI writer, the dramaturg, the screenplay tools and, for OpenRouter, image analysis, whenever the workspace's model for that feature is at that service. The full table of the providers, what each key is used for and what is paid is in [AI services, keys and costs](07-ai-services-keys-and-costs.md).

There is no **ElevenLabs** row on a server: ElevenLabs is offered only when Flimmer works on this Mac, with your own key, because ElevenLabs' terms make a key personal and a workspace's key would be shared by all its members. A key the workspace stored for it earlier is left on the server, unused and not shown. Under **fal.ai**, **Google (Gemini)**, **Berget**, **Grunden** and **Hedra** the row has the provider's terms note, with links to the provider's own terms ([AI services, keys and costs](07-ai-services-keys-and-costs.md)).

Under a service that has never answered a real call from Flimmer, the row says **Built from the documentation, not tried with a real call.**, or names the uses that have not been.

Paste a key and click **Save Key**, or **Replace** to swap an existing one. **Remove Key** asks **Remove the workspace’s key for …?** and then takes it away; the server's own key for that provider, if it has one, is used instead. A saved key is never shown: the workspace's owner and admins see its first and last four characters (**Saved (…)**), everybody else only that there is one.

**How the server keeps the keys.** A server that has an encryption key (`SETTINGS_ENCRYPTION_KEY`, see [Running your own server](15-running-the-server.md)) stores the workspace's keys encrypted. Without one, the owner and admins see at the top of the tab **The keys are stored unencrypted in the server's database**, with what the person who runs the server has to do. If the server's encryption key has been changed, a stored key cannot be read: its row says **The server can't read the stored key**, and what needs it is refused rather than run on another key. Enter the key again, or have the server's encryption key put right.

**When Flimmer works on this Mac**, this tab has the rows for your own keys instead, the same ten as under **Flimmer › Settings… › Way of Working**, kept in the macOS keychain on this Mac ([App settings](18-app-settings.md#way-of-working)).

### Models

The models your keys give access to, read from the providers.

- Choose **Image**, **Video** or **Text**, search with **Search models**, and filter by **Provider**.
- Each model shows its provider, id and price, for example **… per image** or **… per million tokens**.
- The switch enables or disables a model. Only enabled models appear in the prompt bar's model menu and in the default model lists. Changes are saved at once, one call at a time: quick clicks show at once, and the server gets the last state last. If the server refuses, the switch goes back and the reason is shown above the list.
- With no key for any provider the list says **No models** and **Add an API key to see the provider’s models.**

### Members

The workspace's members, with an online dot, name and role: **Admin**, **Editor** or **Viewer**. The owner is marked **Owner**. The header says how many are online (**… online just nu.**), and **Search members** finds a member by name or email. Owners and admins can change roles and see each member's email; everybody else sees names, and their own email.

When Flimmer works on this Mac, the tab says **Members, roles and invitations by email are there when Flimmer is connected to a server.**

To add someone who already has an account on the server, type their email under **Add an Existing Account**, choose a **Role** and click **Add**. While it is on its way the button is dimmed with a spinner, so a second click adds nobody twice; the same holds for **Save Key**, **Remove Key**, a member's role and **Add Model**. Members cannot be removed from a workspace in Flimmer.

#### Invite links

Someone without an account, also on a server that takes no new accounts from the app, can join with an **invite link**. Owners and admins make one under **Invite Links** with **Invite…**: choose the role, **Editor** or **Viewer** (an invite never makes anyone an admin or owner), and if you want, turn on **Only for a Specific Email Address** and type the address. Click **Create Link**.

The link (`flimmer://invite?server=…&token=…`) is shown **once**, with **Copy**: send it to the person you invite. Flimmer cannot show it again, and the server keeps only a fingerprint of it. Closing without copying asks **Close without copying the link?**. A link works once and expires after 7 days. The open links are listed under **Invite Links**, with who made each and when it expires (**Created by …, expires …**); **Revoke** makes one stop working at once. The workspace's activity says who made, used and revoked a link, and when.

The person opens the link from the mail or the message, or pastes it on the sign-in card under **Have an Invite Link?**. Flimmer then shows **Invitation to Flimmer** with the server, the workspace, the role and who invited them, and says **Nothing has been done yet. You choose whether to join.** A server they have not used before is pointed out: **You're connecting to a server you haven't used before: … Don't use a password you use anywhere else.** They then click **Create Account and Join** or **Sign In and Join**, or cancel. Signed in to that server already, they click **Join …**. Flimmer takes invite links only to servers with `https`.

Only the released Flimmer opens `flimmer://` links. A test build (Debug) opens only `flimmer-debug://` links, and its guest copy only `flimmer-guest://`; each says so, and does nothing, when it is handed a link of another kind. The link **Invite…** makes is a `flimmer://` link, unless a test build makes it for a test server on this Mac (`http://127.0.0.1`): then it has the test build's own scheme.

A link that no longer works says why: it was revoked or never existed, it has expired, or it has been used. Ask for a new one. An agent can neither make nor use an invite link ([Agents](19-agents.md)).

### Custom Models

**Custom Image Models (OpenAI-Compatible)**: add your own image models from any service with an OpenAI-compatible API, with a name, **Model ID**, **Base URL** (for example `https://api.example.com/v1`) and **API Key**. Click **Add Model**. Custom models appear in the prompt bar's model menu. Only the owner and admins can add or delete them. Deleting one (**Delete the model?**, Delete the model?) removes it and its key for everyone in the workspace. A viewer sees a custom model's name but not its address. Its key is kept like the provider keys: encrypted on a server that has an encryption key, and in the macOS keychain when Flimmer works on this Mac.

The base URL must be an address on the internet. A Flimmer server refuses an address on its own machine or a private network (`localhost`, `10.x`, `192.168.x` and the like) unless whoever runs the server has allowed it (`CUSTOM_MODEL_ALLOW_PRIVATE=true`). When Flimmer works on this Mac, a model server on your own Mac or network is allowed.

## Workspace analytics

**Workspace Analytics…**, in the menu bar's **Tools** menu or the account menu in the project browser, opens **Analytics**: the workspace's activity. Amounts are in US dollars. An editor or viewer sees the figures and the activity of the projects they are a member of (and what they made outside any project); the owner and admins see the whole workspace. Costs per person show an editor their own; the owner and admins see everyone's.

![The top of the Analytics sheet for the workspace: the tiles Generations, Last 7 Days, Known Cost and Assets](../screens/workspace-analytics.webp)

- Tiles: **Generations**, **Last 7 Days**, **Known Cost** and **Assets**. **Known Cost** adds up the generations whose price is known; when some had no known price, it says so after the amount, for example **+ 3 with no known price**.
- **Credits and Cost**, when the server provides it: **Allocated**, **Used** and **Left**, and a chart of the last seven days.
- **By Model**: the ten most used models, by **Count** or **Cost**.
- **By Person**: each member's generations and cost, per model. Not shown to a viewer of the workspace.
- **at most** in front of an amount: it holds a cost that is Flimmer's upper limit, not what was charged. A picture priced per megapixel whose cost fal didn't state is logged at a million pixels per megapixel, rounded up, so its real cost may be lower; every total that includes it says **at most** too. **Projektets kostnader** and a picture's prompt information mark such costs the same way.
- **Activity**: the activity log, filtered by **Event**: **Created**, **Changed**, **Deleted**, **Uploaded** or **Generated**. **Show More** loads more.

## All workspace assets

**All Assets in the Workspace…**, in the same places, opens **Assets**: every image, video and reference in the workspace, across projects.

- Search by file name, prompt or description; filter by type (images, video, references) and by project.
- Select an asset to see its type, project, date, creator, size, model, prompt and description.
- **Move to Project** moves it to another project where you can edit. **Open the Project** opens the project it belongs to.
- **Move to the Trash**, in the right-click menu or under the preview, removes the asset from Flimmer. It needs edit rights in the workspace. An asset still in use cannot be moved there: Flimmer says what uses it, for example **Used by: 2 nodes on the canvas, 1 take**. Remove those uses first.
- **Trash**, the button next to the filters, shows the assets in the trash with when they were moved there. **Restore** brings one back, so that it shows everywhere again; it does not put it back where it was used.

The list updates by itself when someone else in the workspace moves an asset to the trash or restores one. Assets in the trash stay on the server until whoever runs it empties the trash ([Running your own server](15-running-the-server.md)). On a server older than the app there is no trash, and Flimmer says so.

Stories, scenes and shots have a trash of their own in each project ([Storyboard and shots](09-storyboard-and-shots.md)).

Browsing, moving and the trash are free.

## What uploads cost

Uploading costs nothing by default. A server can describe every new image with an AI vision model, so that it can be found by its content, but only if whoever runs it has turned this on with `AUTO_ANALYZE_UPLOADS=true` ([Running your own server](15-running-the-server.md)). It is off by default. When it is on, each description is a small call billed to the server's own OpenRouter key (or the workspace's, with **Use Our Key for Automatic Image Analysis**), and **Flimmer › Settings… › Server** says so.

On such a server each new image is one description: an image you upload or generate. Adding fifty pictures at once means fifty descriptions. A new version of a picture is not described again: saves that come back from **Edit in Glimmer** or **Edit in Photoshop**, and edits you fetch in with **Fetch In**, cost nothing. Neither does anything an AI agent adds through the agent API, unless its request allowed paid actions.

**Analyze…** in an image's prompt information describes one image when you ask for it. It needs edit rights, and it is a text request ([AI services, keys and costs](07-ai-services-keys-and-costs.md)). Profile pictures and audio files are never analyzed.
