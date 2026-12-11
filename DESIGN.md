---
name: Sprintban
description: A real team whiteboard with sticky notes, kept professional.
colors:
  board: "#f6f8f9"
  board-gloss: "#ffffff"
  board-shade: "#e8edf1"
  ink: "#1d232a"
  ink-soft: "#4a545e"
  ink-line: "#2a323c"
  marker-blue: "#1c5f9e"
  marker-red: "#c4312b"
  flag-red: "#cc2b24"
  note-yellow: "#ffe45c"
  note-pink: "#ff9ec0"
  note-blue: "#9ddcff"
  note-green: "#c4ea6b"
  magnet-black: "#1f2933"
  magnet-red: "#c4312b"
  magnet-blue: "#1c63b8"
  aluminium-light: "#e3e7ea"
  aluminium-mid: "#bcc3ca"
  aluminium-dark: "#8f979f"
  felt: "#3a4450"
typography:
  display:
    fontFamily: "Shantell Sans, cursive"
    fontSize: "2.125rem"
    fontWeight: 700
    lineHeight: 1
  headline:
    fontFamily: "Shantell Sans, cursive"
    fontSize: "1.3125rem"
    fontWeight: 700
    lineHeight: 1.2
  note-title:
    fontFamily: "Shantell Sans, cursive"
    fontSize: "0.9375rem"
    fontWeight: 600
    lineHeight: 1.22
  body:
    fontFamily: "Atkinson Hyperlegible, system-ui, sans-serif"
    fontSize: "1rem"
    fontWeight: 400
    lineHeight: 1.5
  label:
    fontFamily: "Atkinson Hyperlegible, system-ui, sans-serif"
    fontSize: "0.75rem"
    fontWeight: 700
    lineHeight: 1.3
rounded:
  none: "0px"
  paper: "2px"
  surface: "4px"
  control: "6px"
  frame: "14px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "20px"
  xl: "32px"
components:
  board-surface:
    backgroundColor: "{colors.board}"
    textColor: "{colors.ink}"
    rounded: "{rounded.surface}"
    padding: "18px 14px 26px"
  sticky-note:
    backgroundColor: "{colors.note-yellow}"
    textColor: "{colors.ink}"
    typography: "{typography.note-title}"
    rounded: "{rounded.none}"
    padding: "17px 11px 9px"
    width: "138px"
  note-back:
    backgroundColor: "{colors.note-yellow}"
    textColor: "{colors.ink}"
    rounded: "{rounded.paper}"
    padding: "22px"
    width: "400px"
  note-pad:
    backgroundColor: "{colors.note-yellow}"
    textColor: "{colors.ink}"
    height: "46px"
    width: "104px"
  button:
    backgroundColor: "{colors.board-gloss}"
    textColor: "{colors.ink}"
    typography: "{typography.label}"
    rounded: "{rounded.control}"
    height: "44px"
    padding: "0 16px"
  eraser:
    backgroundColor: "{colors.felt}"
    textColor: "{colors.board-gloss}"
    rounded: "{rounded.control}"
    height: "44px"
    width: "100px"
  magnet:
    backgroundColor: "{colors.magnet-black}"
    textColor: "{colors.board-gloss}"
    size: "30px"
  urgent-flag:
    backgroundColor: "{colors.flag-red}"
    textColor: "{colors.board-gloss}"
    typography: "{typography.label}"
---

<!-- Source: the approved mockup .impeccable/mocks/whiteboard/a-studio.html (2026-12-10). The app does not have this design yet. Run the impeccable document command again after it is built. -->

# Design System: Sprintban

## Overview

**Creative North Star: "The Studio Whiteboard"**

Sprintban looks like the whiteboard that a good team really uses: an enamel board in an aluminium frame, columns drawn with a marker, paper notes held with tape, magnets for people, and a ledge with the tools. The user must feel that they look at a real Kanban board and not at a web table.

It is physical but it is not a toy. The board is calm and white. Colour comes from the paper. Every physical detail does a job. A detail with no job is removed.

**Key Characteristics:**
- The board fills the window. The work is the page.
- Paper notes carry the work. Nothing else looks like a note.
- Marker lettering for headings and note titles. Plain, very legible type for everything else.
- Depth comes from real objects: a frame, a ledge, paper that lifts.
- It does not copy Trello, Jira, or another board tool.

## Colors

A cool white board, dark marker ink, and ten paper colours.

### Primary
- **Marker Blue** (`marker-blue`): the sprint goal, links, and the focus ring.

### Secondary
- **Marker Red** (`marker-red`): warnings only. A blocked note, a column over its limit, a refused action, the sprint line when behind.
- **Flag Red** (`flag-red`): the urgent flag only.

