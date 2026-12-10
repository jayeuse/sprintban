import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { HttpResponse, delay, http } from "msw";
import { beforeEach, expect, test, vi } from "vitest";

import { server } from "@/test/server";
import { SignInForm } from "./sign-in-form";

const { push, refresh } = vi.hoisted(() => ({
  push: vi.fn(),
  refresh: vi.fn(),
}));

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push, refresh }),
}));

const SUPABASE_URL = "https://test.supabase.co";
const TOKEN_URL = `${SUPABASE_URL}/auth/v1/token`;

const session = {
  access_token: "header.payload.signature",
  token_type: "bearer",
  expires_in: 3600,
  expires_at: 1_893_456_000,
  refresh_token: "refresh-token",
  user: {
    id: "11111111-1111-4111-8111-111111111111",
    aud: "authenticated",
    role: "authenticated",
    email: "ada@example.com",
    app_metadata: {},
    user_metadata: {},
    created_at: "2026-01-01T00:00:00Z",
    updated_at: "2026-01-01T00:00:00Z",
  },
};

beforeEach(() => {
  push.mockClear();
  refresh.mockClear();
});

test("the form has labeled email and password fields", () => {
  render(<SignInForm />);

  expect(screen.getByLabelText("Email")).toHaveAttribute("type", "email");
  expect(screen.getByLabelText("Password")).toHaveAttribute("type", "password");
});

test("a failed sign-in shows one generic message and keeps the email", async () => {
  server.use(
    http.post(TOKEN_URL, () =>
      HttpResponse.json(
        { error_code: "invalid_credentials", msg: "Invalid login credentials" },
        { status: 400 },
      ),
    ),
  );
  const user = userEvent.setup();
  render(<SignInForm />);

  const email = screen.getByLabelText("Email");
  await user.type(email, "ada@example.com");
  await user.type(screen.getByLabelText("Password"), "wrong-password");
  await user.click(screen.getByRole("button", { name: "Sign in" }));

  expect(await screen.findByRole("alert")).toHaveTextContent("Email or password is incorrect.");
  expect(email).toHaveValue("ada@example.com");
  expect(screen.getByRole("button", { name: "Sign in" })).toBeEnabled();
  expect(push).not.toHaveBeenCalled();
});

test("the button is disabled while the sign-in request is pending", async () => {
  server.use(
    http.post(TOKEN_URL, async () => {
      await delay(100);
      return HttpResponse.json(session);
    }),
  );
  const user = userEvent.setup();
  render(<SignInForm />);

  await user.type(screen.getByLabelText("Email"), "ada@example.com");
  await user.type(screen.getByLabelText("Password"), "correct-password");
  const button = screen.getByRole("button", { name: "Sign in" });
  await user.click(button);

  expect(button).toBeDisabled();
  await waitFor(() => expect(push).toHaveBeenCalledWith("/kanbans"));
});

test("a successful sign-in goes to kanbans", async () => {
  server.use(http.post(TOKEN_URL, () => HttpResponse.json(session)));
  const user = userEvent.setup();
  render(<SignInForm />);

  await user.type(screen.getByLabelText("Email"), "ada@example.com");
  await user.type(screen.getByLabelText("Password"), "correct-password");
  await user.click(screen.getByRole("button", { name: "Sign in" }));

  await waitFor(() => expect(push).toHaveBeenCalledWith("/kanbans"));
  expect(refresh).toHaveBeenCalled();
});
