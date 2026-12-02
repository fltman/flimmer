# Generating with the prompt bar

The **prompt bar** at the bottom of the canvas generates pictures and video with AI. You describe what you want, pick a model, and the result lands on the canvas. Every generation is a paid call to an AI service, on your own key: Flimmer shows the estimated price on the send button and asks before anything is sent ([AI services, keys and costs](07-ai-services-keys-and-costs.md)).

The prompt bar is shown only when you can edit the project.

![The prompt bar with a prompt written and the model menu open under fal.ai: FLUX Kontext Pro and Seedream V4 with their price per picture, and Nano Banana chosen](../screens/prompt-bar-models.webp)

## Writing a prompt

Click the bar, or press **⌘L** (**View › Write a Prompt**), and type. The bar expands while you work in it; its placeholder says **What do you want to make? Type @ for characters and locations**. While it is slim, its summary (such as **Picture · Nano Banana**) is the model menu: click it to choose another model without opening the bar. VoiceOver reads it as **Image Model** or **Video Model** with the chosen model.

- **Return** or **⌘Return** sends. **⇧Return** starts a new line.
- Type `@` to mention a character, location or prop from the library ([@-mentions](#mentions)).

## The controls

From left to right:

- **Picture / Video**: what to generate.
- **The model menu**: the models grouped by provider, each with its estimated price per picture or clip, or **free**. A provider whose key is missing is marked **– API key missing** (API key missing). Flimmer remembers the last model you used; otherwise it starts with the workspace's default model.
- **Format**: the aspect ratio, with the size. The choices depend on the model. The default is 16:9.
- **Count**, for pictures: **1 image** to **4 images** per generation.
- **Style Preset**, for pictures: **No Style Preset**, a built-in style preset (Cinematic, Pastel Symmetry, Technicolor 1950s, Film Noir, Anime, Photorealistic, Watercolor, Neon Cyberpunk) or one of your custom style presets. A style preset is a few style words added after the prompt; it is not the project's style reference.
- **Style Reference: …**, shown when the project has an active style reference from look-dev ([below](#style-references)). Click it to leave the style reference out of one generation.
- **Clip Length**, for video: the clip's length in seconds, in the steps the model takes. For a model whose length cannot be chosen it says **The model sets the length**.
- **With Audio**, for a video model that can make its clip with or without sound (Veo 3): on by default. The price on the send button follows the choice.
- **More Options**: negative prompt, your custom style presets and the camera bag for pictures, motion for video ([below](#more-options)).
- **The price** and the **send button**, **Generate**. The button's help repeats the price. When the button is gray, its help says why: **Choose a model first.**, **Choose a format first.**, **Write a prompt first.** (Choose a model, a format, write a prompt first) or a missing key.

![The prompt bar's Style Preset menu: No Style Preset chosen, the built-in presets Cinematic, Pastel Symmetry, Technicolor 1950s, Film Noir, Anime, Photorealistic, Watercolor and Neon Cyberpunk, and Custom Style Presets…](../screens/prompt-bar-style.webp)

### More Options

Nothing in this popover generates anything.

- **Negative Prompt**: what the picture should avoid, such as "blurry, text". It goes with every picture until you empty the field. A model that does not take a negative prompt says so here.
- **Custom Style Presets**: save style words you use often under a name, for example "Dark fantasy" with "dark fantasy art, moody lighting", with **Save Style Preset**. Custom style presets are kept on this Mac.
- **Camera Bag**: turn on **Add the Camera to the Prompt** to add a camera description such as "shot on 35mm digital, 50 mm, f/2.8" at the end of the prompt. Choose the **Camera**, **Lens**, **Aperture** (f/1.2 to f/22) and **Focal Length** (14 to 200 mm). You can add your own camera and lens types, and save combinations with **Save as preset…**. The camera bag is off by default.
- **Motion**, for video: **Amount of Motion** from **Still** to **A Lot**. The server uses it only for models that support it.

Deleting one of your custom style presets, a camera preset, a camera type or a lens is a step: **⌘Z** puts it back in its place.

## References

- **Selected pictures**: in picture mode, every picture you have selected on the canvas is sent as a reference. A reference must be a picture stored in the project: the server reads its own file and sends the picture itself to the AI service, and it refuses a picture that only exists as an address on another site. The bar shows their thumbnails and **N selected images are used as reference**.
- **What a model takes.** References go only to a model that takes them, and at most as many as it takes; otherwise a line in the bar says so, and the selected pictures are not sent.
- **Start image**: in video mode, the first selected picture is the video's **Start image for the video**. A model that makes video from a picture cannot send without one; a model that makes video from text takes none, and the bar says so.
- **@-mentions**: mentioning a library entry also sends its reference pictures.

## @-mentions

Type `@` at the start of the prompt or after a space. A list of the library's characters, locations and props appears, including their states as "Name (State)".

- **↑** and **↓** move in the list, **Tab** or **Return** inserts, **Esc** closes it. You can also click.
- **The list closes when you have chosen.** The next Return sends the prompt; it never turns `@Anna` into `@Anna (Regnjacka)`. Keep typing (`(` or more of a name) and the list comes back. A double-click on an entry in the library adds `@name` at the end of the prompt in the same way.
- The name stays in the prompt, and the entry's reference pictures (or its state's) are sent with it.

## Sending and the price

Pressing **Generate**, or Return, opens the question **Generate with …?**, or **Generate the video with …?** for a video, with the price for exactly what you are about to send: the model, the format, the number of pictures, the length, the sound and the reference pictures. Nothing is sent until you press **Generera (costs about …)**. Esc is **Cancel**. The price on the send button is never a confirmation by itself.

When no key is there for the model's service, no question comes: the bar says what is missing ([When a key is missing](#when-a-key-is-missing)). [AI services, keys and costs](07-ai-services-keys-and-costs.md) explains the prices, the unknown price and how every other paid action asks.

## When a key is missing

**When Flimmer works on this Mac**, the keys are your own, so Flimmer knows which ones there are. In place of the send button the bar says, for example, **This needs a key from fal.ai. Choose another model, or add the key.**, or, when there is no model of that kind to choose, **Video needs a key from fal.ai eller OpenAI.** **Add the Key…** opens **Settings › Way of Working** at that provider's row. The model menus show only the models of the providers you have a key for.

**Against a server**, the notice is **Add an API key for … to generate, or choose another model.**, **Add an API key to generate.** with no key in the workspace at all, or **No models are available. Add an API key to generate.** when the server offers no models.

- **Add API Key…** opens the workspace settings on **API Keys**.
- **Try Anyway** sends anyway: the server may have keys of its own that the workspace settings do not show.

**Hide** hides the notice; the key button beside the send button shows it again. Custom models and ComfyUI are never blocked.

A model that its AI service no longer documents is left out of the lists until it has been tried with a real call. A shot made with such a model still opens and plays; **Generate from the Shot…** then says **The model … is not available yet** and keeps the model you have chosen.

## The queue and where results land

Running and waiting generations appear as chips above the prompt bar, and over the timeline's preview:

- a clock: **Queued**; a spinner or progress ring: running; a red mark: **Failed**. Hover for the error and the prompt.
- **✕** on a queued chip (**Remove from the Queue**, Remove from the Queue) removes it before anything is sent. **✕** on a failed chip closes the error.
- **A failed job gives back what you typed.** The bar is emptied when you send, so that the next prompt can be written while the first waits; if the job fails and the bar is still empty, what you typed is put back. A failed chip has **Put the Prompt Back**, which only fills the bar: nothing is sent until you send it, and the bar asks about the price as always.
- **⏹** on a running chip (**Cancel Generation**, Cancel Generation) cancels a picture, a film, an upscale, a lip sync or a talking portrait the server is already running. The server asks the AI service to stop where the service has a way, and otherwise stops waiting for it. A result the service still delivers is not fetched. The chip then says whether the job may have been charged: **Canceled. The service had already received it, so it may have been charged. A result it still delivers is not fetched.** or, only for a job fal took out of its queue before it started, **Canceled before the service started. Nothing was charged.**
- **A stop while the request is on its way counts.** A chip still being sent to the server has **⏹** too: it says canceled at once, and Flimmer sends the stop as soon as the server has the job.
- **A quick action can be stopped too.** **⏹** on its chip stops the steps that have not started, ends the ones under way and drops what the service still delivers; the pictures of the steps done before the stop stay on the canvas. An older server cannot stop it, and the chip says so.
- **Pause the Queue**: waiting generations are not sent until you choose **Resume the Queue**.

Flimmer runs at most two pictures and one video at a time; the rest wait in the queue. Quick actions and upscales do not queue. If you quit Flimmer while something is generating, it picks the job up again when you come back within 15 minutes. A generation that gets no answer within 15 minutes fails with **Timed out: no answer from the server**.

Results are placed on the current canvas, around the middle of the view you had when you sent the prompt, and selected. Pictures are 300 points wide in a row; videos are 400 points wide. Each keeps its prompt, model, seed and references, which you see under **Prompt Information** in its right-click menu ([The canvas](04-canvas.md)). Every prompt is also saved to the workspace's prompt history.

### When something else fills the bar

The Copilot's suggestions, **Reuse** in the prompt history, a moodboard's prompts and **Generate from the Shot…** put a prompt in the bar, and the bar takes the focus. An empty bar is simply filled. **If you had typed something, it is not lost**: the line under the bar says what replaced it, for example **The prompt from the history replaced what you typed.**, with **Take Back**, which puts your text back. The line goes away when you edit the bar or send.

## Prompt history

**Prompts** in the side panel (⌥⌘P) shows the prompts generated in the workspace. The history is shared by everyone in the workspace.

- Search with **Search Prompts**, or turn on **Only Favorites**.
- **Reuse**, or a double-click, puts a prompt in the prompt bar. Right-click for **Copy the Prompt**.
- Mark favorites with the heart, and see the star rating.
- **Options**: sort by **Most Recent**, **Most Used** or **Highest Rated**, switch between **History** and **Templates**, and **Refresh**.
- **Templates**: prompt templates with placeholders in square brackets. **Use** puts the template in the prompt bar.

**Tools › AI and Rights › Manage Prompt History and Templates…** opens the larger view, **Prompt History**:

- filter by model and rating, sort, show favorites only;
- rate prompts with one to five stars;
- **Delete from the History…** deletes a prompt for everyone in the workspace, after **Delete the Prompt from the History?**;
- **Clear Non-Favorites…** deletes your own prompts that are not favorites.

Templates can be used but not created in Flimmer.

## Look-dev: moodboards, style references and palettes

**Tools › Moodboards, Style References and Palettes…** (⌥⌘L) collects the project's look. Three tabs:

### Moodboards

- **New Moodboard** makes a moodboard of up to four pictures selected on the canvas. **Add Selected** adds more.
- Write a **Description** and click **Save**.
- **Analyze…** has an AI model describe the pictures' light, colors and mood. A paid text request ([AI services, keys and costs](07-ai-services-keys-and-costs.md)).
- **Style Reference** turns the moodboard into a style reference (below).
- **From Screenplay…** lets the screenplay model read a script (up to 30,000 characters) and suggest a tone and four picture prompts. A paid text request. The prompts appear under **Image Prompts from the Screenplay**, each with **To the Prompt Field**; you generate the pictures yourself.

### Style References

A style reference is a piece of text that is added to every picture prompt while it is active. At most one is active per project.

- Turn on **Active** to use a style reference. The prompt bar then shows **Style Reference: …**, which you can switch off for a single generation.
- Edit its **Prompt Fragment** and click **Save**.

### Palettes

- **Custom Palette**: name it, pick up to ten colors, **Save**.
- **From an Image**: **Extract from Selected Image**, or paste a picture's address and click **Extract**.
- **Suggestions by Mood**: type a mood such as "noir, warm, dreamy" and click **Suggest**.
- **Saved Palettes**: click a color to copy its hex code.
