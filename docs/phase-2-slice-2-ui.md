# Phase 2, slice 2: screens for people, invitations, and access

Status: **ready to build**. This file only covers screens. The data contract is "Database interface, slice 1" and "slice 2" in `phase-2-spec.md`. Do not change `DESIGN.md` ("Studio Whiteboard") or the existing board, list, and note behaviour, except where this file says so.

## Words

| Word on screen | Meaning |
|---|---|
| Owner | `kanban.owner_id` |
| Can edit / Can view | `access` = `edit` / `view` |
| Switch names | As in the spec: "Change other people's cards", "Delete cards", "Move cards into and out of Done", "Change boards", "Change types and tags", "Invite people" |
| Own card | `cards.created_by` is me (slice 4 adds assignment) |
| Open invitation | See the spec. On screen: "open invitation" |

Every switch has the same one-line description wherever it shows:

| Switch | Description under the label |
|---|---|
| Change other people's cards | Edit, move, and tag cards that someone else made. |
| Delete cards | Delete cards. Only their own when the switch above is off. |
| Move cards into and out of Done | Also make a new card in a Done column. |
| Change boards | Add, rename, move, and delete boards (the columns). |
| Change types and tags | Edit the lists of types and tags. |
| Invite people | Invite with a level and switches no higher than their own. |

## Roles that this file uses

The screen works out one value, **my access**, from data that the contract gives:

- `owner` when `kanban.owner_id` is my id.
- Otherwise my current `kanban_members` row (`removed_at` is null): `view`, or `edit` with its six switches.
- No row and not owner: the Kanban does not load (`SB001` or no row). Show "Kanban not found".

Load my row with the Kanban detail query, so that one refetch updates the Kanban and my access together.

---

## S2U-1 People on a Kanban

### Where

- The board header gets a **People** button at the right end of the header row, after the title. It shows up to 3 magnets (the existing magnet: initials, colour from the id) of the owner and members, then `+n`. Its label: "People". Accessible name: "People, 4 on this kanban".
- For a member, the header also shows their level after the title, in label type, soft ink: "Can edit" or "Can view". The owner sees nothing there.
- The button opens the **People sheet**: a modal dialog, a white sheet with the menu shadow.
  - From 640px: a panel at the right edge, 440px wide, full height of the frame. The board behind it is dimmed, as for the open note.
  - Under 640px (also at 390px): full screen. A sticky top row holds the heading and "Close".
- The URL does not change. Escape, "Close", and a click on the dimmed board close it. Focus returns to the People button.

### Order in the sheet

1. Heading "People" (marker, headline size), "Close" at the right.
2. "Invite someone" button, when I may invite (see S2U-2). It opens the invite form in its place.
3. **On this kanban** (`h3`), with "n of 50" in label type. The rows below.
4. **Open invitations** (`h3`), with "n of 20". See S2U-2. Shown to the owner and to a member who may invite.

### Rows in "On this kanban"

One ruled row per person, in this order: owner, me (if not owner), then the others by name A to Z. A row is plain text on the sheet, never a note.

| Part | Content |
|---|---|
| Magnet | Initials, as on notes |
| Name | Profile name. "(you)" after my own. No name: "Someone without a name" |
| Level | "Owner", "Can edit", or "Can view" |
| Switch summary | Only the owner sees it, only for Can edit: "All switches on", or the names of the switches that differ from the start values, for example "No delete · Can invite". Use short forms: "Only own cards", "No delete", "No Done moves", "No board changes", "No type and tag changes", "Can invite" |
| Action | Owner: "Change" on each member row. Member: on my row only, "What I can do" |

**Owner: Change.** "Change" (accessible name "Change access for Mara Lee", `aria-expanded`) opens the row in place. Only one row is open at a time. The open row holds:

