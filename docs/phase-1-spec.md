# Phase 1: Kanban core with sign-in

## Contract

- **Outcome:** a signed-in user manages Kanbans, boards, and cards, and reads each card's history.
- **Not in Phase 1:** groups, roles, permissions, assignees, `audit_log`, sprints, sign-up, user screens.
- **Stack:** Next.js on Vercel. Supabase for sign-in and Postgres. No custom API server.
- **Database:** one hosted project. No local Supabase on the developer machine. CI starts a temporary one.

## Access

| Caller | Rights |
|---|---|
| Not signed in (`anon`) | Nothing |
| Signed in (`authenticated`) | Read and change every Kanban, board, and card. Read card history and all names. Change their own name |

- Sign-ups are off in the Supabase dashboard. The owner creates users there.
- Every table in `public` has row level security and explicit grants.
- The browser uses the publishable key only.
- No role can update or delete a row in `events`.

## Tables

All `id` columns are UUIDv7. All tables except `events` have `created_at`, `updated_at`, and `is_deleted`.
`performed_by` is the last user who changed the row. It is null for the system.

| Table | Columns |
|---|---|
| `profiles` | `id` (= `auth.users.id`), `first_name`, `middle_name`, `last_name`, `performed_by` |
| `kanban` | `id`, `kanban_name` (1 to 200), `performed_by` |
| `boards` | `id`, `kanban_id`, `board_name` (1 to 200), `position`, `is_done_column`, `performed_by` |
| `cards` | `id`, `board_id`, `card_name` (1 to 200), `description`, `card_type`, `tag_ids`, `position`, `version`, `performed_by` |
| `card_types` | `kanban_id`, `type_key`, `type_name` (1 to 24), `paper`, `position`, `performed_by` (no `id`) |
| `card_tags` | `kanban_id`, `tag_id`, `tag_name` (1 to 12), `colour`, `position`, `performed_by` (no `id`) |
| `events` | `id`, `card_id`, `performed_by`, `event_type`, `event_detail` (jsonb), `created_at` |

A database trigger creates the profile when a user is created. Names start empty. Each part of a name has at most 60 characters.

## Writes

| Action | How | Rule |
|---|---|---|
| Create, rename, soft delete a Kanban | table write | A deleted Kanban hides its boards and cards |
| Create, rename, set done flag | table write on `boards` | New board goes last |
| Delete a board | database function | Refused while the board has cards |
| Move a board or card | database function | Takes `after_id` (null means first), never a position |
| Create or edit a card | database function | An edit takes `version` |
| Delete a card | database function | Soft delete |

- Positions start at 1000 with a gap of 1000. When no gap is left, renumber the list.
- A renumber does not change `version` and writes no `events` row.
- A card moves only between boards of its own Kanban.
- Each create, edit, and move of a card writes one `events` row in the same transaction.
- A stale `version` changes nothing and returns a distinct error code.

## Database interface

Added at slice 3. The database and frontend work use these names.

### Table access for `authenticated`

| Table | Read | Insert | Update |
|---|---|---|---|
| `kanban` | all rows | `kanban_name` | `kanban_name`, `is_deleted` |
| `boards` | all rows | `kanban_id`, `board_name`, `is_done_column` | `board_name`, `is_done_column` |
| `cards` | all rows | none (functions, slice 4) | none (functions, slice 4) |

- No role of the app can hard delete a row.
- The database sets `id`, `position`, `performed_by`, `created_at`, and `updated_at`.
- Read policies do not hide deleted rows. The app filters on `is_deleted = false`.
- A board cannot be added to a deleted Kanban.
- A card `description` is empty text by default.
- A name has at least 1 character that is not a space, and at most 200 characters.

### Functions

| Function | Rule |
|---|---|
| `delete_board(p_board_id uuid)` | Soft delete. Refused while the board has a card that is not deleted |
| `move_board(p_board_id uuid, p_after_id uuid default null)` | Puts the board after `p_after_id`; null means first. Both boards are in the same Kanban |

### Cards and history (slice 4)

`authenticated` reads `cards` and `events`. It writes them only through these functions.

