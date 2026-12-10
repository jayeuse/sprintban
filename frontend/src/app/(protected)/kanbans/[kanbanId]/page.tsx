import { z } from "zod";

import { KanbanBoard } from "@/features/kanban/components/kanban-board";
import { KanbanNotFound } from "@/features/kanban/components/kanban-not-found";
import { requireClaims } from "@/lib/auth";

export const dynamic = "force-dynamic";

export default async function KanbanPage({ params }: { params: Promise<{ kanbanId: string }> }) {
  await requireClaims();
  const { kanbanId } = await params;

  if (!z.uuid().safeParse(kanbanId).success) {
    return (
      <main className="flex min-h-dvh flex-col">
        <KanbanNotFound />
      </main>
    );
  }

  return <KanbanBoard kanbanId={kanbanId} />;
}
