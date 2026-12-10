import { QueryClientProvider } from "@tanstack/react-query";
import { render } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import type { ReactElement } from "react";

import { makeQueryClient } from "@/lib/query-client";

export function renderWithQuery(ui: ReactElement) {
  // A new client per test, so no cache crosses tests.
  const client = makeQueryClient(0);
  const result = render(<QueryClientProvider client={client}>{ui}</QueryClientProvider>);

  return {
    client,
    user: userEvent.setup(),
    ...result,
    rerenderWithQuery: (next: ReactElement) =>
      result.rerender(<QueryClientProvider client={client}>{next}</QueryClientProvider>),
  };
}
