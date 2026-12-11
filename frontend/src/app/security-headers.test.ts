// @vitest-environment node
import { expect, test } from "vitest";

import nextConfig from "../../next.config";

test("no other site can put a page in a frame", async () => {
  const rules = (await nextConfig.headers?.()) ?? [];

  expect(rules).toContainEqual({
    source: "/:path*",
    headers: [
      { key: "Content-Security-Policy", value: "frame-ancestors 'none'" },
      { key: "X-Frame-Options", value: "DENY" },
    ],
  });
});
