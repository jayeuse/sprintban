"use client";

import { useQueryClient } from "@tanstack/react-query";
import { useRouter } from "next/navigation";
import { useState } from "react";

import { createBrowserSupabaseClient } from "@/lib/supabase/client";

export function SignOutButton() {
  const queryClient = useQueryClient();
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [failed, setFailed] = useState(false);

  async function handleClick() {
    if (pending) return;
    setPending(true);
    setFailed(false);
    try {
      const { error } = await createBrowserSupabaseClient().auth.signOut();
      if (error) {
        setFailed(true);
        return;
      }
      queryClient.clear();
      router.replace("/sign-in");
      router.refresh();
    } catch {
      setFailed(true);
    } finally {
      setPending(false);
    }
  }

  return (
    <div className="flex flex-col items-start gap-2">
      <button
        type="button"
        onClick={handleClick}
        disabled={pending}
        className="rounded-md border px-3 py-2"
      >
        Sign out
      </button>
      {failed ? (
        <p role="alert" className="text-sm text-danger">
          Could not sign out. Try again.
        </p>
      ) : null}
    </div>
  );
}
