import { useDroppable } from "@dnd-kit/core";
import { useEffect, useRef, useState } from "react";

import { KanbanApiError } from "../api";
import {
  TAG_COLOURS,
  TAG_LIMIT,
  TAG_NAME_MAX,
  unusedColour,
  type CardTag,
  type NoteFilter,
} from "../card-tags";
import {
  DEFAULT_TYPE_KEY,
  findType,
  PAPERS,
  TYPE_LIMIT,
  unusedPaper,
  type CardTypeInfo,
} from "../card-types";
import { useCardTagActions, useCardTypeActions } from "../queries";
import { LabelPads } from "./label-pads";

export const ERASER_ID = "eraser";

const TYPE_ERRORS: Record<string, string> = {
  SB001: "This type is no longer there.",
  SB004: `A kanban has at most ${TYPE_LIMIT} types.`,
  SB005: "That name is already used.",
};

const TAG_ERRORS: Record<string, string> = {
  SB001: "This tag is no longer there.",
  SB004: `A kanban has at most ${TAG_LIMIT} tags.`,
  SB005: "That name is already used.",
};

function describeError(known: Record<string, string>, fallback: string) {
  return (error: unknown) => {
    const code = error instanceof KanbanApiError ? error.code : null;
    return known[code ?? ""] ?? fallback;
  };
}

const describeTypeError = describeError(TYPE_ERRORS, "Could not save the type. Try again.");
const describeTagError = describeError(TAG_ERRORS, "Could not save the tag. Try again.");

type Editing = "types" | "tags";

/** The ledge under the board is the toolbar. A tool shows only when it works. */
export function ToolLedge({
  kanbanId,
  types,
  tags,
  canAdd,
  canErase,
  filter,
  onNewCard,
  onFilter,
}: {
  kanbanId: string;
  types: CardTypeInfo[];
  tags: CardTag[];
  canAdd: boolean;
  canErase: boolean;
  filter: NoteFilter | null;
  onNewCard: () => void;
  onFilter: (filter: NoteFilter | null) => void;
}) {
  const [editing, setEditing] = useState<Editing | null>(null);
  const editTypes = useRef<HTMLButtonElement>(null);
  const editTags = useRef<HTMLButtonElement>(null);
  const edited = useRef<Editing | null>(null);

  useEffect(() => {
    if (editing || !edited.current) return;
    (edited.current === "types" ? editTypes : editTags).current?.focus();
    edited.current = null;
  }, [editing]);

  if (!canAdd) return null;

  if (editing) {
    const done = () => {
      edited.current = editing;
      setEditing(null);
    };
    return (
      <div className="ledge">
        {editing === "types" ? (
          <TypePads kanbanId={kanbanId} types={types} onDone={done} />
        ) : (
          <TagPads kanbanId={kanbanId} tags={tags} onDone={done} />
        )}
      </div>
    );
  }

  function tool(kind: NoteFilter["kind"], key: string, name: string, className: string) {
    const pressed = filter?.kind === kind && filter.key === key;
    return (
      <button
        key={`${kind}-${key}`}
        type="button"
        className={className}
        aria-label={`Show only ${name}`}
        aria-pressed={pressed}
        onClick={() => onFilter(pressed ? null : { kind, key })}
      >
        <span>{name}</span>
      </button>
    );
  }

  return (
    <div className="ledge">
      <button
        type="button"
        className={`pad paper-${findType(types, DEFAULT_TYPE_KEY).paper}`}
        onClick={onNewCard}
      >
        New card
      </button>
      {/* On a phone the markers take their own row, so the ledge stays low. */}
      <div className="markers order-last w-full sm:order-none sm:w-auto sm:flex-1">
        {types.map((type) => tool("type", type.key, type.name, `marker-tool cap-${type.paper}`))}
        {tags.map((tag) => tool("tag", tag.key, tag.name, `tag-tool tag-colour tag-${tag.colour}`))}
      </div>
      <div className="flex gap-x-3">
        <button
          type="button"
          ref={editTypes}
          className="link text-sm"
          onClick={() => setEditing("types")}
        >
          {/* The short word keeps the phone ledge to two rows. */}
          <span className="max-sm:sr-only">Edit types</span>
          <span aria-hidden="true" className="sm:hidden">
            Types
          </span>
        </button>
        <button
          type="button"
          ref={editTags}
          className="link text-sm"
          onClick={() => setEditing("tags")}
        >
          {/* The short word keeps the phone ledge to two rows. */}
          <span className="max-sm:sr-only">Edit tags</span>
          <span aria-hidden="true" className="sm:hidden">
            Tags
          </span>
        </button>
      </div>
      {canErase ? <Eraser /> : null}
    </div>
  );
}

function TypePads({
  kanbanId,
  types,
  onDone,
}: {
  kanbanId: string;
  types: CardTypeInfo[];
  onDone: () => void;
}) {
  const { create, update, remove } = useCardTypeActions(kanbanId);
  return (
    <LabelPads
      noun="type"
      listName="Card types"
      items={types.map(({ key, name, paper }) => ({ key, name, colour: paper }))}
      colours={PAPERS}
      nextColour={unusedPaper(types)}
      limit={TYPE_LIMIT}
      nameMaxLength={24}
      lockedKey={DEFAULT_TYPE_KEY}
      removeNote="Its cards become Task."
      colourClass={(paper) => `paper paper-${paper}`}
      describeError={describeTypeError}
      onCreate={(name, paper) => create.mutateAsync({ name, paper })}
      onUpdate={(key, name, paper) => update.mutateAsync({ key, name, paper })}
      onRemove={(key) => remove.mutateAsync(key)}
      onDone={onDone}
    />
  );
}

function TagPads({
  kanbanId,
  tags,
  onDone,
}: {
  kanbanId: string;
  tags: CardTag[];
  onDone: () => void;
}) {
  const { create, update, remove } = useCardTagActions(kanbanId);
  return (
    <LabelPads
      noun="tag"
      listName="Card tags"
      items={tags}
      colours={TAG_COLOURS}
      nextColour={unusedColour(tags)}
      limit={TAG_LIMIT}
      nameMaxLength={TAG_NAME_MAX}
      removeNote="It comes off every card."
      colourClass={(colour) => `tag-colour tag-${colour}`}
      describeError={describeTagError}
      onCreate={(name, colour) => create.mutateAsync({ name, colour })}
      onUpdate={(key, name, colour) => update.mutateAsync({ key, name, colour })}
      onRemove={(key) => remove.mutateAsync(key)}
      onDone={onDone}
    />
  );
}

function Eraser() {
  const { setNodeRef, isOver } = useDroppable({ id: ERASER_ID, data: { type: "eraser" } });
  return (
    <div ref={setNodeRef} className={`eraser ${isOver ? "eraser-over" : ""}`}>
      <span>
        Eraser<span className="max-sm:sr-only">: drag a note here</span>
      </span>
    </div>
  );
}