1. Level: two radio buttons, "Can edit" and "Can view".
2. Six checkboxes with the switch names and descriptions. With "Can view", they stay visible but disabled, and one line above them says "Switches apply only to Can edit." Their values are kept and saved as they are.
3. "Save changes" (primary) and "Cancel". "Save changes" is disabled until something changed. Saving calls `update_member` with all seven values. Pending: "Saving…", inputs disabled.
4. Below, apart from the buttons: "Remove from kanban" as the existing two-step confirm button. Question: "Remove Mara Lee? They lose access at once. Their cards stay." Confirm label: "Remove person". Calls `remove_member`.

After a save, the row closes, focus goes to its "Change" button, and a polite status says "Saved access for Mara Lee." After a remove, the row goes away, focus goes to the "On this kanban" heading, and the status says "Mara Lee was removed."

**Member: What I can do.** My row opens in place, read only: my level, then the six switches as a list with "On" or "Off" written beside each name (never colour alone). With Can view, the list is one line: "You can read this kanban, its cards, and their history." Below it: "Leave kanban" as the two-step confirm button. Question: "Leave “Sprint work”? To come back you need a new invitation." Confirm label: "Leave". Calls `leave_kanban`, then goes to `/kanbans`.

The owner has no Leave. Members see other rows without a switch summary and without actions.

### States

| State | What shows |
|---|---|
| Loading | The sheet frame and headings at once. Skeleton rows (existing skeleton) after the usual short delay |
| Only the owner | The owner row, then "No one else yet." |
| Load failed | "Could not load the people." in marker red, then "Retry" |
| Save or remove: `SB001` | "Mara Lee is no longer on this kanban." Refetch the list |
| Any call: `SB001` for the Kanban itself | Close the sheet. The board shows "Kanban not found" (S2U-4) |
| Save, remove, leave: other error | "Could not save. Try again." in marker red, under the buttons. The row stays open with the chosen values |

---

## S2U-2 Invite and open invitations

### Who sees it

- The owner.
- A member with Can edit and "Invite people" on.
- Nobody else sees "Invite someone" or "Open invitations".

### The invite form

Opens in place of "Invite someone". Focus goes to the email field.

1. **Email address** field, visible label, `type="email"`, `autocomplete="off"`. Helper text under it, always shown: "Sprintban sends no email. Tell the person to sign in with this address."
2. **Level**: radio buttons "Can edit" (default) and "Can view".
3. **Switches**: the six checkboxes, with the start values from the spec (five on, "Invite people" off). Hidden while "Can view" is chosen.
4. "Make invitation" (primary) and "Cancel".

For a member who invites, the form allows no more than their own access:

- A member with Can view cannot invite, so the form never shows for them.
- A switch that is off for the inviter shows disabled and unchecked, with "You do not have this switch." under it.

Check before sending: the address is trimmed, has one "@" with text on both sides, and has at most 254 characters. Else: "Enter a valid email address." under the field.

**After success.** The form closes. In its place, a status (polite) that stays until the sheet closes or the next invitation:

> Invitation made for **name@example.com**, Can edit. Sprintban sends no email. Tell them to sign in with this address. The invitation shows on their Kanbans page for 7 days.

The text is the same whether the address has an account or not. The new row shows in "Open invitations". "Invite someone" comes back under the message.

**Refusals**, under the field or the button, in marker red, `role="alert"`, linked with `aria-describedby`. The typed values stay.

| Code | Message |
|---|---|
| `SB010` | "This address already has an open invitation. Cancel it below to invite it with other access." |
| `SB011` | "This kanban has 20 open invitations. Cancel one to invite someone else." |
| `SB012` | "This kanban has 50 people. Remove someone to invite another person." |
| `23514` | "Enter a valid email address." |
| `SB008` | "You can no longer invite people here. Switch off: Invite people." Refetch my access; the form goes away |
| `SB001` | The board shows "Kanban not found" |
| Other | "Could not make the invitation. Try again." |

When the screen already counts 20 open invitations or 50 people, "Invite someone" is disabled, with the matching sentence above as its description. The database still decides.

### Open invitations

One ruled row per open invitation, newest first:

