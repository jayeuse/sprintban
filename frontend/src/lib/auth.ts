import { redirect } from "next/navigation";

import { createServerSupabaseClient } from "@/lib/supabase/server";

export async function getClaims() {
  const supabase = await createServerSupabaseClient();
  const { data } = await supabase.auth.getClaims();
  return data?.claims ?? null;
}

export async function requireClaims() {
  const claims = await getClaims();
  if (!claims) redirect("/sign-in");
  return claims;
}
