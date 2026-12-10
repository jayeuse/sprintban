"use client";

import { useQueryClient } from "@tanstack/react-query";
import { useRouter } from "next/navigation";
import { useEffect, useRef } from "react";

import { onSessionEnded } from "@/lib/session";
import { createBrowserSupabaseClient } from "@/lib/supabase/client";

/** Clears cached data and returns to sign-in as soon as the session is gone. */
export function SessionGuard() {
  const queryClient = useQueryClient();
  const router = useRouter();
  const ended = useRef(false);

  useEffect(() => {
    const supabase = createBrowserSupabaseClient();

    async function endSession() {
      if (ended.current) return;
      ended.current = true;
      queryClient.clear();
      // A stored session would make sign-in send the user straight back here.
      await supabase.auth.signOut({ scope: "local" }).catch(() => {});
      router.replace("/sign-in");
    }

    const { data } = supabase.auth.onAuthStateChange((event) => {
      if (event === "SIGNED_OUT") void endSession();
    });
    const stop = onSessionEnded(() => void endSession());

    return () => {
      stop();
      data.subscription.unsubscribe();
    };
  }, [queryClient, router]);

  return null;
}
