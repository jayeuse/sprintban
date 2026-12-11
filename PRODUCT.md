# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Users

The owner first: one person who plans and tracks their own work, every day. A small team joins in Phase 2, with groups and roles. Desktop and phone matter equally. The same person adds a card at a desk and moves it later from a phone.

## Product Purpose

Sprintban is a Kanban app with sprints. A user keeps work on boards, moves it to done, and sees what happened to each card. It succeeds when daily card work takes almost no effort: add, move, and update with very few actions.

## Positioning

Fast daily card work with sprints, without the setup that large project tools ask for.

## Operating Context

- Short, frequent visits through the day, and longer sessions to arrange work.
- The main loop: open a Kanban, look at the columns, add or move a card, open a card to edit it, read its history.
- Online only. One hosted database. The user signs in; an owner creates the accounts.

## Capabilities and Constraints

Terms the app uses:

- **Kanban:** one workspace that holds columns.
- **Board:** one column inside a Kanban. The interface must not use "board" for the whole Kanban.
- **Card:** one piece of work, with a name, a description, and a history.
- **Done column:** a board marked as finished work.
- **Type:** the kind of work on a card. Each Kanban names its own; the paper colour shows it.
- **Tag:** a short mark that a Kanban names and a card holds, at most 3 on a card.
- **Pin:** the initials of a person who worked on a card.

Available now: sign-in, Kanbans, boards, cards, card types, tags, initial pins, card history, drag and drop, "Move to", and protection against overwriting a newer change. Deleting is a soft delete.

Planned: groups, roles, permissions, assignees, and an audit log (Phase 2); sprints, a sprint filter, and a Backlog view (Phase 3).

Wanted: useful card and sprint information, as project tools give it. Not decided: which fields. Due dates, priority, comments, attachments, and sprint charts do not exist yet. The product must not show them as real until they are built.

## Brand Commitments

- The name is Sprintban.
- The interface looks and feels like a real board with sticky notes.
- It stays professional. It does not look playful or childish.
- It is not a copy of Trello, Jira, or another existing tool.
- Colors and typefaces: see `DESIGN.md`.
- No logo or voice is committed yet.

## Evidence on Hand

No real users, usage numbers, testimonials, or logo. Do not invent them. Demonstration cards in mockups must read as samples.

## Product Principles

1. Speed of the daily loop comes before features.
2. The board is the work. Controls stay out of the way until they are needed.
3. Never lose or silently overwrite what a user typed.
4. Phone and desktop are both first-class.
5. Show only what the product can really do.

## Accessibility & Inclusion

Every action works with mouse, touch, and keyboard, at 1280px and 390px. Touch targets are at least 44px. Assumed standard, to be confirmed: WCAG 2.2 AA.
