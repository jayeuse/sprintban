import { useState } from "react";

import { PlusIcon } from "@/components/icons";

import { NameForm } from "./name-form";

export function newCardButtonId(boardId: string) {
  return `add-card-${boardId}`;
}

export function newCardInputId(boardId: string) {
  return `new-card-${boardId}`;
}

/** The blank note at the end of a column. Write on it to make a card. */
export function NewNote({
  boardId,
  onCreate,
}: {
  boardId: string;
  onCreate: (name: string) => Promise<void>;
}) {
  const [writing, setWriting] = useState(false);

  if (!writing) {
    return (
      <button
        type="button"
        id={newCardButtonId(boardId)}
        aria-label="Add card"
        className="blank-note add-note"
        onClick={() => setWriting(true)}
      >
        <PlusIcon />
      </button>
    );
  }
  return (
    <div className="note">
      <div className="paper paper-task writing-note">
        <NameForm
          label="New card name"
          submitLabel="Add card"
          placeholder="Write it here…"
          inputId={newCardInputId(boardId)}
          resetOnSave
          multiline
          onSave={onCreate}
          onDismiss={() => setWriting(false)}
        />
      </div>
    </div>
  );
}
