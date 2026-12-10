"use client";

import { useQuery } from "@tanstack/react-query";
import Link from "next/link";
import { useState } from "react";

import { ConfirmButton } from "@/components/confirm-button";
import { PlusIcon } from "@/components/icons";
import { ListSkeleton } from "@/components/skeleton";

import { kanbanListQuery, useCreateKanban, useDeleteKanban, useRenameKanban } from "../queries";
import type { Kanban } from "../schema";
import { NameForm } from "./name-form";

/** The wall: every kanban hangs on it as a small board that shows what is on it. */
export function KanbanList() {
  const query = useQuery(kanbanListQuery);

  return (
    <section className="flex w-full flex-col gap-6">
      {query.isPending ? <ListSkeleton /> : null}

      {query.isError ? (
        <div role="alert" className="flex flex-col items-start gap-2">
          <p className="text-danger">Could not load your kanbans.</p>
          <button type="button" className="btn" onClick={() => void query.refetch()}>
            Retry
          </button>
        </div>
      ) : null}

      {query.isSuccess ? (
        <ul className="wall-grid">
          {query.data.map((kanban) => (
            <KanbanTile key={kanban.id} kanban={kanban} />
          ))}
          <NewKanbanTile empty={query.data.length === 0} />
        </ul>
      ) : null}
    </section>
  );
}

function NewKanbanTile({ empty }: { empty: boolean }) {
  const createKanban = useCreateKanban();
  const [writing, setWriting] = useState(false);
  return (
    <li className="new-tile">
      {writing || empty ? (
        <div className="flex w-full flex-col gap-2">
          {empty ? (
            <p className="text-sm text-muted">No kanbans yet. Write the name of your first one.</p>
          ) : null}
          <NameForm
            label="Kanban name"
            submitLabel="Create kanban"
            placeholder="Name your board…"
            className="text-2xl"
            resetOnSave
            onDismiss={empty ? undefined : () => setWriting(false)}
            onSave={async (name) => {
              await createKanban.mutateAsync(name);
            }}
          />
        </div>
      ) : (
        <button type="button" className="new-tile-button" onClick={() => setWriting(true)}>
          <PlusIcon />
          New kanban
        </button>
      )}
    </li>
  );
}

const COLUMNS_SHOWN = 5;
const NOTES_SHOWN = 10;

function plural(count: number, word: string) {
  return `${count} ${word}${count === 1 ? "" : "s"}`;
}

/** The real board in miniature: its columns and the colours of its notes. */
function BoardPicture({
  boards,
  types,
}: {
  boards: Kanban["boards"];
  types: Kanban["card_types"];
}) {
  const papers = new Map(types.map((type) => [type.type_key, type.paper]));
  if (boards.length === 0) {
    return <p className="picture grid place-items-center text-sm text-muted">No columns yet.</p>;
  }
  return (
    <div className="picture flex">
      {boards.slice(0, COLUMNS_SHOWN).map((board) => (
        <div key={board.id} className="picture-column">
          <span className="font-marker truncate text-xs font-bold">{board.board_name}</span>
          <span aria-hidden="true" className="flex flex-wrap content-start gap-1">
            {board.cards.slice(0, NOTES_SHOWN).map((card) => (
              <span
                key={card.id}
                className={`picture-note paper-${papers.get(card.card_type) ?? "yellow"}`}
              />
            ))}
          </span>
          {board.cards.length > NOTES_SHOWN ? (
            <span className="text-xs font-bold">+{board.cards.length - NOTES_SHOWN}</span>
          ) : null}
        </div>
      ))}
    </div>
  );
}

function KanbanTile({ kanban }: { kanban: Kanban }) {
  const [editing, setEditing] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const renameKanban = useRenameKanban();
  const deleteKanban = useDeleteKanban();
  const notes = kanban.boards.reduce((total, board) => total + board.cards.length, 0);

  async function handleDelete() {
    setFailure(null);
    try {
      await deleteKanban.mutateAsync(kanban.id);
    } catch {
      setFailure("Could not delete the kanban. Try again.");
    }
  }

  return (
    <li className="kanban-tile">
      <div className="mini-board">
        <div className="surface gap-2 px-4 pt-3 pb-3">
          {editing ? (
            <NameForm
              label="Kanban name"
              submitLabel="Save name"
              initialValue={kanban.kanban_name}
              className="relative z-10 text-2xl"
              onDismiss={() => setEditing(false)}
              onSave={async (name) => {
                await renameKanban.mutateAsync({ id: kanban.id, name });
                setEditing(false);
              }}
            />
          ) : (
            <span className="font-marker truncate text-3xl font-bold">{kanban.kanban_name}</span>
          )}
          <BoardPicture boards={kanban.boards} types={kanban.card_types} />
          <p className="text-sm font-bold text-muted">
            {plural(kanban.boards.length, "column")}, {plural(notes, "note")}
          </p>
          {/* The whole board opens the kanban. */}
          {editing ? null : (
            <Link
              href={`/kanbans/${kanban.id}`}
              aria-label={`Open ${kanban.kanban_name}`}
              className="tile-open"
            >
              <span className="sr-only">Open</span>
            </Link>
          )}
        </div>
      </div>
      <div className="tile-tray">
        <button type="button" className="link text-sm" onClick={() => setEditing(true)}>
          Rename
        </button>
        <ConfirmButton
          label="Delete"
          question={`Delete "${kanban.kanban_name}"?`}
          confirmLabel="Delete kanban"
          pending={deleteKanban.isPending}
          onConfirm={() => {
            void handleDelete();
          }}
        />
      </div>
      {failure ? (
        <p role="alert" className="text-sm text-danger">
          {failure}
        </p>
      ) : null}
    </li>
  );
}
