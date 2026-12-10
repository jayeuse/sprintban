import type { ZodType } from "zod";
import { z } from "zod";

import { notifySessionEnded } from "@/lib/session";
import { createBrowserSupabaseClient } from "@/lib/supabase/client";

import {
  insertedRowSchema,
  kanbanDetailSchema,
  kanbanListSchema,
  type Kanban,
  type KanbanDetail,
} from "./schema";

type SupabaseErrorLike = {
  code?: string | null;
  message?: string | null;
};

type SupabaseResult = {
  data: unknown;
  error: SupabaseErrorLike | null;
  status: number;
};

export class KanbanApiError extends Error {
  readonly code: string | null;
  readonly status: number;

  constructor(
    message: string,
    options: { code?: string | null; status?: number; cause?: unknown } = {},
  ) {
    super(message, { cause: options.cause });
    this.name = "KanbanApiError";
    this.code = options.code ?? null;
    this.status = options.status ?? 0;
  }
}

export class SessionEndedError extends Error {
  constructor() {
    super("Your session has ended.");
    this.name = "SessionEndedError";
  }
}

function readCode(error: SupabaseErrorLike): string | null {
  return typeof error.code === "string" ? error.code : null;
}

function isSessionEnd(status: number, error: SupabaseErrorLike): boolean {
  // Not 403: that user still has a session, and sign-in would send them straight back.
  if (status === 401) return true;
  const code = readCode(error);
  if (code === "PGRST301" || code === "PGRST302") return true;
  const message = typeof error.message === "string" ? error.message : "";
  return /jwt|auth session missing|not authenticated/i.test(message);
}

function unwrap<T>(result: SupabaseResult, schema: ZodType<T>): T {
  if (result.error) {
    if (isSessionEnd(result.status, result.error)) {
      notifySessionEnded();
      throw new SessionEndedError();
    }
    throw new KanbanApiError("The request failed.", {
      code: readCode(result.error),
      status: result.status,
      cause: result.error,
    });
  }

  const parsed = schema.safeParse(result.data);
  if (!parsed.success) {
    throw new KanbanApiError("The server sent an unexpected answer.", {
      status: result.status,
      cause: parsed.error,
    });
  }
  return parsed.data;
}

export async function listKanbans(): Promise<Kanban[]> {
  const result = await createBrowserSupabaseClient()
    .from("kanban")
    .select("id, kanban_name")
    .eq("is_deleted", false)
    .order("created_at", { ascending: true })
    .order("id", { ascending: true });

  return unwrap(result, kanbanListSchema);
}

export async function createKanban(name: string): Promise<void> {
  const result = await createBrowserSupabaseClient()
    .from("kanban")
    .insert({ kanban_name: name })
    .select("id");

  unwrap(result, insertedRowSchema);
}

export async function renameKanban(id: string, name: string): Promise<void> {
  const result = await createBrowserSupabaseClient()
    .from("kanban")
    .update({ kanban_name: name })
    .eq("id", id)
    .select("id");

  unwrap(result, insertedRowSchema);
}

export async function deleteKanban(id: string): Promise<void> {
  const result = await createBrowserSupabaseClient()
    .from("kanban")
    .update({ is_deleted: true })
    .eq("id", id)
    .select("id");

  unwrap(result, insertedRowSchema);
}

export async function getKanban(id: string): Promise<KanbanDetail | null> {
  const result = await createBrowserSupabaseClient()
    .from("kanban")
    .select("id, kanban_name, boards(id, board_name, position, is_done_column)")
    .eq("id", id)
    .eq("is_deleted", false)
    .eq("boards.is_deleted", false)
    .order("position", { referencedTable: "boards", ascending: true })
    .order("id", { referencedTable: "boards", ascending: true })
    .maybeSingle();

  return unwrap(result, kanbanDetailSchema.nullable());
}

export async function createBoard(kanbanId: string, name: string): Promise<void> {
  const result = await createBrowserSupabaseClient()
    .from("boards")
    .insert({ kanban_id: kanbanId, board_name: name, is_done_column: false })
    .select("id");

  unwrap(result, insertedRowSchema);
}

export async function renameBoard(id: string, name: string): Promise<void> {
  const result = await createBrowserSupabaseClient()
    .from("boards")
    .update({ board_name: name })
    .eq("id", id)
    .select("id");

  unwrap(result, insertedRowSchema);
}

export async function setBoardDone(id: string, done: boolean): Promise<void> {
  const result = await createBrowserSupabaseClient()
    .from("boards")
    .update({ is_done_column: done })
    .eq("id", id)
    .select("id");

  unwrap(result, insertedRowSchema);
}

export async function deleteBoard(id: string): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("delete_board", { p_board_id: id });

  unwrap(result, z.unknown());
}
