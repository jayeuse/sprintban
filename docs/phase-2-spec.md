# Phase 2: people, access, registration

Status: **approved** by the owner on 2026-12-11. Notifications come after Phase 2.

## Contract

- **Outcome:** a person registers, gets an invitation to a Kanban, and can do only what the Kanban owner allows.
- **Keep:** everything in `phase-1-spec.md`, except "a signed-in user reads and changes everything".
- **Not in Phase 2:** groups, custom levels, per-card or per-column hiding, live updates, invitation emails, notifications and watching, transfer of ownership, account deletion, sprints.

## People and access

One Kanban has one owner. Every other person is a member with a level.

| Level | Can do |
|---|---|
| Owner | Everything, also rename or delete the Kanban, manage people, and mark the Done column |
| Can edit | Read everything. Create cards. Do what the switches allow |
| Can view | Read the Kanban, its cards, and their history |

A person who is not a member sees nothing of the Kanban. The app shows "Kanban not found".

### Switches for "Can edit"

The owner sets them for one person on one Kanban.

| Switch | When it is off | Start |
|---|---|---|
| Change other people's cards | The person edits, moves, tags, and assigns people only on their own cards | on |
| Delete cards | No delete | on |
| Move cards into and out of Done | Also no new card in a Done column | on |
| Change boards | No add, rename, move, or delete of boards (the columns) | on |
| Change types and tags | The person uses them but does not edit the list | on |
| Invite people | No invitations | off |

- A card is a person's **own** when the person created it or is assigned to it.
- "Delete cards" with "Change other people's cards" off means: delete own cards only.
- Only the owner marks or unmarks a Done column. Without this rule, a person could pass the Done switch.
- A person with "Invite people" invites with a level and switches no higher than their own. Only the owner changes or removes members.
- A member can leave a Kanban. The owner cannot.

## Invitations

- The inviter writes an email address and picks a level.
- The invitation shows to the person on their Kanbans page, after they sign in with that **confirmed** address. They accept or refuse.
- The app sends no invitation email. The inviter tells the person.
- The app gives the same answer whether the address has an account or not.
- An invitation expires after 7 days. The inviter or the owner can cancel it.

## Sign-in and registration

| Item | Rule |
|---|---|
| Ways to sign in | Email and password, or Google |
| Registration | First name, last name, email, password |
| Confirmation | A password account works only after the person confirms the email |
| Password | At least 15 characters, no composition rules |
| Reset | By email |
| Bots | Cloudflare Turnstile on sign-up, sign-in, and reset |
| Errors | One message for a wrong email or a wrong password. Registration and reset do not say whether an account exists |
| Limits | 20 owned Kanbans per account, 50 members and 20 open invitations per Kanban |

A Google account with the same confirmed email joins the existing account.

## Assignees

Assignment works as in Trello.

- A card has any number of assigned people. Each must be a member of the Kanban.
- A person who can edit assigns and removes any member. They add or remove themselves with "Join" and "Leave".
- The magnets on a note show the **assigned** people: three, then a count. The back of the note still shows who did what.
- The tool ledge filters the board by person.
- Assignment gives no access and hides nothing.
- A person who loses access also loses their assignments.
- One difference from Trello: without "Change other people's cards", a person cannot join another person's card. Without this rule, "Join" would pass that switch. Other people can still assign that person.

## Names and existing data

- A person sees their own name. The owner and current members of a Kanban also see everyone who is or was on it. A removed person sees no names from that Kanban.
- The oldest account becomes the owner of all existing Kanbans. Other existing accounts get no access until invited.

## Logs

| Step | What it records | Who reads it |
|---|---|---|
| Slice 1 | Invitations, members, levels, switches | The Kanban owner |
| Slice 5 | Also sign-in and sign-out, and each create, change, delete, and move, with the value before and after | The Kanban owner; a person reads their own sign-ins |

No role of the app can change or delete a log row. Reads are not logged.
**Phase 2 is not complete without slice 5.**

## Where the rules live

