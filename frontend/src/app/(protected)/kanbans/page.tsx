import { BoardPage } from "@/components/whiteboard";
import { SignOutButton } from "@/features/auth/components/sign-out-button";
import { KanbanList } from "@/features/kanban/components/kanban-list";
import { requireClaims } from "@/lib/auth";

export const dynamic = "force-dynamic";

export default async function KanbansPage() {
  await requireClaims();

  return (
    <BoardPage>
      <header className="flex flex-wrap items-center justify-between gap-4 px-4 pt-3 sm:px-6">
        <h1 className="text-3xl">Kanbans</h1>
        <SignOutButton />
      </header>
      <div className="flex min-h-0 w-full flex-1 flex-col gap-6 overflow-y-auto p-4 sm:p-6">
        <KanbanList />
      </div>
    </BoardPage>
  );
}