| Part | Content |
|---|---|
| Address | The email address |
| Level | "Can edit" or "Can view". For the owner, with the switch summary as in S2U-1 |
| Who | "Invited by Mara Lee". Only the owner sees this line; a member sees only their own invitations |
| Expiry | "Expires 18 Dec" (existing local time component). Under 24 hours: "Expires today" or "Expires tomorrow" |
| Action | "Cancel invitation" (accessible name includes the address). One step, no confirm: making it again is cheap |

Cancel: pending "Cancelling…". Success: the row goes away; status "Invitation for name@example.com cancelled."; focus to the "Open invitations" heading. `SB001`: "This invitation is no longer open." and refetch.

Empty: "No open invitations."

---

## S2U-3 Kanbans page

### Invitations to me

A section between the page header and the wall, with heading "Invitations" (`h2`). It shows only when `my_invitations()` returns rows. No empty state: with no invitations the section is not there.

Each invitation is one ruled row on the wall, inside one white sheet held by one magnet (the existing notice sheet), never a note:

- Kanban name in marker type (`h3`).
- One line: "From Mara Lee · Can edit · Expires 18 Dec". No inviter name: "From someone".
- "Accept" (primary) and "Refuse". Accessible names: "Accept invitation to Sprint work", "Refuse invitation to Sprint work".

Desktop: the sheet is as wide as two wall tiles, rows with buttons at the right. 390px: full width, the line wraps, the two buttons sit side by side under it, each half wide and 44px high.

**Accept** calls `accept_invitation`. Pending "Accepting…", both buttons disabled. Success: the row becomes "You joined Sprint work." with an "Open it" link to `/kanbans/{returned id}`. Focus goes to that link. The wall refetches and the Kanban hangs on it.

**Refuse** is the two-step confirm button. Question: "Refuse? To join later you need a new invitation." Confirm label: "Refuse invitation". Success: the row goes away; status "Invitation refused."; focus to the next row's Accept, or to the page heading when none is left.

| Code on accept or refuse | Message on the row |
|---|---|
| `SB001` | "This invitation is no longer open." The row goes away at the next refetch |
| `SB012` | "Sprint work already has 50 people. Ask Mara Lee to make room." The row stays |
| Other | "Could not answer the invitation. Try again." |

`SB009` does not apply: a shared Kanban does not count toward the 20 that I own.

Loading: the wall loads as today. The invitations section shows nothing until its data comes. Load error: "Could not load your invitations." and "Retry", in the section's place.

### A shared Kanban on the wall

Shared and owned Kanbans hang on the same wall, in today's order. Only the tray under a tile differs:

| Tile | Tray |
|---|---|
| Owned | Today: "Rename", "Delete" |
| Shared with me | "Shared by Mara Lee · Can edit" in label type. No Rename, no Delete |

The whole board still opens the Kanban. "Leave" is not in the tray; it is in the People sheet.

---

## S2U-4 The board with less access

### Rule

Hide a control that my access never allows. Do not show it disabled. One place explains everything hidden: "What I can do" in the People sheet. A refused action (`SB008`) shows a message where the action was and names the switch.

### What each person sees

| Control | Owner | Can edit (switch that hides it) | Can view |
|---|---|---|---|
| Note pad "New card" | yes | yes. Hidden when the first column is Done and "Move cards into and out of Done" is off | no |
| Dashed new-note outline in a column | yes | yes. Not in a Done column when "Move cards…Done" is off | no |
| Drag a note, keyboard drag | yes | own notes; all with "Change other people's cards". Notes in a Done column not, when "Move cards…Done" is off | no |
| Drop a note into a Done column | yes | only with "Move cards…Done" | no |
| Eraser | yes | with "Delete cards" | no |
| "New board" column | yes | with "Change boards" | no |
| Column drag handle, "Options" button | yes | with "Change boards". The menu then has Left, Right, Rename, Delete | no |
| "Done column" checkbox in the menu | yes | no | no |
| "Edit types", "Edit tags" on the ledge | yes | with "Change types and tags" | no |
| Type markers and tag flags (filters) | yes | yes | yes |
| Open a note | yes | yes | yes |