- The database enforces every rule (row level security and functions). The screens only hide or explain.
- One database function answers "may this person do this on this Kanban".
- A person who may not see an object gets "not found". A person who sees it but may not change it gets a "not allowed" error, and the app says which switch stops them.

## Slices

| # | Slice | Proof |
|---|---|---|
| 1 | Owner, members, switches, and access rules in the database; member log. Sign-ups stay off | AC-1 to AC-5, security review |
| 2 | People on the board, invitations, switches screen | AC-6, AC-7 |
| 3 | Registration, Google, confirmation, reset, Turnstile. Then sign-ups on | AC-8 to AC-10, security review |
| 4 | Assignees | AC-11 |
| 5 | Full audit log and its screen | AC-12 |

Merge a database change and confirm its deploy before the screens that use it.

## Acceptance criteria

| ID | Criterion |
|---|---|
| AC-1 | A person who is not a member reads no row of a Kanban and changes nothing, also by direct API calls |
| AC-2 | A viewer reads the Kanban and every write is refused |
| AC-3 | Each switch, when off, refuses its action by direct API call; when on, allows it |
| AC-4 | A person without "Move cards into and out of Done" cannot get a card into or out of Done by any call |
| AC-5 | After the migration the owner sees every existing Kanban, card, and history line as before |
| AC-6 | An invitation shows only to the confirmed address it names, and only once accepted gives access |
| AC-7 | A removed member loses access at the next request |
| AC-8 | A new password account cannot read anything before it confirms the email |
| AC-9 | A stranger who registers sees an empty Kanbans page and no names |
| AC-10 | Password and Google with the same confirmed email open the same account |
| AC-11 | Only members can be assigned; a person without "Change other people's cards" cannot join another person's card; the person filter shows only that person's cards |
| AC-12 | Each action in the log table of slice 5 adds exactly one row; update and delete of a row fail |

## Database interface, slice 1

The database and screen work use these names.

### Tables

| Table or column | Content |
|---|---|
| `kanban.owner_id` | `uuid` not null, `profiles(id)`, default `auth.uid()`. The app cannot set or change it. An account that owns a Kanban cannot be deleted |
| `cards.created_by` | `uuid`, set by `create_card`. Existing cards take the `performed_by` of their `created` event |
| `kanban_members` | `kanban_id`, `user_id`, `access` (`edit` or `view`), `can_change_others`, `can_delete_cards`, `can_move_done`, `can_change_columns`, `can_change_labels` (all default true), `can_invite` (default false), `removed_at`, `performed_by`, `created_at`, `updated_at`. Key: (`kanban_id`, `user_id`). The owner has no row |
| `member_log` | `id`, `kanban_id`, `subject_id`, `performed_by`, `event_type` (`member_added`, `access_changed`, `member_removed`, `member_left`; slice 2 adds invitation types), `event_detail` (jsonb with `from` and `to`), `created_at`. Append-only, like `events` |

A switch has an effect only when `access` is `edit`.

### Read access

| Table | Rows a signed-in person reads |
|---|---|
| `kanban`, `boards`, `cards`, `events`, `card_types`, `card_tags`, `kanban_members` | Those of a Kanban they own or are a current member of |
| `member_log` | Those of a Kanban they own |
| `profiles` | Their own, and each person who is or was on a Kanban they own or are a current member of |

The `kanban` select policy compares `owner_id` on the row itself, so `insert ... returning` works.

### Write rules

"Write" means owner, or member with `access = 'edit'`. "Own" means `cards.created_by` is the caller (slice 4 adds assignment).

