import { SignOutButton } from "@/features/auth/components/sign-out-button";
import { KanbanList } from "@/features/kanban/components/kanban-list";
import { YourName } from "@/features/kanban/components/your-name";
import { requireClaims } from "@/lib/auth";

export const dynamic = "force-dynamic";

export default async function KanbansPage() {
  await requireClaims();

  return (
    <main className="wall flex min-h-dvh flex-col">
      <header className="flex flex-wrap items-center justify-between gap-4 px-4 pt-5 sm:px-10 sm:pt-8">
        <h1 className="text-4xl sm:text-5xl">Kanbans</h1>
        <div className="flex flex-wrap items-center gap-x-5">
          <YourName />
          <SignOutButton />
        </div>
      </header>
      <div className="w-full flex-1 px-4 py-6 sm:px-10">
        <KanbanList />
      </div>
    </main>
  );
}
