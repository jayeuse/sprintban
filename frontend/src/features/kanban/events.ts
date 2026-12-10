import { z } from "zod";

import type { CardEvent } from "./schema";

const changeSchema = z.object({ from: z.string(), to: z.string() });

const createdDetailSchema = z.object({
  card_name: z.string(),
  board_id: z.uuid(),
  board_name: z.string(),
});

const typeChangeSchema = changeSchema.extend({
  from_name: z.string().optional(),
  to_name: z.string().optional(),
});

const editedDetailSchema = z.object({
  tag: z.object({ tag_name: z.string(), added: z.boolean() }).optional(),
  changes: z.object({
    card_name: changeSchema.optional(),
    description: changeSchema.optional(),
    card_type: typeChangeSchema.optional(),
  }),
});

const movedDetailSchema = z.object({
  from_board_id: z.uuid(),
  from_board_name: z.string(),
  to_board_id: z.uuid(),
  to_board_name: z.string(),
});

const GENERIC = "Changed the card.";

/** A plain sentence for one history row. An unknown shape stays readable and never throws. */
export function describeCardEvent(event: CardEvent): string {
  switch (event.event_type) {
    case "created": {
      const parsed = createdDetailSchema.safeParse(event.event_detail);
      if (!parsed.success) return GENERIC;
      return `Created "${parsed.data.card_name}" in "${parsed.data.board_name}".`;
    }
    case "edited": {
      const parsed = editedDetailSchema.safeParse(event.event_detail);
      if (!parsed.success) return GENERIC;
      const { tag } = parsed.data;
      if (tag) return `${tag.added ? "Added" : "Removed"} the tag "${tag.tag_name}".`;
      const { card_name, description, card_type } = parsed.data.changes;
      if (card_type && !card_name && !description) {
        const { from, to, from_name, to_name } = card_type;
        return `Changed the type from ${from_name ?? from} to ${to_name ?? to}.`;
      }
      if (card_name && description) {
        return `Renamed "${card_name.from}" to "${card_name.to}" and edited the description.`;
      }
      if (card_name) return `Renamed "${card_name.from}" to "${card_name.to}".`;
      if (description) return "Edited the description.";
      return "Edited the card.";
    }
    case "moved": {
      const parsed = movedDetailSchema.safeParse(event.event_detail);
      if (!parsed.success) return GENERIC;
      return `Moved from "${parsed.data.from_board_name}" to "${parsed.data.to_board_name}".`;
    }
    default:
      return GENERIC;
  }
}
