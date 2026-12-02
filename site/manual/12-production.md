# Production

The **Production** mode, ⌘6, plans the shoot: which scenes are shot on which day, who is on the crew, and the call sheet for each day. The **Tools › Production** and **Tools › AI and Rights** menus (Tools › Production, Tools › AI and Rights) add location scouting, time tracking, change tracking and a record of rights.

The mode has three tabs: **Schedule**, **Crew** and **Call Sheets**. Flimmer remembers the tab per window.

## Schema: shoot days

![The Schedule tab under Shooting Days: two shoot days, each with its date, call and wrap times, place, notes and scenes, and Add Scene](../screens/production-schedule.webp)

**New Day** adds the next shoot day, with call time 07:00. Each day is a card with:

- **Day N** and the date;
- a status: **Planned**, **Confirmed**, **Done** or **Canceled**;
- **Date**: click to pick a date;
- **Call** and **Wrap** times;
- **Location**: the address;
- **Notes**: weather, parking, things to remember;
- the scenes shot that day, with INT/EXT and time of day.

**Scheduling scenes:**

- **Add Scene** lists the scenes that are **Not Scheduled**, and lets you **Move Here from Another Day**.
- Drag a scene from one day card to another to move it, like a strip board. A scene is never on two days at once.
- **Move to Day** on a scene does the same from a menu; the minus button takes the scene off the day.

The **…** menu on a day, **More Actions**, has:

- **Suggest Scene Order (AI)…**: a language model suggests an order for the day's scenes, with reasons. It needs at least two scenes on the day. It is a paid text request: the first time for a service Flimmer shows what is sent and where, and since the model's price is not known in advance you tick **The price is unknown – I want to continue anyway** once for that service ([AI services, keys and costs](07-ai-services-keys-and-costs.md)). The suggestion is shown in a sheet, **Suggested Order**. It is not saved and not applied: **The suggestion is not saved – the server cannot reorder a day’s scenes.** Reorder the scenes yourself if you agree.
- **Delete Day…**: Flimmer asks **Delete day 3?**. The day's scheduled scenes and call sheet are deleted too.

### Day out of days

**Day Out of Days** shows which days each character works, as a grid of characters against days with a total. The codes are the standard ones: **SW** start, **W** work, **WF** finish (last day) and **H** hold (waiting). Characters are linked to scenes through the screenplay's breakdown, so schedule scenes with characters in them to fill the grid; until then it says so.

## Crew

The crew list is grouped by department: **Production, Direction, Camera, Lighting, Sound, Art, Costume, Makeup, Props, Locations, VFX, Editing, Music, Stunts, Transport** and **Catering**. Each person shows their name, role, email, phone and daily rate. The total daily cost, **Daily cost: …**, is at the bottom, in the same currency.

**Add Person** asks for:

- **Name**, **Department** and **Role**, from a list of standard film roles;
- **Custom Title**, which replaces the role;
- **Email** and **Phone** under **Contact**;
- **Daily Rate**, your own figure, in your region's currency (kronor on a Swedish Mac, dollars on an American one) and never converted;
- **Notes**.

Use the pencil, or double-click, to edit; the bin, or **Remove…**, removes a person from the crew and from future call sheets.

## Call sheets

Choose a shoot day on the left. If it has no call sheet yet, **Create Call Sheet** creates one with the day's characters and the whole crew. A day without crew says **Add people to be able to create call sheets.**

![The Call Sheets tab: day 1 and day 2 on the left, Call Sheet – Day 1 marked Draft with Crew Call, the place, the general notes and Publish, and the table of the crew with call times and status Expected](../screens/production-call-sheet.webp)

- **Crew Call**, **Location** (taken from the day) and **General Notes**.
- One row per person: **Name**, **Call**, **On Set**, **Wrap**, **Status** (**Expected** Expected, **On Set** On set, **Done** Wrapped, **Canceled** Canceled) and **Note**.
- A badge shows **Draft** or **Published**. **Publish** makes the call sheet visible to the crew.

Creating call sheets is free.

## Location scouting

**Tools › Production › Location Scouting…** keeps scouting reports for the locations in the library. Add the locations to the library first ([Library](08-library.md)).

1. Choose a location under **Locations** and click **New Report**.
2. Fill in the report:
   - **Visit**: the **Visit Date**, the address, **Latitude** and **Longitude**, a **Overall Rating** (one to five stars) and an **Estimated Cost**;
   - **Photos**: select images on the canvas and click **Add 3 Selected Images**;
   - **Practical**: **Parking**, **Power**, **Sound**, **Light**, **Permit Required** and **About the Permit**;
   - **Assessment**: **Pros**, **Cons** and **Notes**.
3. Click **Save** (⌘S).

A report moves from a draft through **Submit** to **Approve** or **Reject**. Save your changes before changing the status: until then Flimmer says **Save the changes first**.

## Time tracking

**Tools › Production › Time Report…** shows each person's active time in the project, **Today** and in total, and the whole team's: **The whole team: … today · … in total**.

Flimmer counts time by itself while the project is open, Flimmer is in front and you have used the keyboard or mouse recently. There is nothing to start or stop. "I dag" follows the server's UTC day.

## Change propagation

**Tools › AI and Rights › Change Propagation…** asks what a change affects in the rest of the production.

1. Under **New Change**, choose **What Changed?** (: screenplay, scene, character, location, prop or shoot day) and **Which One?**.
2. **Describe the Change**, for example "Anna becomes left-handed and wears glasses".
3. Click **Analyze the Impact…**. A language model gets the project's characters, locations, props, scenes and shoot days and lists what is affected. This is one paid AI call, a text request ([AI services, keys and costs](07-ai-services-keys-and-costs.md)).

Each result lists the affected items. Filter by status, and mark each one **Dismiss** or **Mark as Handled**. This only tracks status; nothing in the project is changed for you.

## Chain of title

**Tools › AI and Rights › Chain of Title…** documents where the project's AI-generated material came from.

- **Summary**: how many generations there are, how many used a style reference, and the project's style references.
- One row per generation: date, model and provider, status, the style reference used (or **No Style Reference**, No Style Reference) and the prompt.
- **Export JSON…** saves the whole record as a JSON file you can keep with the production's paperwork. Free.
- **Scan for IP Risks…** has a language model review every prompt for intellectual-property risks. **This costs one AI call per generation** (**The scan costs one AI call per generation**). It is a text request: the first time for a service Flimmer shows what is sent and where ([AI services, keys and costs](07-ai-services-keys-and-costs.md)). Flagged prompts get a reason and a suggestion, and **Show Only Flagged** shows only them. The result is kept while the project is open, and is not saved on the server.
