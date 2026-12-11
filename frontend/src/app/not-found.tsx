import Link from "next/link";

import { BoardNotice, BoardPage } from "@/components/whiteboard";

export default function NotFound() {
  return (
    <BoardPage>
      <BoardNotice title="This page does not exist.">
        <Link href="/kanbans" className="link text-marker">
          Go to your kanbans
        </Link>
      </BoardNotice>
    </BoardPage>
  );
}
