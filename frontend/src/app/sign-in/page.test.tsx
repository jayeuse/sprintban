import { expect, test, vi } from "vitest";

const { getClaims, redirect } = vi.hoisted(() => ({
  getClaims: vi.fn(),
  redirect: vi.fn((path: string) => {
    throw new Error(`NEXT_REDIRECT:${path}`);
  }),
}));

vi.mock("@/lib/auth", () => ({ getClaims }));
vi.mock("next/navigation", () => ({ redirect }));

import SignInPage from "./page";

test("a signed-in visitor goes to kanbans", async () => {
  getClaims.mockResolvedValue({ sub: "user-1" });

  await expect(SignInPage()).rejects.toThrow("NEXT_REDIRECT:/kanbans");
  expect(redirect).toHaveBeenCalledWith("/kanbans");
});

test("a signed-out visitor sees the sign-in form", async () => {
  getClaims.mockResolvedValue(null);

  await expect(SignInPage()).resolves.toBeTruthy();
});
