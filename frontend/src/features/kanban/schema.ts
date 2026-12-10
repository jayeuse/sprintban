import { z } from "zod";

export const nameSchema = z
  .string()
  .trim()
  .min(1, "Enter a name.")
  .max(200, "Use 200 characters or fewer.");

export const kanbanSchema = z.object({
  id: z.uuid(),
  kanban_name: z.string(),
});

export const boardSchema = z.object({
  id: z.uuid(),
  board_name: z.string(),
  position: z.number().int(),
  is_done_column: z.boolean(),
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

export type Kanban = z.infer<typeof kanbanSchema>;
export type Board = z.infer<typeof boardSchema>;
export type KanbanDetail = z.infer<typeof kanbanDetailSchema>;
