import { fileURLToPath } from "node:url";

import type { NextConfig } from "next";

// The repository root has its own lockfile for the Supabase CLI, so name this folder as the root.
const nextConfig: NextConfig = {
  turbopack: { root: fileURLToPath(new URL(".", import.meta.url)) },
  // Another site must not frame the board and take the clicks of a signed-in user.
  headers: () =>
    Promise.resolve([
      {
        source: "/:path*",
        headers: [
          { key: "Content-Security-Policy", value: "frame-ancestors 'none'" },
          { key: "X-Frame-Options", value: "DENY" },
        ],
      },
    ]),
};

export default nextConfig;
