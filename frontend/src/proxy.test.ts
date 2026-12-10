import { NextRequest } from "next/server";
import { beforeEach, expect, test, vi } from "vitest";

type CookieToSet = {
  name: string;
  value: string;
  options: { path: string };
};

type CookieMethods = {
  getAll: () => { name: string; value: string }[];
  setAll: (cookies: CookieToSet[], headers: Record<string, string>) => void;
};

const { getClaims } = vi.hoisted(() => ({
  getClaims: vi.fn<(cookies: CookieMethods) => Promise<unknown>>(),
}));

vi.mock("@supabase/ssr", () => ({
  createServerClient: (_url: string, _key: string, options: { cookies: CookieMethods }) => ({
    auth: {
      getClaims: () => getClaims(options.cookies),
    },
  }),
}));

import { proxy } from "./proxy";

beforeEach(() => {
  getClaims.mockReset();
});

test("a refreshed session writes its cookies and cache headers", async () => {
  getClaims.mockImplementation(async (cookies) => {
    cookies.setAll([{ name: "sb-auth", value: "new-token", options: { path: "/" } }], {
      "cache-control": "private, no-store",
    });
    return { data: { claims: { sub: "user-1" } }, error: null };
  });

  const response = await proxy(new NextRequest("https://example.com/kanbans"));

  expect(response.headers.get("set-cookie")).toContain("sb-auth=new-token");
  expect(response.headers.get("cache-control")).toBe("private, no-store");
});
