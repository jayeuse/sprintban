import Link from "next/link";

import { BoardPage } from "@/components/whiteboard";

export default function NotFound() {
  return (
    <BoardPage>
      <div className="flex flex-col items-start gap-2 p-6">
        <h1 className="text-2xl">This page does not exist.</h1>
        <Link href="/kanbans" className="link">
          Go to your kanbans
        </Link>
      </div>
    </BoardPage>
  );
}