**The open note** for a note that I may not change (Can view, or another person's note without "Change other people's cards"):

- Front: the title and description are plain text, not editable. No caret, no light on the paper. The bottom edge shows "Read only" in place of the save state.
- Back: the column, days, the current type as one small note (not the choice of types), tags shown without "on" and "off", the history. No "Move to board", no Delete.
- For a Can edit member, one line on the back under the column: "Only its maker can change it. Switch off: Change other people's cards."

For my own note with "Delete cards" off, the back has no Delete. With "Move cards…Done" off, "Move to board" lists Done columns as disabled options with "(Done: switch off)" in their names.

### Refused actions (`SB008`)

The database can refuse what the screen showed, because my access changed after the page loaded. Then:

1. Refetch the Kanban detail and my access. The hidden controls update.
2. Show the message where the action was, in marker red, `role="alert"`: the existing move notice for moves, the eraser message, the card's save message, the column menu message, the ledge pad message, the People sheet message.
3. Name the switch that stops it, from the action and my refetched access:

| Situation after refetch | Message |
|---|---|
| I am now Can view | "Not allowed: you can now only view this kanban." |
| The switch for this action is off | "Not allowed. Switch off: Delete cards. Ask the owner." (with the matching switch name) |
| An owner-only action (Done mark) | "Only the owner can do this." |
| Nothing explains it | "Not allowed. Your access changed. Try again." |

Which switch an action needs is the "Write rules" table in the spec. A typed card text that was refused stays in the open note, with "Close without saving", as today.

### I lose access while the board is open

There are no live updates. The screen finds out at the next request: a refetch (window focus after 30 seconds, as today) or an action.

- Any `SB001` for the Kanban, or a detail refetch with no row: the board area shows the existing "Kanban not found" sheet with "Back to kanbans".
- Change its text for everyone to: "This kanban does not exist, was deleted, or you no longer have access." It tells a stranger nothing new.
- An open note with unsaved text stays open over the sheet, with "This kanban is no longer open to you. Your text was not saved." and "Close without saving", so the person can copy the text first. A note with nothing unsaved closes.
- The People sheet closes.

---

## Keyboard and screen reader

- The People sheet is a modal dialog: `aria-modal`, labelled by its heading, focus trapped, first focus on "Close", Escape closes, focus returns to the People button.
- Row disclosures use a button with `aria-expanded` and `aria-controls`. Opening moves focus to the first radio button.
- Level is a radio group with a `legend` ("Level"). The switches are a `fieldset` with a `legend` ("Switches"). Each description is linked with `aria-describedby`.
- Success messages use one polite `role="status"` region per surface. Errors use `role="alert"` beside the control, and the field gets `aria-invalid`.
- Hidden controls are not in the DOM. A read-only note title is text, not a disabled textbox.
- Drag announcements: a drop on a column that refuses it says "Cannot drop in Done. Switch off: Move cards into and out of Done."
- Magnets in the People button are `aria-hidden`; the button name carries the count.
- Every target is at least 44px, also the row actions and the radio and checkbox labels.

## Widths

| Surface | From 1280px | 390px |
|---|---|---|
| Board header | Back link, title, level, People button in one row | Title wraps; People button stays at the right of the first row; magnets hidden, "People" text stays |
| People sheet | Right panel, 440px | Full screen, sticky heading row, one column, buttons full width |
| Row in the sheet | Name and level left, action right | Name, then level and summary, then the action under them |
| Invitations on Kanbans page | Sheet two tiles wide | Full width, buttons half width each |

No horizontal scroll at 390px. Long names and addresses wrap (`overflow-wrap: anywhere`).

## Settled with the data contract

- The `invitations` table returns only open invitations, so the screen does not work out "open".
- The `profiles` read rule includes the owner.
- Known limits: a member without a name shows as "Someone without a name" (registration in slice 3 requires a name); the invited person sees the level, not the switches.