### Tertiary
- **Paper** (`note-*`): the type of work. Each Kanban names its own types and gives each one a paper: yellow, pink, blue, green, orange, purple, mint, coral, white or kraft. A new Kanban starts with Task (yellow), Bug (pink), Story (blue) and Chore (green). Task stays; it can be renamed and recoloured. A Kanban has at most 8 types.

### Neutral
- **Enamel** (`board`, with `board-gloss` and `board-shade`): the writing surface, with a soft reflection.
- **Ink** (`ink`): all text. **Soft Ink** (`ink-soft`): supporting text. **Line Ink** (`ink-line`): column dividers.
- **Aluminium** (`aluminium-*`): the frame and the tool ledge only.
- **Felt** (`felt`): the eraser.

### Named Rules
**The Paper Colour Rule.** Paper colours belong to notes and to the controls that make or filter notes. Never use them for a page background, a button, or a badge.

**The Colour Plus Word Rule.** Colour is never the only sign. A note shows its type word beside its key. A tag tab carries its name. Blocked is written as a word.

**The Yellow Default Rule.** Until the product stores a card type, every note is yellow.

## Typography

**Display Font:** Shantell Sans (with cursive)
**Body Font:** Atkinson Hyperlegible (with system-ui)

**Character:** A neat marker hand for what a person would write on the board. A very legible sans for what the system says.

### Hierarchy
- **Display** (700, 34px, 1): the board or sprint title.
- **Headline** (700, 21px, 1.2): column headings and page headings.
- **Note title** (600, 15px, 1.22): the title on a note.
- **Body** (400, 16px, 1.5): descriptions, forms, history. Maximum line length 70ch.
- **Label** (700, 12px, 1.3): keys, owner initials, supporting facts.

### Named Rules
**The Two Voices Rule.** Marker type is for titles that a person writes. Form labels, errors, buttons in dialogs, tables, and long text use the sans.

**The Twelve Pixel Rule.** No text is smaller than 12px.

Load both fonts with `next/font`, so the app serves them itself.

## Layout

**Board page.** From the top: the title and sprint goal, with the sprint chart at the right when sprints exist. Then the columns, equal in width, divided by marker lines. Then the tool ledge. Each column scrolls alone when it has many notes. Notes wrap inside a column. A column always holds at least two notes side by side. A note that is alone in its row sits in the middle. Row gap 20px, column gap 12px.

**Tool ledge.** The ledge is the toolbar. Left: the note pad (new card). Middle: the markers (filter by type) and the tag flags (filter by tag), then "Edit types" and "Edit tags" ("Types" and "Tags" on a phone). Right: the eraser (delete a card). A tool appears only when it works.

**Phone.** One column fills about three quarters of the screen. Swipe moves to the next column, with scroll snap. The ledge stays at the bottom.

**Other pages.** These rules extend the approved board. They are not mocked yet.
- Boards and sign-in are the enamel surface inside the same frame. The Kanban list is the wall that the boards hang on.
- The Kanban list shows each Kanban as a small framed board with a miniature of its columns and note colours, and a tray for rename and delete.
- Sign-in is one sheet of paper held by two magnets on the board. It has plain fields and one button.
- Lists with many rows (Backlog, admin, audit log) are plain ruled tables on the enamel. They are not notes.

## Elevation & Depth

Light comes from above. Shadows are real: they have an offset and a soft blur, and they fall down.

### Shadow Vocabulary
- **Frame** (`0 14px 26px -14px rgba(0,0,0,.55)`): the board on the wall.
- **Surface inset** (`inset 0 0 14px rgba(60,75,90,.18)`): the enamel sits below the frame.
- **Resting note** (`0 1px 2px rgba(0,0,0,.2), 0 15px 15px -11px rgba(25,35,50,.6)`): paper with a lifted bottom edge.
- **Lifted note** (`drop-shadow(0 18px 14px rgba(0,0,0,.3))`): a note in the hand during a drag.
- **Held note** (`0 30px 50px -12px rgba(0,0,0,.55)`): the open note, above a dimmed board.

### Named Rules
**The Real Object Rule.** A shadow is allowed only under a thing that would cast one: frame, note, magnet, ledge, tool. Flat things drawn on the board have no shadow.

## Shapes

Paper has square corners. The frame has round corners (14px) and the surface a small radius (4px). Controls have 6px. Magnets are circles. Marker lines and underlines are slightly uneven, with round ends. A note rests at a small fixed angle between -2.5 and +2.5 degrees. The angle comes from the card, so it does not change between visits.

