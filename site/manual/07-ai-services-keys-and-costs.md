# AI services, keys and costs

Flimmer has no AI of its own and no keys. Each AI feature calls one of ten AI services with a key that you add, and you pay that service directly. This chapter says which service does what, where the keys go, what costs money, and how Flimmer asks before it spends any.

## Where the keys go

**When Flimmer works on this Mac** (**Work on This Mac**, Work on This Mac), the keys are your own. Open **Flimmer › Settings… › Way of Working**. Under **AI Keys** there is a row for each of the ten providers, with what in Flimmer uses its key and, under it, the provider's terms where Flimmer has read them.

![Two views of Settings on the Way of Working tab, scrolled down to the AI Keys list: on the left fal.ai, OpenAI, ElevenLabs and the start of Anthropic, with the notes about what fal and ElevenLabs keep of your material, on the right Anthropic, xAI, Google (Gemini) and Berget; every row says what its key is used for and has an empty Paste the key field and a dimmed Save](../screens/settings-ai-keys.webp)

- Paste a key into its row and click **Save**, or press Return in the field. **Save** saves every field you have filled in, so you can paste several keys first.
- **A saved key is never shown again.** The row says **Key saved, ends in …** with its last four characters. To replace a key, paste the new one and save. **Delete** asks first, **Delete the … key from this Mac?**, and cannot be undone.
- **Where they are kept:** in the **macOS keychain** on this Mac, one item per provider (`local-ai-key.<provider>`), and one per custom model you add. They are never written to a file or into the database, they are not in the backups, and a key is sent to nobody but its own provider.
- **A saved key applies at once.** Flimmer hands it to its helper while the helper runs; nothing is restarted. A generation that is already running goes on with the key it started with.
- The same rows are under **API Keys** in the workspace settings.

**When Flimmer is connected to a server**, the keys belong to the workspace and are kept on the server. They are under **Workspace Settings → API Keys**; only the workspace's owner and admins can change them ([Workspace and account](17-workspace-and-account.md)).

