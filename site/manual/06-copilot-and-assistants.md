# Copilot and assistants

Flimmer has three AI assistants you talk to in your own words: the **Copilot** in the side panel, which reads the whole project, and the **AI Writer** and the **Dramaturg**'s conversation beside the screenplay ([Screenplay](11-screenplay.md)). They use a text model at one of the AI services, with your key: every message is a paid text request ([AI services, keys and costs](07-ai-services-keys-and-costs.md)). Nothing in the project changes until you click.

## The Copilot

**Copilot** in the side panel (⌃J, or **View › Copilot**) reads the project: the screenplay, characters, scenes, shots and the production plan.

- Ask in **Ask Copilot…** and send. Your question stays in the field until the answer has come (**Thinking…**, Thinking…); then the question and the answer are added together. If it fails, the text stays, with the reason, and what you typed meanwhile is never overwritten.
- The draft stays when you switch tabs in the side panel and when you close the project: it is kept on this Mac.
- **Nothing is sent twice.** Each question goes with an id of its own, kept with the draft, so sending the same question again after a failure, or after Flimmer was restarted, never runs it twice on the server. If the answer was lost on the way back, Flimmer reads the conversation again and shows the question and its answer; nothing is sent, or paid for, a second time.
- **An answer still on its way.** If the server is still answering an earlier send of the same question, the question stays with a spinner and **The answer is on its way from the last attempt.**; Flimmer reads the conversation again after 2, 4, 8, 16 and 30 seconds. After a minute without the answer the line says **The answer didn’t arrive. Send again?** with **Send Again**. If the server still holds the question, the panel warns first: **The server is still waiting for the last answer. Sending again makes a new request, which may cost money.**
- The conversation is read newest first: the latest 100 turns, and **Show Older** at the top, or scrolling up to it, reads the ones before.
- **Clear History…** in the panel's **More Options** menu deletes the project's Copilot conversation, after **Clear the Copilot History?**. It cannot be undone.

**What it costs.** The first message to the service where the workspace's chat model is shows the notice **Send to …?** with what is sent; after **Send**, messages go without a question. When the price is unknown, the first message also needs the tick **The price is unknown – I want to continue anyway** for that service, and the line **The price is not known in advance. The provider charges the real price for every request.** stays under the field ([AI services, keys and costs](07-ai-services-keys-and-costs.md#how-flimmer-asks-before-it-spends)).

### Suggestions

The answer can end with suggested actions as buttons, such as **Create Scene …**, **Create Shot: …**, **New Sticky Note: …**, **Switch View to …**, **Extract Palette**, **Open …** for a tool, or **Search Assets**. **Nothing changes until you click a suggestion.**

Suggestions to generate a picture or a video (**Generate Image: …**, **Generate Video: …**, **Use Prompt: …**) only put the prompt in the prompt bar. You send it yourself, and the bar asks about the price as always ([Generating with the prompt bar](05-generating.md)).

### Working with Jämmer and Glimmer

When Jämmer runs, the Copilot can ask it to process a sound clip on the timeline, for example to raise the volume and add an echo. When Glimmer runs, it can ask Glimmer to make a cover for the episode and put it on the canvas. Such calls are listed on a **card** under the answer, with a note of what will happen, and they run only when you click **Run in Jämmer**, **Run in Glimmer** or **Run in …**.

After the run, each step on the card shows what happened to it, and the card's title sums it up:

| Status | Meaning |
|---|---|
| **Done** | Every step was done |
| **Partly Done** | Some steps were done, others not |
| **Not Run** | Nothing ran |
| **Canceled** | You stopped it |
| **Failed** | The step failed; the reason is on its row |
| **Skipped** | The step was skipped, with the reason on its row (for example the cover's waveform when Jämmer could not open the episode's sound) |
| **Error in the plan** | The Copilot's plan for the step could not be run as written |
| **Undone in …** | The step was done and then undone, in the app named |

When a sibling app is not running and it matters where you are, the panel says **Jämmer is not running.** or **Glimmer is not running.** with **Open Jämmer** or **Open Glimmer** (Start …), which opens it; nothing is started without that click. A sibling's paid operation asks first, every time, like any other paid action.

[Working with Glimmer and Jämmer](14-glimmer-and-jammer.md) describes what comes back: a clip processed in Jämmer returns as a new take of the clip, with the original muted, and a cover from Glimmer lands on the canvas beside the story's scenes. ⌘Z undoes either.

## Figures, claims and proposals in the assistants' answers

This holds for the Copilot, the AI writer and the Dramaturg's conversation.

