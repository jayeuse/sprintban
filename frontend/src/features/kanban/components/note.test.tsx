import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { expect, test, vi } from "vitest";

import { StickyNote } from "./note";

const CARD = {
  id: "88888888-8888-4888-8888-888888888888",
  board_id: "55555555-5555-4555-8555-555555555555",
  card_name: "Renew the domain",
  description: "",
  position: 1000,
  version: 1,
  card_type: "task" as const,
  tag_ids: [],
  worker_ids: [],
  entered_at: null,
};

test("a note dropped on the eraser asks on the note itself", async () => {
  const onConfirm = vi.fn();
  const onCancel = vi.fn();
  const user = userEvent.setup();
  render(
    <ul>
      <StickyNote
        card={CARD}
        type={{ key: "task", name: "Task", paper: "yellow" }}
        tags={[]}
        people={[]}
        landing={null}
        pending={false}
        reducedMotion
        onOpenCard={() => {}}
        erasing={{ pending: false, onConfirm, onCancel }}
      />
    </ul>,
  );

  const question = within(screen.getByRole("listitem")).getByRole("group", {
    name: 'Delete "Renew the domain"?',
  });
  expect(within(question).getByRole("button", { name: "Keep it" })).toHaveFocus();
  await user.click(within(question).getByRole("button", { name: "Delete card" }));
  expect(onConfirm).toHaveBeenCalled();
  await user.click(within(question).getByRole("button", { name: "Keep it" }));
  expect(onCancel).toHaveBeenCalled();
});