## Components

### Sticky note (signature)
- **Face:** the title, then the checklist boxes, then the tally marks and the key. A strip of clear tape at the top.
- **Tally marks:** one stroke for each day in the current column, in groups of five. They have a text alternative that gives the number.
- **Magnets:** the initials of the people who worked on the card, at the top right, at most three and then a count. A card has no magnets until a second person has worked in the Kanban. Each person writes their name once on the wall ("Write your name").
- **Tags:** index tabs on the left edge, one above the other, with the name in white on a marker colour: red, orange, green, teal, blue, violet, pink or black. Each Kanban names its own, at most 8 tags with 12 characters each, and none exist until someone makes one. A card holds at most 3. The note grows to hold its tabs. The open note shows the same tabs, and its back puts them on and takes them off.
- **Blocked:** the note turns about 14 degrees, with the reason in red marker below it.
- **Hover:** grows by 4%. **Drag:** grows by 9% and casts the lifted shadow. **Focus:** a visible blue ring.
- **Click or Enter:** opens the note.
- **Hover never draws lines or paths over the board.**

### The open note
The card view is the note itself, large, in its paper colour, with tape on top. It is a real modal dialog and returns focus to the small note.

**Front: writing only.** The user writes straight on the paper. The title and the description are in marker lettering, with no boxes. The caret and a faint light on the paper show where the writing goes. The bottom edge holds the tally, the type word, the save state, and the turned-up corner "Turn over".

**Back: everything else.** The column and the days in it, the paper (type) as small notes, one for each type of the Kanban, move, "Where it has been" (the history as a vertical line of dots), and delete. "Turn back" returns to the front. A key and a checklist join the note when the product has them.

**Saving.** There is no save button. Writing saves when the user leaves the writing area, turns the note, closes it, or goes back. A failed save keeps the note open and offers "Close without saving". After a conflict, nothing saves until the user picks "Keep my text" or "Load saved version".

### Column heading
Marker lettering, a count, and a hand-drawn underline. A work limit is written in red inside a hand-drawn ring.

### Tool ledge
- **Note pad:** a stack of yellow paper labelled "New card". It lifts on hover.
- **Marker:** a marker body with a coloured cap and the type name. Many markers slide along one row, with the tag flags after them.
- **Type pads:** "Edit types" turns the ledge into small pads of paper, one for each type, and a dashed pad with a plus. Pick up a pad to write its name on the line, choose its paper from the round samples, or remove it. Removing asks first and says that its cards become Task. "Edit tags" does the same for tags. "Done" puts the markers back. A refused name stays written on its pad with the reason below it, and "Done" closes only after the name is saved. No white boxes.
- **Eraser:** a felt block. The dropped note asks "Delete it?" written on the note itself, before it deletes.

### Buttons, inputs, menus, messages
Quiet and flat. White, 1.5px ink border, 6px corners, sans type. Fields have a visible label above them and the error below them. Menus and dialogs are white sheets with a shadow. Every target is at least 44px, also when the drawn object is smaller.

### Empty, loading, and error states
Every column ends with one dashed note outline with a plus, on its own row in the middle. It opens a blank note to write on, in the same place. In a long column the outline stays at the foot of the column and is short, and the notes scroll above it. A new column and a new Kanban are also written straight on the board or the wall.

**No white form boxes on a board.** Anything a user creates or renames is written where it will appear, with no box and no field label in view. Enter or leaving the line saves. Escape cancels.

An empty column shows "No cards yet." above its outline. Loading shows blank notes in the real layout, only after a short delay. An error is a sentence in red marker colour with the next step. A whole screen that cannot show its content (not found, did not load) is one white sheet held by one magnet, with its heading in marker lettering and the next step below it.

### Motion
State changes use 180ms ease-out. Turning a note over uses 320ms with `cubic-bezier(.16,1,.3,1)`. Only the thing that the user acted on moves. With reduced motion, nothing turns or grows.

## Do's and Don'ts

### Do:
- **Do** keep the board white and let the paper carry the colour.
- **Do** show information as a physical thing with a job: tally, magnet, flag, tilt.
- **Do** give every mouse action a touch way and a keyboard way.
- **Do** show a field only after the product stores it.

### Don't:
- **Don't** use flat grey column boxes with white rounded cards. That is the look of other tools.
- **Don't** make it playful: no emoji, no mascots, no confetti, no doodles, no wobbling animation.
- **Don't** use sticky notes for settings, forms, messages, or table rows.
- **Don't** draw anything over the board when the pointer only passes over a note.
- **Don't** add a dark theme from guesswork. It is not designed yet.
