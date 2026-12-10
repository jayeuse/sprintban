import { act, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { expect, test, vi } from "vitest";

import { NameForm } from "./name-form";

test("the submit button keeps focus while saving, so saving is not read as leaving", async () => {
  let finish: () => void = () => {};
  const onSave = vi.fn(
    () =>
      new Promise<void>((done) => {
        finish = done;
      }),
  );
  const user = userEvent.setup();
  render(
    <NameForm label="Name" submitLabel="Add" resetOnSave onSave={onSave} onDismiss={() => {}} />,
  );

  await user.type(screen.getByLabelText("Name"), "Last");
  const submit = screen.getByRole("button", { name: "Add" });
  await user.click(submit);

  // A disabled button drops focus in a browser, and the blur would save the line a second time.
  expect(submit).not.toBeDisabled();
  expect(submit).toHaveAttribute("aria-disabled", "true");
  expect(submit).toHaveFocus();
  await user.click(submit);
  await act(async () => finish());

  expect(onSave).toHaveBeenCalledTimes(1);
  expect(submit).not.toHaveAttribute("aria-disabled", "true");
});
