import { fileURLToPath } from "node:url";

import type { NextConfig } from "next";

// The repository root has its own lockfile for the Supabase CLI, so name this folder as the root.
const nextConfig: NextConfig = {
  turbopack: { root: fileURLToPath(new URL(".", import.meta.url)) },
};

export default nextConfig;