| Function | Returns | Rule |
|---|---|---|
| `create_card(p_board_id uuid, p_card_name text, p_description text default '', p_card_type text default 'task')` | card id | The new card goes last |
| `update_card(p_card_id uuid, p_version integer, p_card_name text, p_description text, p_card_type text default null)` | new version | A null `p_card_type` keeps the type |
| `move_card(p_card_id uuid, p_version integer, p_board_id uuid, p_after_id uuid default null)` | new version | The target board is in the card's Kanban. `p_after_id` is a card on the target board; null means first |
| `delete_card(p_card_id uuid)` | nothing | Soft delete |
| `create_card_type(p_kanban_id uuid, p_type_name text, p_paper text)` | type key | The new type goes last. At most 8 active types per Kanban |
| `update_card_type(p_kanban_id uuid, p_type_key text, p_type_name text, p_paper text)` | nothing | Rename and recolour, also `task` |
| `delete_card_type(p_kanban_id uuid, p_type_key text)` | nothing | Soft delete. Its cards become `task`. `task` cannot be deleted |
| `create_card_tag(p_kanban_id uuid, p_tag_name text, p_colour text)` | tag id | The new tag goes last. At most 8 active tags per Kanban |
| `update_card_tag(p_kanban_id uuid, p_tag_id uuid, p_tag_name text, p_colour text)` | nothing | Rename and recolour |
| `delete_card_tag(p_kanban_id uuid, p_tag_id uuid)` | nothing | Soft delete. Removes the tag from every card of the Kanban |
| `set_card_tag(p_card_id uuid, p_tag_id uuid, p_on boolean)` | nothing | Adds or removes one tag. At most 3 per card |

- A function raises `SB001` for a card, board, or `p_after_id` card that is missing, deleted, or not in the right place.
- An edit or move that changes nothing keeps the `version` and writes no `events` row.
- A new card has `version` 1. An edit or a move adds 1.
- A `description` has at most 10000 characters.
- A `card_type` is the `type_key` of an active type of the card's Kanban. A new card is a `task` by default. Any other key raises `23514`.
- Each Kanban starts with `task` (yellow), `bug` (pink), `story` (blue), and `chore` (green). `authenticated` reads `card_types` and writes them only through the functions.
- `paper` is `yellow`, `pink`, `blue`, `green`, `orange`, `purple`, `mint`, `coral`, `white`, or `kraft`. Active type names are unique per Kanban, without case.
- Deleting a type adds 1 to the `version` of each changed card and writes one `edited` event for it. Renaming a type writes no event.
- A Kanban starts with no tag. `colour` is `red`, `orange`, `green`, `teal`, `blue`, `violet`, `pink`, or `black`. Active tag names are unique per Kanban, without case.
- A tag change on a card keeps the card `version`. Each add or removal writes one `edited` event. A change of nothing, and a tag rename, write no event.
- A null argument to a tag function raises `23502`.
- `events.performed_by` has no foreign key, so history stays when a user is deleted.

| `event_type` | `event_detail` |
|---|---|
| `created` | `card_name`, `board_id`, `board_name`, `card_type`, `card_type_name` |
| `edited` | `changes`: for each changed field (`card_name`, `description`, `card_type`), `from` and `to`; `card_type` also has `from_name` and `to_name`. For a tag change, `changes` is empty and `tag` has `tag_id`, `tag_name`, `added` |
| `moved` | `from_board_id`, `from_board_name`, `to_board_id`, `to_board_name` |

### Error codes

| Code | Meaning |
|---|---|
| `SB001` | The row, or the `p_after_id` row, does not exist or is deleted |
| `SB002` | The board still has cards |
| `SB003` | The card `version` is stale |
| `SB004` | The Kanban already has 8 active card types, or 8 active tags |
| `SB005` | An active card type or tag already has this name |
| `SB006` | The `task` type cannot be deleted |
| `SB007` | The card already has 3 tags |

## Screens

- `/sign-in`: email and password.
- `/kanbans`: list, create, rename, delete, open.
- `/kanbans/[kanbanId]`: boards and cards, inline create, edit, and delete, drag and drop, "Move to" menu.
- Open card (`?card=<id>`): write the name and description, read the history, oldest first.
- Style: see `DESIGN.md`. From 1280px the board fills the window. On phones, columns scroll sideways.

## Acceptance criteria

| ID | Criterion |
|---|---|
| AC-1 | Without a session, every screen except `/sign-in` redirects to `/sign-in`, and the database refuses every read and write |
| AC-2 | A sign-up request with the publishable key is refused |
| AC-3 | Boards and cards keep their order after a reload |
| AC-4 | A move or edit with an old `version` is refused, and the card shows the server state |
| AC-5 | Each card create, edit, and move adds exactly one `events` row |
| AC-6 | An update or delete on `events` fails |
| AC-7 | A card cannot move to a board of another Kanban |
| AC-8 | A board with cards cannot be deleted |
| AC-9 | Drag and "Move to" work at 1280px and at 390px, with mouse, touch, and keyboard |

## Slices

| # | Slice | Proof |
|---|---|---|
| 1 | Repository, CI, empty app | CI passes, the app opens on Vercel |
| 2 | Sign-in, `profiles`, protected pages | AC-1, AC-2 |
| 3 | Kanbans and boards | AC-3, AC-8 |
| 4 | Cards, history, drawer | AC-5, AC-6 |
| 5 | Drag and drop | AC-4, AC-7, AC-9 |
| 6 | Online check and security review | all |

## Ownership during delegation

- Database work: `supabase/` only.
- Frontend work: `frontend/` only.
- `docs/`, `.github/`, and root files: the coordinating session.
