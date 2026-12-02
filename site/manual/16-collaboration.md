# Collaboration

A Flimmer project is shared by its members. Everyone works in the same canvas, script and plan at once and sees the others' changes as they happen. This chapter is about the parts that concern people: live editing, roles, presence, team chat, notifications and comments, and what an agent's or a sibling app's work looks like to the others.

**Collaboration needs a server.** Everyone connects to the same Flimmer server ([Running your own server](15-running-the-server.md)). When Flimmer works on one Mac (**Work on This Mac**, Work on This Mac; see [Working on this Mac](22-working-on-this-mac.md)), there is nobody else in the project: presence is not shown, and the team chat says **Team chat is for people who work in the same project on a Flimmer server.**. Members and invitations say that they need a server too. Comments and notifications still work, for your own notes.

## Live editing

- **Canvas**: other people's cursors appear as colored arrows with their names, and what they have selected gets a dashed outline in their color. Changes are shared within a moment; the green **Live** dot by the zoom control shows that you are connected.
- **Screenplay**: co-writers' carets and selections appear in their colors, and their avatars in the editor's top bar ([Screenplay](11-screenplay.md)).
- **Shots, scenes and comments** update live in every mode.

Undo only takes back your own changes.

## Roles and read-only access

What you may do in a project depends on your role in it: **Viewer**, **Editor** or **Owner**. The server checks the role on every request and on the live canvas and screenplay connections, so the limits hold whatever app or agent sends the change. The roles are described in [Workspace and account](17-workspace-and-account.md).

As a viewer you can:

- read everything in the project: the canvas, storyboard and shots, the script, the library and the production plan;
- follow the others' changes live, and show up in presence;
- write in the team chat;
- comment on the canvas and on shots, edit and delete your own comments, and resolve comments. In the script only editors comment.

You cannot change the canvas, generate, upload or run an AI tool. Flimmer hides the prompt bar and grays out these commands. If the server refuses a change anyway, Flimmer says **You have read-only access to this project.**

If the owner changes your role while you have the project open, the server applies it to your live connections within moments; close and open the project again for Flimmer's menus to match your new role.

### When you lose access

If you are removed from a project, or the project is put in the trash, while you have it open, **the window closes at once**. A notice, **The Project Was Closed**, says why, for example **You no longer have access to the project “…”. … removed you from it.**, or that it was put in the trash and by whom, and what you can do: **The project’s owner can add you again.**.

**Nothing unsaved is lost.** Under **This was not saved in time and is not on the server:** the notice lists what had not reached the server: canvas changes, uploads on their way, screenplay text. Canvas changes and screenplay text are kept on this Mac, and the notice offers **Export the Changes…** and **Export the Screenplay…** to save them as files. When nothing was waiting it says **Nothing unsaved was on the canvas and no upload was in progress.**. For a project in the trash that you may restore, it also offers **Restore**. The project list then offers what is kept with **Save as New Project** ([Projects](03-projects.md)).

## Presence

Presence shows who in the workspace is online. It is only there with a server, and only in an open project's window: the avatars sit in the project window's toolbar, never in the project browser.

| Symbol on the avatar | Means |
|---|---|
| a filled green dot | **Active** |
| a half-filled green ring | **Idle** |
| an outlined ring | **Not online** |

Hover over an avatar to see where that person is working. Click the avatars to open **Online in the Workspace**: everyone online, with where they are and their status, and **Go There**, which opens the project that person is in. When nobody else is online it says **Nobody else is online right now.**.

![The project window's toolbar with the avatars of Sam Berg and Maja Lind, and the list Online in the Workspace open under them: both online, both in Blood on the Linen; the team chat is open in the side panel](../screens/presence.webp)

Flimmer reports your own presence every 30 seconds while you have a project open. With no project open, you are not shown as working anywhere.

## Team chat

**Chat** in the side panel (⌥⌘T) is the project's team chat, **Team Chat**. The tab shows the number of unread messages, and so does the project in the project browser.

![The team chat in the side panel: lines from Sam Berg and Maja Lind, one of Sam's mentioning @Maja Lind, and an alert from Sam marked with a warning sign, with the alert toggle and the message field at the bottom](../screens/team-chat.webp)

- Type in **Message (@ to mention someone)** and press Return or click **Send**. Type `@` to pick a project member with ↑, ↓ and Return; that person gets a notification.
- **What you write is not lost.** The message stays in the field until the server has it, and a second Return sends nothing. If it is not sent, it stays with **Not sent: … Your text is kept.**. A draft stays when you switch tabs in the side panel and when you close the project: drafts are kept on this Mac ([Screenplay](11-screenplay.md#what-is-kept-on-this-mac)).
- Messages that mention you are marked **Mentions you**.
- **Show Older Messages** loads earlier history.
- **Alerts.** The warning-triangle button left of the field, **Send as an alert to everyone**, turns the message into an alert; while it is on, the field says **Alert everyone…**. An alert appears at the top of the window for everyone in the project, who dismiss it with **OK**, and it is marked **Alert** in the chat. Use it for things that cannot wait.

## Notifications

The bell in the toolbar collects notifications, such as @-mentions in chat and comments. It shows a badge when something is unread.

- Click the bell to open **Notifications**. Click a notification to mark it read and open its project.
- **Mark All as Read**.
- **✕** (**Delete the notification**, Delete the notification) removes one. Right-click also has **Mark as Read**.

New notifications arrive live.

## Comments

Flimmer has three kinds of comments:

| Where | How | Chapter |
|---|---|---|
| **On the canvas** | Right-click and **Comment Here**; pins on images or on the scene | [The canvas](04-canvas.md) |
| **On a shot** | **Comments** in the shot inspector | [Storyboard and shots](09-storyboard-and-shots.md) |
| **In the script** | **Comments** in the screenplay, on a selected passage | [Screenplay](11-screenplay.md) |

All three have threads with replies and can be resolved. Canvas comments can mention people with `@`, which sends them a notification. A comment or reply stays in its field until the server has it.

## Agents and sibling apps in a shared project

An AI agent on your Mac ([Agents](19-agents.md)) and the sibling apps Glimmer and Jämmer ([Working with Glimmer and Jämmer](14-glimmer-and-jammer.md)) work **in your session**: through your Flimmer, signed in as you. To the other members, what they change is a change you made. It appears live on their canvas, in their screenplay and in the saved project like any of your edits, under your name, and the server checks your role for it. An agent can never do more in a project than you can.

**In your own window**, every change a sibling or an agent asks for is shown at the top of the project window: what was done, for example **A sticky note was added to the canvas.**, with **Requested by Jämmer**, **Requested by Glimmer** or **Requested by an agent** under it. Several changes are gathered in one notice, **3 changes requested by Jämmer**, with the latest listed and the rest counted (**and 2 more**, and 2 more). The notice stays until you close it with its ✕; nothing is blocked meanwhile. Reading is never shown.

Undo steps keep the requester's name: in **Edit › Undo** a sibling's change is **Requested by Jämmer** and so on, and ⌘Z takes it back like your own. Your collaborators see no such notice: for them it is simply your change.

Team chat and presence have no agent operations: an agent cannot chat or show up as someone of its own.
