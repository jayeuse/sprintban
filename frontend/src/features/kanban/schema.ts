import { z } from "zod";

export const nameSchema = z
  .string()
  .trim()
  .min(1, "Enter a name.")
  .max(200, "Use 200 characters or fewer.");

export const descriptionSchema = z.string().max(10000, "Use 10000 characters or fewer.");

export const kanbanSchema = z.object({
  id: z.uuid(),
  kanban_name: z.string(),
});

export const cardSchema = z.object({
  id: z.uuid(),
  board_id: z.uuid(),
  card_name: z.string(),
  description: z.string(),
  position: z.number().int(),
  version: z.number().int(),
});

function byPositionThenId(
  a: { position: number; id: string },
  b: { position: number; id: string },
) {
  return a.position - b.position || a.id.localeCompare(b.id);
}

export const boardSchema = z.object({
  id: z.uuid(),
  board_name: z.string(),
  position: z.number().int(),
  is_done_column: z.boolean(),
  cards: z
    .array(cardSchema)
    .nullish()
    .transform((cards) => [...(cards ?? [])].sort(byPositionThenId)),
});

export const kanbanListSchema = z.array(kanbanSchema);

export const kanbanDetailSchema = z.object({
  id: z.uuid(),
  kanban_name: z.string(),
  boards: z
    .array(boardSchema)
    .nullish()
    .transform((boards) => boards ?? []),
});

export const insertedRowSchema = z
  .array(z.object({ id: z.uuid() }))
  .min(1, "The row was not saved.");

export const cardEventSchema = z.object({
  id: z.uuid(),
  event_type: z.string(),
  event_detail: z.unknown(),
  created_at: z.iso.datetime({ offset: true }),
});

export const cardEventListSchema = z.array(cardEventSchema);

export type Kanban = z.infer<typeof kanbanSchema>;
export type Board = z.infer<typeof boardSchema>;
export type Card = z.infer<typeof cardSchema>;
export type KanbanDetail = z.infer<typeof kanbanDetailSchema>;
export type CardEvent = z.infer<typeof cardEventSchema>;
