import { useDroppable } from "@dnd-kit/core";
import { useEffect, useRef, useState } from "react";

import { KanbanApiError } from "../api";
import {
  DEFAULT_TYPE_KEY,
  findType,
  PAPERS,
  TYPE_LIMIT,
  unusedPaper,
  type CardTypeInfo,
} from "../card-types";
import { useCardTypeActions } from "../queries";
import { LabelPads } from "./label-pads";

export const ERASER_ID = "eraser";

const TYPE_ERRORS: Record<string, string> = {
  SB001: "This type is no longer there.",
  SB004: `A kanban has at most ${TYPE_LIMIT} types.`,
  SB005: "That name is already used.",
};

function describeTypeError(error: unknown) {
  const code = error instanceof KanbanApiError ? error.code : null;
  return TYPE_ERRORS[code ?? ""] ?? "Could not save the type. Try again.";
}

/** The ledge under the board is the toolbar. A tool shows only when it works. */
export function ToolLedge({
  kanbanId,
  types,
  canAdd,
  canErase,
  filter,
  onNewCard,
  onFilter,
}: {
  kanbanId: string;
  types: CardTypeInfo[];
  canAdd: boolean;
  canErase: boolean;
  filter: string | null;
  onNewCard: () => void;
  onFilter: (filter: string | null) => void;
}) {
  const [editing, setEditing] = useState(false);
  const editButton = useRef<HTMLButtonElement>(null);
  const edited = useRef(false);

  useEffect(() => {
    if (editing || !edited.current) return;
    edited.current = false;
    editButton.current?.focus();
  }, [editing]);

  if (!canAdd) return null;

  if (editing) {
    return (
      <div className="ledge">
        <TypePads
          kanbanId={kanbanId}
          types={types}
          onDone={() => {
            edited.current = true;
            setEditing(false);
          }}
        />
      </div>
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
      <div className="order-last flex w-full min-w-0 items-center gap-x-2 sm:order-none sm:w-auto sm:flex-1 sm:gap-x-3">
        <div className="markers">
          {types.map((type) => (
            <button
              key={type.key}
              type="button"
              className={`marker-tool cap-${type.paper}`}
              aria-label={`Show only ${type.name}`}
              aria-pressed={filter === type.key}
              onClick={() => onFilter(filter === type.key ? null : type.key)}
            >
              <span>{type.name}</span>
            </button>
          ))}
        </div>
        <button
          type="button"
          ref={editButton}
          className="link shrink-0 text-sm"
          onClick={() => setEditing(true)}
        >
          Edit types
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
