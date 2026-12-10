import { afterEach, expect, test, vi } from "vitest";

import { getSupabaseEnv } from "@/lib/env";

afterEach(() => vi.unstubAllEnvs());

test("missing values fail with the names of the variables to set", () => {
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "");
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "");

  expect(() => getSupabaseEnv()).toThrow(
    /NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY/,
  );
});

test("a URL that is not a URL fails with a clear message", () => {
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "not-a-url");
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "sb_publishable_test");

  expect(() => getSupabaseEnv()).toThrow(/NEXT_PUBLIC_SUPABASE_URL/);
});

test("valid values are returned", () => {
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "https://test.supabase.co");
  vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "sb_publishable_test");

  expect(getSupabaseEnv()).toEqual({
    NEXT_PUBLIC_SUPABASE_URL: "https://test.supabase.co",
    NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: "sb_publishable_test",
  });
});
