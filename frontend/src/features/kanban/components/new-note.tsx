import { useState } from "react";

import { PlusIcon } from "@/components/icons";

import type { Paper } from "../card-types";
import { NameForm } from "./name-form";

export function newCardButtonId(boardId: string) {
  return `add-card-${boardId}`;
}

export function newCardInputId(boardId: string) {
  return `new-card-${boardId}`;
}

/** The plus under a column. It opens a blank note; write on it to make a card. */
export function NewNote({
  boardId,
  paper,
  onCreate,
}: {
  boardId: string;
  /** The paper of Task, which every new card is. */
  paper: Paper;
  onCreate: (name: string) => Promise<void>;
}) {
  const [writing, setWriting] = useState(false);

  // Its own row: opening or closing it never moves a note, so a click is not lost.
  return (
    <div className="new-note-row">
      {writing ? (
        <div className="note">
          <div className={`paper paper-${paper} writing-note`}>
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
      ) : (
        <button
          type="button"
          id={newCardButtonId(boardId)}
          aria-label="Add card"
          className="blank-note add-note"
          onClick={() => setWriting(true)}
        >
          <PlusIcon />
        </button>
      )}
    </div>
  );
}