**The assistant does not make figures up.** With every message Flimmer sends what it has measured itself: the film's, the scenes' and the shots' lengths and starts as the timeline lays them out, the number of stories, scenes, shots and takes, the number of missing files, the frame rate, and the open screenplay's pages and words. From those it works out a closed set before it reads the answer:

- every length and start in seconds, in minutes, in frames at the project's frame rate, as timecode (`hh:mm:ss:ff`) and as a clock time (`1:02`);
- minutes of screen time from the screenplay's pages, at one page a minute.

Then every figure in the answer is checked, also figures written as words (*tre scener*, *a dozen shots*). A figure stands when it is in your question, in what Flimmer sent or worked out (rounded as a person would read it: 12.4 seconds may be said as 12), or in a tool's result in a sentence about that tool. A sentence with any other figure is taken out, and under the answer Flimmer says **Flimmer held back a sentence with a figure it couldn't verify.** Prices, how long something takes, sizes on disk and anything about a service are never worked out: they stand only when you or a tool's result gave them. Dialogue, a poem or a rewritten scene that the assistant writes for you in a code block is not read for figures. The numbers of a numbered list, and *scene 3* when the project has at least three scenes, are fine.

**A sentence that says something was done must be true.** The Copilot's suggestions run only when you click them, so a sentence such as *I have added the scene* above a button is taken out (**Flimmer held back a sentence that said something was done that wasn’t.**). When the AI writer's changes were refused, held as proposals or failed, and nothing it planned was done, its summary is not shown at all: **Flimmer isn’t showing the answer’s summary: nothing that was planned was done.**, followed by what did not happen.

**A change you did not ask for is a proposal.** Every change the assistant makes or suggests carries your own words that ask for it, copied from your message (*skriv om scen 3*). Flimmer checks that those words are in your message and that they ask for a change. When they are not, for example when you only asked what the AI writer thought of the ending, nothing is changed: the change is shown as **Proposal – you didn’t ask for this change** with **Do It** and **Leave It**. **Do It** makes the change then and there, with no new message and nothing to pay; **Leave It** leaves everything as it was. The same goes for a sibling card the Copilot made without being asked.

The rule tells a question from a request, and your words from invented ones; it cannot tell whether the model meant your words sincerely. The figures check is a membership check, not a judgement: a true figure that Flimmer did not measure is held back too.

## Listening to a clip

You can ask the Copilot what is heard in a sound clip on the timeline: what is said, the mood, the music. To answer, the Copilot has to send sound away, and it does that only when the workspace has allowed it and you say yes each time.

- **What is sent:** a part of the clip's sound, the seconds the question concerns, as a small sound file. Not the whole project, and no picture.
- **Where it goes:** to **OpenRouter**, and through it to **Google**'s model `google/gemini-3.1-pro-preview`, which answers in text.
- **Who pays:** against a server, the call runs on the server's OpenRouter key, so whoever runs the server pays. When Flimmer works on this Mac, it runs on your own OpenRouter key.

**The first time** the Copilot wants to listen in a workspace, it does not. Its answer says that it has not listened yet, and under it Flimmer asks **May Copilot send sound to a cloud service?**, with the destination, what is sent and who pays. **Nothing has been sent at that point.**

- **Allow for This Workspace** allows it for everyone in the workspace from now on. Flimmer stores who allowed it and when. Send your question again, and the Copilot listens.
- **Not Now** sends nothing. The Copilot asks again the next time it wants to listen.

Only the workspace's owner and admins can allow it; everyone else sees the same explanation without the buttons.

**Every time** the Copilot wants to listen, Flimmer then asks you first, **Listen to “…”?**: which clip, how many seconds of its sound and which part, where it goes, who pays, and the price, which is unknown for now (OpenRouter bills the sound by tokens it counts from it). The button is **Send the Sound**; as for any unknown price, it needs the tick **The price is unknown – I want to continue anyway** once for OpenRouter. **Cancel** sends nothing: the Copilot goes on without listening and says in its answer that you declined. When it wants to listen to several parts in one answer, you are asked about each.

To see whether it is allowed, or to withdraw it, open **Workspace Settings… › General › Sound to a Cloud Service** (see [Workspace and account](17-workspace-and-account.md)). After you withdraw it, no sound is sent.

If there is no OpenRouter key, the Copilot says that the key is missing and where to add it, and does not ask about sound. An agent working through Flimmer's [agent interface](19-agents.md) cannot allow this for you and cannot make the Copilot listen.

## The AI writer and the Dramaturg

The screenplay has its own assistants, which open beside the open screenplay under **Tools › Screenplay**: the **AI Writer**, which can change the screenplay and lists what each answer changed, the **Dramaturg** with its analyses and conversation, and **Rewrite**. The rules above hold for them too. [Screenplay](11-screenplay.md) describes them.
