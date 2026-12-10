import Link from "next/link";

export function KanbanNotFound() {
  return (
    <div className="flex flex-col items-start gap-2 p-4">
      <h2 className="text-lg font-semibold">Kanban not found</h2>
      <p className="text-sm text-muted">This kanban does not exist or was deleted.</p>
      <Link href="/kanbans" className="underline">
        Back to kanbans
      </Link>
    </div>
  );
}
