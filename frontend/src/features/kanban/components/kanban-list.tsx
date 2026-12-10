"use client";

import { useQuery } from "@tanstack/react-query";
import Link from "next/link";
import { useState } from "react";

import { ConfirmButton } from "@/components/confirm-button";
import { ListSkeleton } from "@/components/skeleton";

import { kanbanListQuery, useCreateKanban, useDeleteKanban, useRenameKanban } from "../queries";
import type { Kanban } from "../schema";
import { NameForm } from "./name-form";

const button = "rounded-md border px-3 py-1.5 text-sm disabled:opacity-50";

export function KanbanList() {
  const query = useQuery(kanbanListQuery);

  return (
    <section className="flex w-full flex-col gap-6">
      <CreateKanbanForm />

      {query.isPending ? <ListSkeleton /> : null}

      {query.isError ? (
        <div role="alert" className="flex flex-col items-start gap-2">
          <p>Could not load your kanbans.</p>
          <button type="button" className={button} onClick={() => void query.refetch()}>
            Retry
          </button>
        </div>
      ) : null}

      {query.isSuccess ? (
        <ul className="flex flex-col divide-y rounded-md border">
          {query.data.length === 0 ? (
            <li className="p-4 text-sm text-muted">No kanbans yet. Create the first one above.</li>
          ) : (
            query.data.map((kanban) => <KanbanRow key={kanban.id} kanban={kanban} />)
          )}
        </ul>
      ) : null}
    </section>
  );
}

function CreateKanbanForm() {
  const createKanban = useCreateKanban();
  return (
    <NameForm
      label="Kanban name"
      submitLabel="Create kanban"
      resetOnSave
      onSave={async (name) => {
        await createKanban.mutateAsync(name);
      }}
    />
  );
}

function KanbanRow({ kanban }: { kanban: Kanban }) {
  const [editing, setEditing] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const renameKanban = useRenameKanban();
  const deleteKanban = useDeleteKanban();

  async function handleDelete() {
    setFailure(null);
    try {
      await deleteKanban.mutateAsync(kanban.id);
    } catch {
      setFailure("Could not delete the kanban. Try again.");
    }
  }

  return (
    <li className="flex flex-col gap-3 p-4">
      {editing ? (
        <NameForm
          label="Kanban name"
          submitLabel="Save name"
          initialValue={kanban.kanban_name}
          onCancel={() => setEditing(false)}
          onSave={async (name) => {
            await renameKanban.mutateAsync({ id: kanban.id, name });
            setEditing(false);
          }}
        />
      ) : (
        <div className="flex flex-wrap items-center justify-between gap-3">
          <span className="break-words font-medium">{kanban.kanban_name}</span>
          <div className="flex flex-wrap items-center gap-2">
            <Link
              href={`/kanbans/${kanban.id}`}
              aria-label={`Open ${kanban.kanban_name}`}
              className={button}
            >
              Open
            </Link>
            <button type="button" className={button} onClick={() => setEditing(true)}>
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
        </div>
      )}
      {failure ? (
        <p role="alert" className="text-sm text-danger">
          {failure}
        </p>
      ) : null}
    </li>
  );
}