![Workspace Settings on the API Keys tab: the rows for OpenRouter, fal.ai and OpenAI, each with what the workspace's key covers, No key in the workspace, an empty Paste a key field and Save Key](../screens/workspace-settings-api-keys.webp)

- Paste a key and click **Save Key**, or **Replace** to swap an existing one. **Remove Key** asks first, **Remove the workspace’s key for …?**; the server's own key for that provider, if it has one, is then used.
- A saved key is never shown: the workspace's owner and admins see **Saved (…)** with a masked form, everybody else only that there is one.
- **With no key of the workspace's own**, the server uses the key in its own configuration for that service, if it has one ([Running your own server](15-running-the-server.md)).
- **ElevenLabs has no row on a server.** ElevenLabs' terms make an API key personal, and on a server a workspace's key is shared by all its members, so ElevenLabs is offered only on this Mac, with your own key.
- **How the server keeps the keys.** A server with an encryption key (`SETTINGS_ENCRYPTION_KEY`) stores the workspace's keys encrypted. Without one, the owner and admins see a warning at the top of the tab, **The keys are stored unencrypted in the server's database**, with what whoever runs the server must do. If the encryption key has been changed, a stored key cannot be read: its row says **The server can't read the stored key**, and what needs that key is refused instead of running on another key. Enter the key again, or have the server's encryption key put right.

**Which key to start with.** You need only the keys for what you use. One **OpenRouter** key is the place to start: it covers text, the Copilot, the screenplay tools, image analysis and image models such as Gemini. Add **fal.ai** for video, lip sync and upscaling, and **ElevenLabs** for voices on this Mac.

## The ten providers

| Provider | What uses its key | On this Mac | On a server |
|---|---|---|---|
| OpenRouter | Text: the Copilot, the AI writer, the Dramaturg, the screenplay tools, image analysis and the suggested scene order; image models such as Gemini | Yes | Yes, the workspace's key for pictures, and for text when the workspace's text model is at OpenRouter |
| fal.ai | Image and video models, lip sync, upscaling and the canvas's quick actions | Yes | Yes |
| OpenAI | Pictures (GPT Image), and text when the text model is OpenAI's | Yes | Yes |
| ElevenLabs | Voices: the voice list, voice-over and radio plays | Yes | No |
| Anthropic | Text, when the text model is Anthropic's | Yes | Yes |
| xAI | Text, when the text model is xAI's | Yes | Yes |
| Google (Gemini) | Pictures (Nano Banana), video with sound (Gemini Omni) and text when the text model is Google's | Yes | Yes |
| Berget | Text, when the text model is Berget's | Yes | Yes |
| Grunden | Text, when the text model is Grunden's | Yes | Yes |
| Hedra | Talking portraits: a shot's still image and the sound under it become a film of the person speaking | Yes | Yes |

**Text runs on the key of the service where the workspace's text model is.** The models are chosen in **Workspace Settings › General**: one for chat and the Copilot, one for the screenplay and moodboards, one for image analysis and one for the continuity check. A model of OpenRouter's, or a plain model id, runs on OpenRouter; one of Anthropic's on Anthropic, and so on. A service without a model chosen for it is not used for text. Against a server, a workspace's key is used for its own service only and never sent anywhere else.

The Copilot's listening to a clip always goes through OpenRouter ([Copilot and assistants](06-copilot-and-assistants.md#listening-to-a-clip)). A model in **Ollama** on this Mac is built too, but is shown nowhere until a model has passed Flimmer's own evaluation of answers in Swedish and of tool calls; none has yet.

## The AI services

Every service that is built is shown where its key is entered, by its name. One that has never answered a real call from Flimmer says so under its key: **Built from the documentation, not tried with a real call.** When only some of its uses are untried, the line names them.

| Service | Used for | Price | Tried with a real call | Terms shown at the key |
|---|---|---|---|---|
| **OpenRouter** | Image models (Gemini 2.5 Flash Image, asked for through chat completions with image output as OpenRouter documents it); text: the Copilot, the AI writer, the Dramaturg, the screenplay tools and image analysis | Unknown in the server's register: OpenRouter bills these models by tokens. Text estimates use OpenRouter's own model list, with the day it was read | Images: yes (2026-11-13). Text: yes (the Copilot, 2026-11-13) | No (not read) |
| **fal.ai** | Image and video models, upscaling, lip sync, quick actions. Reference images only with the models that take them (FLUX Dev, FLUX Kontext, Nano Banana), start images only with the image-to-video models | Known, from fal's model pages (read 19 November 2026): FLUX Dev, Schnell and Pro 1.1, Qwen and SD 3.5 per started megapixel (shown as at most: fal does not define a megapixel), Kontext, Seedream and Nano Banana per image, Kling 2 Master and 2.5 Turbo for 5 seconds and then per second, Kling v1 per second, Veo 3 per second with the sound off or on, Wan 2.5 per second at its resolution, which follows the size you choose (Flimmer chooses the smallest step that is at least as large as the shorter side, which fal doesn't state, and the price's help says so), Ovi per video, Sync Lipsync and Sync Lipsync 2 per minute, LatentSync up to 40 seconds and then per second. Upscaling (ESRGAN) is unknown: it is billed per second of compute | Video: yes (2026-03-26). Images, upscaling, lip sync: **no** | Yes: what fal keeps of your material, with links to fal's terms and privacy policy |
| **OpenAI** | Image models GPT Image 2.6 Flare and Sunburst, with reference images; text, when the workspace's model is OpenAI's | Unknown: OpenAI's price page bills GPT Image and its text models by tokens and has no price per image | **No** | No (OpenAI's terms could not be read) |
| **ElevenLabs** | The voice list, voice-over and radio plays, your own cloned voices included, in Eleven Multilingual v2 or Eleven v4. Only on this Mac | Eleven Multilingual v2: known, from ElevenLabs' API page (read 19 November 2026): $0.08 per 1,000 characters for Text to Speech, the route Flimmer sends it through, in US dollars and not credits, the same under every plan. Eleven v4: **unknown**, because Flimmer sends it through ElevenLabs' Text to Dialogue, which has no listed price | **No** | Yes: your rights follow your ElevenLabs plan; the key is your own and may not be shared; link to ElevenLabs' terms |
| **Anthropic** | Text, when the workspace's model is Anthropic's (Claude, through Anthropic's own Messages API) | Unknown | **No** | No (not read) |
| **xAI** | Text, when the workspace's model is xAI's (Grok) | Unknown | **No** | No (not read) |
| **Google (Gemini)** | Image models Nano Banana 2.1 and Nano Banana 2 Lite, with reference images; video with sound from Gemini Omni Flash, from text or a start image, 16:9 or 9:16, 3 to 15 seconds; text, when the workspace's model is one of Google's Gemini API | Unknown: Google bills images and Gemini Omni by tokens (its price per second of film is "approximately") | **No** | Yes: for professional or business use and for people who are 18 or older; Google's model refuses requests about recognizable people; restrictions in the European Economic Area; link to the Gemini API's terms |
| **Berget** | Text, when the workspace's model is Berget's (open models run in Stockholm) | Unknown | **No** | Yes: Berget says it never stores the content of prompts or answers; link to Berget's terms |
| **Grunden** | Text, when the workspace's model is Grunden's (open models run in Sweden) | Unknown | **No** | Yes: Grunden says all processing happens in Sweden; link to Grunden's terms |
| **Hedra** | Talking portraits: a shot's still image and the sound under it become a film of the person speaking (Hedra Character 3). Hedra's own image model is not offered: the same models are at OpenAI and OpenRouter | Known, from Hedra's model page (read 19 November 2026): per second of film at the resolution Flimmer asks for, 720p (5¢ a second) | **No** | Yes: upload only images and sound of yourself, Hedra gets a license to what you make, and the upload expires after an hour; links to Hedra's terms and acceptable use policy |

**What a model takes.** The prompt bar sends reference images only to a model that takes them, and at most as many as it takes. An image-to-video model cannot send without a selected image to start from, and a text-to-video model (Wan 2.5) gets no start image. The length stepper goes through the lengths the model takes (5 or 10 seconds for Kling and Wan, 4, 6 or 8 for Veo 3, 3 to 15 for Gemini Omni).

Replicate, OpenAI's Sora and OpenAI's image models GPT Image 1 and DALL·E 3 (shut down by OpenAI) are no longer offered. A key you stored for Replicate stays where it was and is not used.

### What fal keeps of your material

Under the fal.ai row, where you enter the key, Flimmer says what happens to your material at fal, with links to fal's terms and privacy policy. This is what Flimmer does and what fal's own documentation says; Flimmer cannot see into fal.

- **What you generate** (a picture, a video, an upscaled picture) is kept by fal at an address anyone with the address can download from. With every request Flimmer asks fal to remove the result after **one day**, and it fetches the result to your own storage as soon as the job is done. Flimmer never shows or stores fal's address.
- **Pictures you send along** (a reference picture, a picture to make video from, a picture to upscale) go inside the request. fal keeps requests in its request history, 90 days by default.
- **Lip sync** uploads the shot's video and the sound to fal's storage. Against a server, the workspace chooses how, under **Workspace Settings › General › Upload to fal.ai**, **The lip sync’s files at fal**: **Private (default)** (Private: only your fal account can read the files; if fal's model cannot read private files, the job fails and says so, and nothing is uploaded publicly instead) or **Public with an expiry time** (: whoever has a file's address can fetch it until it is removed). Either way Flimmer asks fal to remove the files after an hour and removes them itself when the job is done. The lip sync question says, every time, where the files go and what becomes of them.

A server older than 2026-11-16 gives fal's results and uploads no expiry time: Flimmer then says so, and lip sync is turned off against it.

## What is paid, and what is free

**Paid, on your key (or the workspace's or the server's):** every picture and video from the prompt bar, the canvas's quick actions, upscaling, lip sync, talking portraits, voices (voice-over and radio plays), every message to the Copilot, the AI writer and the rewrite conversation, the screenplay tools that call a model (**Rewrite**, the Dramaturg's analyses, the story clock, relationship types, breakdown, the continuity check), **Suggest Scene Order (AI)…** on a shoot day, image analysis (**Analyze…** in the prompt information and the moodboard), **AI Shot Suggestions…**, the analyses in the chain of title, a sibling app's paid operation, and the Copilot's listening to a clip.

