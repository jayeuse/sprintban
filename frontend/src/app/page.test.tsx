import { expect, test, vi } from "vitest";

const { redirect } = vi.hoisted(() => ({ redirect: vi.fn() }));

vi.mock("next/navigation", () => ({ redirect }));

import Home from "./page";

test("the home page sends visitors to kanbans", () => {
  Home();
  expect(redirect).toHaveBeenCalledWith("/kanbans");
});
