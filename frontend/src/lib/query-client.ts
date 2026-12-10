import { MutationCache, QueryCache, QueryClient } from "@tanstack/react-query";

import { ApiError, isStatus } from "@/lib/api";

export function makeQueryClient(retries = 2) {
  const client: QueryClient = new QueryClient({
    // The session ended: forget other cached pages, and recheck what is on screen.
    queryCache: new QueryCache({
      onError: (error) => {
        if (isStatus(error, 401)) client.removeQueries({ type: "inactive" });
      },
    }),
    mutationCache: new MutationCache({
      onError: (error) => {
        if (isStatus(error, 401)) void client.invalidateQueries();
      },
    }),
    defaultOptions: {
      queries: {
        staleTime: 30_000,
        // Do not retry what cannot succeed (401, 404, 422).
        retry: (count, error) =>
          !(error instanceof ApiError && error.status < 500) && count < retries,
      },
    },
  });
  return client;
}

let browserClient: QueryClient | undefined;

export function getQueryClient() {
  // A shared client on the server would leak one user's data to another.
  if (typeof window === "undefined") return makeQueryClient();
  browserClient ??= makeQueryClient();
  return browserClient;
}
