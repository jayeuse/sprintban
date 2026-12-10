import { useSortable } from "@dnd-kit/sortable";

import type { CardTag } from "../card-tags";
import type { CardTypeInfo } from "../card-types";
import { daysSince, noteDescription, noteTilt } from "../note-facts";
import { namesOf, PINS_PER_NOTE, type Person } from "../people";
import type { Card } from "../schema";

export function cardElementId(cardId: string) {
  return `card-${cardId}`;
}

/** One stroke for each day in the column, in groups of five. */
export function Tally({ days }: { days: number | null }) {
  if (days === null) return <span />;
  if (days === 0) return <span className="font-marker">today</span>;
  if (days > 15) return <span className="font-marker">{days}d</span>;

  let path = "";
  let x = 2;
  for (let group = 0; group * 5 < days; group += 1) {
    const count = Math.min(5, days - group * 5);
    for (let stroke = 0; stroke < Math.min(count, 4); stroke += 1) {
      path += `M${x + stroke * 3.5} 2l-.6 11`;
    }
    if (count === 5) path += `M${x - 2} 11L${x + 13} 3`;
    x += count === 5 ? 18 : count * 3.5;
  }

  return (
    <svg width={x + 1} height="15" viewBox={`0 0 ${x + 1} 15`} aria-hidden="true">
      <path d={path} fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" />
    </svg>
  );
}

/** Index tabs on the left edge. The words are also in the note's description. */
export function TagTabs({ tags }: { tags: CardTag[] }) {
  if (tags.length === 0) return null;
  return (
    <span aria-hidden="true" className="tag-tabs">
      {tags.map((tag) => (
        <span key={tag.key} className={`tag-tab tag-colour tag-${tag.colour}`}>
          <span>{tag.name}</span>
        </span>
      ))}
    </span>
  );
}

/** Magnets with initials. The names are also in the note's description. */
export function Pins({ people }: { people: Person[] }) {
  if (people.length === 0) return null;
  const hidden = people.length - PINS_PER_NOTE;
  return (
    <span aria-hidden="true" className="pins">
      {people.slice(0, PINS_PER_NOTE).map((person) => (
        <span
          key={person.id}
          title={person.name || "No name yet"}
          className={`pin pin-${person.magnet}`}
        >
          {person.initials}
        </span>
      ))}
      {hidden > 0 ? <span className="pin pin-more">+{hidden}</span> : null}
    </span>
  );
}

export function NoteFace({
  card,
  typeName,
  days,
}: {
  card: Card;
  typeName: string;
  days: number | null;
}) {
  return (
    <>
      <span data-card-title className="note-title">
        {card.card_name}
      </span>
      <span className="note-foot" aria-hidden="true">
        <Tally days={days} />
        <span className="truncate">{typeName}</span>
      </span>
    </>
  );
}

/** The question a note asks after it is dropped on the eraser. */
export type Erasing = { pending: boolean; onConfirm: () => void; onCancel: () => void };

export function StickyNote({
  card,
  type,
  tags,
  people,
  landing,
  pending,
  reducedMotion,
  onOpenCard,
  erasing = null,
}: {
  card: Card;
  type: CardTypeInfo;
  tags: CardTag[];
  people: Person[];
  landing: "before" | "after" | null;
  pending: boolean;
  reducedMotion: boolean;
  onOpenCard: (cardId: string) => void;
  erasing?: Erasing | null;
}) {
  const {
    setNodeRef,
    setActivatorNodeRef,
    attributes,
    listeners,
    transform,
    transition,
    isDragging,
  } = useSortable({
    id: card.id,
    data: { type: "card", boardId: card.board_id },
    disabled: { draggable: pending },
  });
  const days = daysSince(card.entered_at);
  const descriptionId = `${cardElementId(card.id)}-facts`;
  // The whole note follows the pointer. The keyboard picks it up by its tape, so
  // Enter on the note still opens it.
  const { onKeyDown, ...pointerListeners } = listeners ?? {};

  return (
    <li
      ref={setNodeRef}
      {...pointerListeners}
      style={
        isDragging || !transform
          ? undefined
          : {
              transform: `translate3d(${transform.x}px, ${transform.y}px, 0)`,
              transition: reducedMotion ? undefined : transition,
            }
      }
      className={`relative flex touch-manipulation justify-center ${
        isDragging ? "opacity-40" : ""
      }`}
    >
      {landing ? <span aria-hidden="true" className={`landing landing-${landing}`} /> : null}
      <div className="note" data-tags={tags.length} style={{ rotate: `${noteTilt(card.id)}deg` }}>
        <button
          type="button"
          id={cardElementId(card.id)}
          aria-label={card.card_name}
          aria-describedby={descriptionId}
          onClick={() => onOpenCard(card.id)}
          className={`note-face paper paper-${type.paper}`}
        >
          <NoteFace card={card} typeName={type.name} days={days} />
        </button>
        <TagTabs tags={tags} />
        <Pins people={people} />
        <button
          type="button"
          ref={setActivatorNodeRef}
          {...attributes}
          onKeyDown={(event) => {
            onKeyDown?.(event);
          }}
          aria-label={`Drag card "${card.card_name}"`}
          disabled={pending}
          className="tape touch-none"
        />
        {erasing ? (
          <div role="group" aria-label={`Delete "${card.card_name}"?`} className="erase-ask">
            <span className="font-marker text-base font-bold">Delete it?</span>
            <button
              type="button"
              aria-label="Delete card"
              className="erase-choice text-danger"
              disabled={erasing.pending}
              onClick={erasing.onConfirm}
              onPointerDown={(event) => event.stopPropagation()}
            >
              Delete
            </button>
            <button
              type="button"
              className="erase-choice"
              autoFocus
              onClick={erasing.onCancel}
              onPointerDown={(event) => event.stopPropagation()}
            >
              Keep it
            </button>
          </div>
        ) : null}
        <span id={descriptionId} className="sr-only">
          {noteDescription(type.name, days)}
          {tags.length > 0 ? `, tags: ${tags.map((tag) => tag.name).join(", ")}` : ""}
          {people.length > 0 ? `, worked on by ${namesOf(people)}` : ""}
        </span>
      </div>
    </li>
  );
}
