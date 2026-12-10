import type { ReactNode } from "react";

import { requireClaims } from "@/lib/auth";

export const dynamic = "force-dynamic";

export default async function ProtectedLayout({ children }: { children: ReactNode }) {
  await requireClaims();
  return children;
}
