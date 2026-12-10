import { SignOutButton } from "@/features/auth/components/sign-out-button";
import { KanbanList } from "@/features/kanban/components/kanban-list";
import { requireClaims } from "@/lib/auth";

export const dynamic = "force-dynamic";

export default async function KanbansPage() {
  await requireClaims();

  return (
    <main className="flex min-h-dvh flex-col">
      <header className="border-b px-6 py-4">
        <div className="flex flex-wrap items-center justify-between gap-4">
          <h1 className="text-2xl font-semibold">Kanbans</h1>
          <SignOutButton />
        </div>
      </header>
      <div className="flex w-full flex-1 flex-col gap-6 p-6">
        <KanbanList />
      </div>
    </main>
  );
}