**Free:** everything else. Rendering a film, the exports, the project package, **Create 3D World** (which the server or this Mac builds itself), ComfyUI (your own installation) and a model on a local model server.

## How Flimmer asks before it spends

- **Nothing paid ever starts on its own.** Every paid call is started by a click or a key press of yours.
- **Pictures, video, voices, lip sync, talking portraits, upscaling, quick actions, a sibling's paid operation and the Copilot's listening ask first, every time.** The question says what will run and what is sent where, and shows the estimated price, such as **Estimated price: about $0.42**. You confirm with a button that repeats it, such as **Generate (costs about $0.42)** or **Run (costs about …)**, or close it with **Cancel**. Return presses the price button, and Esc is **Cancel**. Nothing is sent before you confirm. The price on the prompt bar's send button is not a confirmation: pressing send opens the question.

![The question before an image generation: Generate with Nano Banana?, that the prompt goes to the provider, the estimated price of about $0.04, how it was worked out from the provider's price per image, and Cancel and Generate (costs about $0.04)](../screens/paid-confirmation.webp)

- **Text requests do not ask every time.** A text request is one whose answer is only text: a message to the Copilot, the AI writer or the rewrite conversation, **Rewrite**, **Suggest Scene Order (AI)…**, and the analyses (also those that send a picture and get text back). The first text request to a service shows **Send to …?**, for example **Send to OpenRouter?**: what is sent (what you type, the conversation so far and what the tool reads in the project, such as the screenplay), that the service charges for every request, and that pictures, video and voices always ask. When pictures go along, it says so and which. **Send** sends and is remembered for that service; **Cancel** sends nothing, and what you typed stays. A notice you answered while only text went is shown again the first time pictures go. Return presses neither button here. A model on a local model server (Ollama) gets no notice.
- **When the price is unknown**, the question says **The price is unknown. The provider charges the actual price, and Flimmer cannot say what it will be.** The button reads, for example, **Run (the price is unknown)**, and stays gray until you tick **The price is unknown – I want to continue anyway**. You tick it **once for each service** (fal.ai, OpenAI, OpenRouter, ElevenLabs, Glimmer, Jämmer, or the Flimmer server's own work): from then on the question still comes every time and still says that the price is unknown, but the button works without the tick. For a text request the tick also means the question no longer comes; the line **The price is not known in advance. The provider charges the real price for every request.** is shown beside the send button and in the tool's pane instead.
- **Where the price comes from.** When the server states its source, the question says so under the price: the calculation (**Calculation: ….**, Calculation), the provider's own rule word for word, and the page with the day it was read. A price without source or date counts as unknown. A model billed per megapixel is priced as an upper limit, **at most …**, because fal does not define a megapixel. No price is a guess.
- **When a key is missing**, no question comes: Flimmer says **This needs a key from …** and where to add it. Nothing is sent.
- **Settings › AI** lists the services you have been told about, each with **Show Again**, and under **Unknown Price** the services you have accepted an unknown price for, each with **Take Back**.

An AI agent using Flimmer's local API never sees a question. It has to mark the request with `"allowPaid": true`, and with `"allowUnknownPrice": true` for an unknown price, or Flimmer refuses it ([Agents](19-agents.md)).

**Prices in US dollars.** Prices come from the server's model catalog and are shown as the provider's own price, in US dollars, with no conversion. The number is written the way your region writes it: **$0.42** on an American Mac, **$0,42** on a Swedish one. **cost unknown** means the server knows no price for the model: nothing is shown in its place. Your own ElevenLabs price is set under **Flimmer › Settings… › Costs**. The price shown is an estimate, and the provider bills the real price.

## Project costs

**Tools › Production › Project Costs…** shows what the project's generations have cost, from the server's generation log:

- **Total Cost**, **Generations**, **Average per Generation** (average) and the failed ones;
- per day and per model, as cost or count; a generation the log has no date for is in the total and per model but not per day;
- every amount is in US dollars; **Prices…** edits your own ElevenLabs price.

Only picture, video, lip sync and quick action generations are counted. The server does not log text model calls or ElevenLabs voices, so they are not included. Check your providers' own dashboards for the full bill. The workspace's analytics show its **Known Cost**, with the generations of unknown price counted beside it ([Workspace and account](17-workspace-and-account.md)).
