import type { ZodType } from "zod";
import { z } from "zod";

import { notifySessionEnded } from "@/lib/session";
import { createBrowserSupabaseClient } from "@/lib/supabase/client";

import type { TagColour } from "./card-tags";
import type { Paper } from "./card-types";
import { personFrom, type Person } from "./people";
import {
  cardEventListSchema,
  insertedRowSchema,
  kanbanDetailSchema,
  kanbanListSchema,
  profileListSchema,
  type CardEvent,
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
    .select(
      "id, kanban_name, boards(id, board_name, position, is_done_column, cards(id, card_type, position)), card_types(type_key, paper)",
    )
    .eq("is_deleted", false)
    .eq("card_types.is_deleted", false)
    .eq("boards.is_deleted", false)
    .eq("boards.cards.is_deleted", false)
    .order("created_at", { ascending: true })
    .order("id", { ascending: true })
    .order("position", { referencedTable: "boards", ascending: true })
    .order("id", { referencedTable: "boards", ascending: true })
    .order("position", { referencedTable: "boards.cards", ascending: true })
    .order("id", { referencedTable: "boards.cards", ascending: true });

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
    .select(
      "id, kanban_name, boards(id, board_name, position, is_done_column, cards(id, board_id, card_name, description, position, version, card_type, tag_ids, events(event_type, event_detail, created_at), workers:events(performed_by))), card_types(type_key, type_name, paper), card_tags(tag_id, tag_name, colour)",
    )
    .eq("id", id)
    .eq("is_deleted", false)
    .eq("card_types.is_deleted", false)
    .eq("card_tags.is_deleted", false)
    .eq("boards.is_deleted", false)
    .eq("boards.cards.is_deleted", false)
    // Only these can date a card's arrival in its column.
    .in("boards.cards.events.event_type", ["created", "moved"])
    .order("position", { referencedTable: "boards", ascending: true })
    .order("id", { referencedTable: "boards", ascending: true })
    .order("position", { referencedTable: "boards.cards", ascending: true })
    .order("id", { referencedTable: "boards.cards", ascending: true })
    // The first to work on a card keeps the first pin.
    .order("created_at", { referencedTable: "boards.cards.workers", ascending: true })
    .order("position", { referencedTable: "card_types", ascending: true })
    .order("position", { referencedTable: "card_tags", ascending: true })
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

export async function createCard(boardId: string, name: string): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("create_card", {
    p_board_id: boardId,
    p_card_name: name,
  });

  unwrap(result, z.uuid());
}

export async function updateCard({
  id,
  version,
  name,
  description,
  cardType,
}: {
  id: string;
  version: number;
  name: string;
  description: string;
  /** Left out when unchanged: the database then keeps the type. */
  cardType?: string;
}): Promise<number> {
  const result = await createBrowserSupabaseClient().rpc("update_card", {
    p_card_id: id,
    p_version: version,
    p_card_name: name,
    p_description: description,
    ...(cardType ? { p_card_type: cardType } : {}),
  });

  return unwrap(result, z.number().int());
}

export async function moveCard({
  id,
  version,
  boardId,
  afterId,
}: {
  id: string;
  version: number;
  boardId: string;
  afterId: string | null;
}): Promise<number> {
  const result = await createBrowserSupabaseClient().rpc("move_card", {
    p_card_id: id,
    p_version: version,
    p_board_id: boardId,
    p_after_id: afterId,
  });

  return unwrap(result, z.number().int());
}

export async function moveBoard(id: string, afterId: string | null): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("move_board", {
    p_board_id: id,
    p_after_id: afterId,
  });

  unwrap(result, z.unknown());
}

export async function deleteCard(id: string): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("delete_card", { p_card_id: id });

  unwrap(result, z.unknown());
}

export async function listCardEvents(cardId: string): Promise<CardEvent[]> {
  const result = await createBrowserSupabaseClient()
    .from("events")
    .select("id, event_type, event_detail, created_at")
    .eq("card_id", cardId)
    .order("created_at", { ascending: true })
    .order("id", { ascending: true });

  return unwrap(result, cardEventListSchema);
}

export async function createCardType(kanbanId: string, name: string, paper: Paper): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("create_card_type", {
    p_kanban_id: kanbanId,
    p_type_name: name,
    p_paper: paper,
  });

  unwrap(result, z.string());
}

export async function updateCardType(
  kanbanId: string,
  key: string,
  name: string,
  paper: Paper,
): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("update_card_type", {
    p_kanban_id: kanbanId,
    p_type_key: key,
    p_type_name: name,
    p_paper: paper,
  });

  unwrap(result, z.unknown());
}

export async function deleteCardType(kanbanId: string, key: string): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("delete_card_type", {
    p_kanban_id: kanbanId,
    p_type_key: key,
  });

  unwrap(result, z.unknown());
}

export async function createCardTag(
  kanbanId: string,
  name: string,
  colour: TagColour,
): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("create_card_tag", {
    p_kanban_id: kanbanId,
    p_tag_name: name,
    p_colour: colour,
  });

  unwrap(result, z.string());
}

export async function updateCardTag(
  kanbanId: string,
  tagId: string,
  name: string,
  colour: TagColour,
): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("update_card_tag", {
    p_kanban_id: kanbanId,
    p_tag_id: tagId,
    p_tag_name: name,
    p_colour: colour,
  });

  unwrap(result, z.unknown());
}

export async function deleteCardTag(kanbanId: string, tagId: string): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("delete_card_tag", {
    p_kanban_id: kanbanId,
    p_tag_id: tagId,
  });

  unwrap(result, z.unknown());
}

/** Puts one tag on a card or takes it off. It does not change the card's version. */
export async function setCardTag(cardId: string, tagId: string, on: boolean): Promise<void> {
  const result = await createBrowserSupabaseClient().rpc("set_card_tag", {
    p_card_id: cardId,
    p_tag_id: tagId,
    p_on: on,
  });

  unwrap(result, z.unknown());
}

export async function listPeople(): Promise<Person[]> {
  const result = await createBrowserSupabaseClient()
    .from("profiles")
    .select("id, first_name, last_name")
    .eq("is_deleted", false);

  return unwrap(result, profileListSchema).map((row) =>
    personFrom(row.id, row.first_name, row.last_name),
  );
}

async function signedInId(): Promise<string | null> {
  const { data } = await createBrowserSupabaseClient().auth.getSession();
  return data.session?.user.id ?? null;
}

export async function getMyProfile(): Promise<Person | null> {
  const id = await signedInId();
  if (!id) return null;
  return (await listPeople()).find((person) => person.id === id) ?? null;
}

/** The first word is the first name; the rest is the last name. */
export async function updateMyName(name: string): Promise<void> {
  const id = await signedInId();
  if (!id) throw new SessionEndedError();
  const [first = "", ...rest] = name.split(/\s+/);
  const result = await createBrowserSupabaseClient()
    .from("profiles")
    .update({ first_name: first, last_name: rest.join(" ") })
    .eq("id", id)
    .select("id");

  unwrap(result, insertedRowSchema);
}
