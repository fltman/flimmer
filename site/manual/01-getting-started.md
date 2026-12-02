# Getting started

Flimmer is a native macOS app for making films with AI. One project holds everything from the first idea to the finished cut:

- an infinite **canvas** for images, video, notes, sketches and references;
- a **storyboard** and a **shot list**, with status, priority, assignee and deadline per shot;
- a **timeline** where shots, takes and sound become a film you can render;
- a **screenplay** editor in film format, with versions, comments and AI analysis;
- **production** planning: shoot days, crew and call sheets;
- AI generation of images, video and voices, with your own keys from the AI services.

Flimmer works on its own on your Mac: no account, no server and nothing else to install. A Flimmer server is an option for working together with other people in the same project at once ([Running your own server](15-running-the-server.md)).

## Requirements

- **A Mac with Apple silicon** (M1 or later).
- **macOS 27** or later.
- **A key from an AI service** for the AI features, if you want them. Everything else works without one. One OpenRouter key is a good start ([AI services, keys and costs](07-ai-services-keys-and-costs.md)).

## Language

Flimmer is in English, or in Swedish on a Mac where Swedish comes before English in the preferred languages (**System Settings › General › Language & Region**, where you can also choose a language for Flimmer alone). This manual names everything on screen in bold, as the English interface shows it: for example **Screenplay Tools**. The **Help** menu's search field finds any menu command by its name.

## Installing

1. Open the disk image and drag **Flimmer** to the **Applications** folder.
2. Open Flimmer from there. The first time, macOS asks whether you want to open an app downloaded from the internet: click **Open**.

Flimmer looks for new versions at flimmer.brattoo.com and asks before anything is installed. To look at once, choose **Flimmer › Check for Updates…**. Whether Flimmer looks by itself is set in the app settings ([App settings](18-app-settings.md)).

## The first start

The first time Flimmer starts, it shows **Welcome to Flimmer** and asks **How do you want to work?**:

![The first-start card: Welcome to Flimmer, How do you want to work?, with Work on This Mac selected and Connect to a Server below it, and the Continue button](../screens/first-start.webp)

- **Work on This Mac** is the default: no account and no server, and the projects are saved on this Mac.
- **Connect to a Server** is for working together with others, on a Flimmer server that you or your team run. It takes you to the sign-in card ([Signing in to a server](15-running-the-server.md#signing-in-to-a-server)).

Click **Continue**. **You can change this later in Settings.**: the choice is under **Flimmer › Settings… › Way of Working** (see [App settings](18-app-settings.md)).

With **Work on This Mac**, Flimmer then shows **Starting Flimmer** with **Opening the projects on this Mac…** for a moment, and opens the project browser in a workspace named after you. If it cannot start, the card says **Flimmer could not start** with the reason, and offers **Try Again**, **Show Folder** (the folder that holds your projects) and **Connect to a Server Instead**. [Working on this Mac](22-working-on-this-mac.md) explains what is in the folder and how backups are restored.

### For Your Agent

After the choice, and at every later start, Flimmer opens a small window in front of the main one, **For Your Agent**. Under **Welcome to Flimmer** it has a line of text to give an AI agent if you use one, with **Copy** beside it ([Agents](19-agents.md)). Click **Close**, or press Return or Esc. Tick **Don’t show at launch** first if you don't want it again; it is always under **Help › For Your Agent…**.

## Your first project in five steps

1. **Start Flimmer and choose Work on This Mac**, then **Continue**. (Already started? The project browser is in front.)
2. **Close the Till din agent window** with **Close**.
3. **Make a project from a template.** Click the arrow beside **New Project** at the top of the project list and choose **From Template…**, or click **From Template** on the start page. Pick a template, for example **Short Film (5 min)**, type a **Project Name** and click **Create Project**. The project opens on its canvas, with its scenes and shots ready ([Projects](03-projects.md#from-a-template)).

   ![The New Project from Template sheet with the template Music Video chosen on the left, its scenes listed on the right under Main Story, the Project Name field and Create Project](../screens/template-gallery.webp)

4. **Add a key from an AI service.** Open **Flimmer › Settings… › Way of Working** and, under **AI Keys**, paste the key into its provider's row and click **Save**. One **OpenRouter** key covers text, the Copilot, the screenplay tools, image analysis and image models such as Gemini; add **fal.ai** for video. The key is kept in the macOS keychain on this Mac and is sent only to its own provider ([AI services, keys and costs](07-ai-services-keys-and-costs.md)). (On a server, keys belong to the workspace instead: **Workspace Settings → API Keys**, Workspace Settings → API Keys.)

   ![Two views of Settings on the Way of Working tab, scrolled down to the AI Keys list: on the left fal.ai, OpenAI, ElevenLabs and the start of Anthropic, with the notes about what fal and ElevenLabs keep of your material, on the right Anthropic, xAI, Google (Gemini) and Berget; every row says what its key is used for and has an empty Paste the key field and a dimmed Save](../screens/settings-ai-keys.webp)

5. **Generate your first picture.** Press **⌘L** to put the cursor in the prompt bar at the bottom of the canvas, describe the picture, check the model and the price on the send button, and press Return. Flimmer asks first, **Generate with …?**, with the estimated price: click **Generera (costs about …)**. The picture lands on the canvas ([Generating with the prompt bar](05-generating.md)).

   ![The canvas of the demo project Blood on the Linen at 50 %: the tool palette on the left, the strip of scenes with their shots at the top, the minimap, the Setups frame full of stills and the top of the Inserts frame, and the prompt bar at the bottom](../screens/canvas-overview.webp)

## What needs a server

Almost everything works on this Mac alone, rendering included. What needs a Flimmer server is about other people:

| Feature | On this Mac | With a server |
|---|---|---|
| Projects, canvas, storyboard, shot list, screenplay, production | Yes | Yes |
| Timeline, rendering a film, exports to editing apps | Yes | Yes |
| AI features | Yes, with your own keys | Yes, with the workspace's or the server's keys |
| ElevenLabs voices | Yes, with your own key | No |
| Glimmer and Jämmer, the agent API | Yes | Yes |
| Several people in one project, presence and cursors | No | Yes |
| Team chat | No | Yes |
| Members, roles and invite links | No | Yes |
| ComfyUI | No | Yes |

[Working on this Mac](22-working-on-this-mac.md) has the details, and [Running your own server](15-running-the-server.md) shows how to try a server on your own Mac in a few minutes.

## Next

- Find your way around the window and the menus: [The window](02-the-window.md).
- Generate pictures and video: [Generating with the prompt bar](05-generating.md).
- Work together with others: [Running your own server](15-running-the-server.md) and [Collaboration](16-collaboration.md).
- Using VoiceOver? See [App settings](18-app-settings.md).
