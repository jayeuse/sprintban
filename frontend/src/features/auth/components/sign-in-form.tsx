"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { createBrowserSupabaseClient } from "@/lib/supabase/client";

const FAILURE_MESSAGE = "Email or password is incorrect.";

export function SignInForm() {
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [failed, setFailed] = useState(false);

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending) return;

    const data = new FormData(event.currentTarget);
    const email = data.get("email");
    const password = data.get("password");
    if (typeof email !== "string" || typeof password !== "string") {
      setFailed(true);
      return;
    }

    setPending(true);
    setFailed(false);
    try {
      const { error } = await createBrowserSupabaseClient().auth.signInWithPassword({
        email,
        password,
      });
      if (error) {
        setFailed(true);
        return;
      }
      router.push("/kanbans");
      router.refresh();
    } catch {
      setFailed(true);
    } finally {
      setPending(false);
    }
  }

  return (
    <form onSubmit={handleSubmit} className="flex flex-col gap-4">
      <label className="flex flex-col gap-1 text-sm font-medium">
        Email
        <input
          name="email"
          type="email"
          autoComplete="email"
          required
          className="rounded-md border px-3 py-2"
        />
      </label>
      <label className="flex flex-col gap-1 text-sm font-medium">
        Password
        <input
          name="password"
          type="password"
          autoComplete="current-password"
          required
          className="rounded-md border px-3 py-2"
        />
      </label>
      {failed ? (
        <p role="alert" className="text-sm text-danger">
          {FAILURE_MESSAGE}
        </p>
      ) : null}
      <button type="submit" disabled={pending} className="rounded-md border px-3 py-2">
        Sign in
      </button>
    </form>
  );
}
