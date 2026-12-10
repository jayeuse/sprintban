import { beforeEach, expect, test, vi } from "vitest";

const { authGetClaims, redirect } = vi.hoisted(() => ({
  authGetClaims: vi.fn(),
  redirect: vi.fn((path: string) => {
    throw new Error(`NEXT_REDIRECT:${path}`);
  }),
}));

vi.mock("@/lib/supabase/server", () => ({
  createServerSupabaseClient: async () => ({ auth: { getClaims: authGetClaims } }),
}));

vi.mock("next/navigation", () => ({ redirect }));

import { requireClaims } from "@/lib/auth";

beforeEach(() => {
  authGetClaims.mockReset();
  redirect.mockClear();
});

test("a request without verified claims is sent to sign-in", async () => {
  authGetClaims.mockResolvedValue({ data: null, error: null });

  await expect(requireClaims()).rejects.toThrow("NEXT_REDIRECT:/sign-in");
  expect(redirect).toHaveBeenCalledWith("/sign-in");
});

test("a request with verified claims is let through", async () => {
  authGetClaims.mockResolvedValue({ data: { claims: { sub: "user-1" } }, error: null });

  await expect(requireClaims()).resolves.toEqual({ sub: "user-1" });
  expect(redirect).not.toHaveBeenCalled();
});
