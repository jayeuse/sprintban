import type { ReactNode } from "react";

import { SessionGuard } from "@/features/auth/components/session-guard";
import { requireClaims } from "@/lib/auth";

export const dynamic = "force-dynamic";

export default async function ProtectedLayout({ children }: { children: ReactNode }) {
  await requireClaims();
  return (
    <>
      <SessionGuard />
      {children}
    </>
  );
}
