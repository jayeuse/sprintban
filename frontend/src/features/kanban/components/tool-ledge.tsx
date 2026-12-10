import { useDroppable } from "@dnd-kit/core";

import { TYPE_LABEL } from "../note-facts";
import { CARD_TYPES, type CardType } from "../schema";

export const ERASER_ID = "eraser";

/** The ledge under the board is the toolbar. A tool shows only when it works. */
export function ToolLedge({
  canAdd,
  canErase,
  filter,
  onNewCard,
  onFilter,
}: {
  canAdd: boolean;
  canErase: boolean;
  filter: CardType | null;
  onNewCard: () => void;
  onFilter: (filter: CardType | null) => void;
}) {
  if (!canAdd) return null;

  return (
    <div className="ledge">
      <button type="button" className="pad" onClick={onNewCard}>
        New card
      </button>
      {/* On a phone the four markers take their own row, so the ledge stays low. */}
      <div className="order-last flex w-full justify-between gap-x-2 sm:order-none sm:w-auto sm:flex-1 sm:flex-nowrap sm:justify-start sm:gap-x-3">
        {CARD_TYPES.map((type) => (
          <button
            key={type}
            type="button"
            className={`marker-tool cap-${type}`}
            aria-label={`Show only ${TYPE_LABEL[type]}`}
            aria-pressed={filter === type}
            onClick={() => onFilter(filter === type ? null : type)}
          >
            <span>{TYPE_LABEL[type]}</span>
          </button>
        ))}
      </div>
      {canErase ? <Eraser /> : null}
    </div>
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
