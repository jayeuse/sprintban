import { redirect } from "next/navigation";

import { BoardPage } from "@/components/whiteboard";
import { SignInForm } from "@/features/auth/components/sign-in-form";
import { getClaims } from "@/lib/auth";

export const dynamic = "force-dynamic";

export default async function SignInPage() {
  if (await getClaims()) redirect("/kanbans");

  return (
    <BoardPage>
      <div className="flex min-h-0 flex-1 overflow-y-auto p-4">
        <div className="sheet relative m-auto flex w-full max-w-sm flex-col gap-5 px-6 pt-9 pb-6">
          <span aria-hidden="true" className="magnet -top-3 left-4" />
          <span aria-hidden="true" className="magnet -top-3 right-4" />
          <h1 className="text-3xl">Sign in</h1>
          <SignInForm />
        </div>
      </div>
    </BoardPage>
  );
}
