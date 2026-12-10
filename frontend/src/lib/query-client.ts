import { QueryClient } from "@tanstack/react-query";

export function makeQueryClient(retries = 2) {
  return new QueryClient({
    defaultOptions: {
      queries: {
        staleTime: 30_000,
        retry: (count) => count < retries,
      },
    },
  });
}

let browserClient: QueryClient | undefined;

export function getQueryClient() {
  // A shared client on the server would leak one user's data to another.
  if (typeof window === "undefined") return makeQueryClient();
  browserClient ??= makeQueryClient();
  return browserClient;
}
