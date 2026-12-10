import { QueryClientProvider } from "@tanstack/react-query";
import { render } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import type { ReactElement } from "react";

import { makeQueryClient } from "@/lib/query-client";

export function renderWithQuery(ui: ReactElement) {
  // A new client per test, so no cache crosses tests.
  const client = makeQueryClient(0);
  return {
    client,
    user: userEvent.setup(),
    ...render(<QueryClientProvider client={client}>{ui}</QueryClientProvider>),
  };
}