| Action | Needs |
|---|---|
| Create a Kanban | Signed in; fewer than 20 owned Kanbans that are not deleted |
| Rename or delete a Kanban | Owner |
| Add, rename, move, delete a column | Write and `can_change_columns` |
| Mark or unmark Done, or create a column as Done | Owner |
| Create a card | Write; in a Done column also `can_move_done` |
| Edit a card, set a tag | Write; own, or `can_change_others` |
| Move a card | Write; own, or `can_change_others`; into or out of a Done column also `can_move_done` |
| Delete a card | Write and `can_delete_cards`; own, or `can_change_others` |
| Create, change, delete a type or tag | Write and `can_change_labels` (a delete also changes other people's cards) |

### Functions

| Function | Rule |
|---|---|
| `update_member(p_kanban_id, p_user_id, p_access, p_can_change_others, p_can_delete_cards, p_can_move_done, p_can_change_columns, p_can_change_labels, p_can_invite)` | Owner only. The member must exist and be current |
| `remove_member(p_kanban_id, p_user_id)` | Owner only. Sets `removed_at` |
| `leave_kanban(p_kanban_id)` | A member removes themself. The owner cannot |

The permission checks live in functions in a schema `private`, which the Data API does not expose. Members are added only by accepting an invitation (slice 2).

### Error codes

| Code | Meaning |
|---|---|
| `SB001` | The object does not exist, is deleted, or the caller may not see it |
| `SB008` | The caller sees the object but may not do this |
| `SB009` | The caller already owns 20 Kanbans |

Check permission before any other state, so that an error tells a stranger nothing.

## Database interface, slice 2

### Table

| Table | Content |
|---|---|
| `invitations` | `id`, `kanban_id`, `email` (trimmed, lower case, at most 254), `access`, the six switches, `invited_by`, `expires_at` (creation + 7 days), `accepted_at`, `refused_at`, `cancelled_at`, `created_at` |

An invitation is **open** when it is not accepted, refused, or cancelled, has not expired, and its inviter can still give that level. The last part stops a removed person from using an invitation that they made before. A change that takes this right away (removal, leaving, a lower level or fewer switches) cancels those invitations, so they do not open again when the right returns.

The owner reads every open invitation of the Kanban. A current member reads the open ones that they made. The invited person has no table access and uses `my_invitations()`. Nobody writes the table directly.

Removing a member, or leaving, also cancels the open invitations to that person's address, so that an older invitation cannot bring them back.

### Functions

| Function | Rule |
|---|---|
| `create_invitation(p_kanban_id, p_email, p_access, p_can_change_others, p_can_delete_cards, p_can_move_done, p_can_change_columns, p_can_change_labels, p_can_invite)` returns the id | Owner, or a member with `edit` and `can_invite`. A member gives a level and switches no higher than their own. The function never looks for an account |
| `my_invitations()` returns `id`, `kanban_name`, `invited_by_name`, `access`, `expires_at` | Open invitations for the caller's confirmed address, on Kanbans that are not deleted |
| `accept_invitation(p_invitation_id)` returns the Kanban id | Only the confirmed address. Adds the member, or brings back a removed one with the new level. A current member or the owner keeps what they have |
| `refuse_invitation(p_invitation_id)` | Only the confirmed address |
| `cancel_invitation(p_invitation_id)` | The owner, or the inviter while a current member |

"Confirmed address" is `auth.users.email` with `email_confirmed_at` set, compared without case.

### Limits and codes

| Code | Meaning |
|---|---|
| `SB010` | An open invitation for this address already exists on this Kanban |
| `SB011` | The Kanban already has 20 open invitations |
| `SB012` | The Kanban already has 50 members |

An invitation that is not open, or is not the caller's, gives `SB001`. A bad address or level gives `23514`. The member limit applies when an invitation is accepted and when it is made.

### Log

`member_log` gets `invitation_sent`, `invitation_accepted`, `invitation_refused`, and `invitation_cancelled`, with the address and level in `event_detail`. `subject_id` is empty when no account is known. An accept that adds a member also writes `member_added`.

## Needed from the owner before slice 3

Enter these in the Supabase dashboard. Do not send them in a chat.

1. An email sender (a Gmail app password on a separate account) in Authentication, Emails, SMTP settings.
2. A Google sign-in client in Authentication, Providers, Google.
3. A Cloudflare Turnstile secret key in the Authentication attack protection settings.

Keep "Allow new users to sign up" **off** until the slice 3 security review passes.

## Not verified

- The Gmail sender with Supabase has not been tested.
- How sign-in and sign-out reach the log (a database trigger on sessions is the first candidate).
- How Supabase links accounts when emails are confirmed is taken from its documentation; slice 3 tests it.
