import Link from "next/link";

import { BoardNotice } from "@/components/whiteboard";

export function KanbanNotFound() {
  return (
    <BoardNotice title="Kanban not found" level={2}>
      <p className="text-muted">This kanban does not exist or was deleted.</p>
      <Link href="/kanbans" className="link text-marker">
        Back to kanbans
      </Link>
    </BoardNotice>
  );
}
