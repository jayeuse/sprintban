/** The colours of an index tab. The database allows exactly these. */
export const TAG_COLOURS = [
  "red",
  "orange",
  "green",
  "teal",
  "blue",
  "violet",
  "pink",
  "black",
] as const;

export type TagColour = (typeof TAG_COLOURS)[number];

/** A mark that a kanban names itself and sticks on the edge of a note. */
export type CardTag = { key: string; name: string; colour: TagColour };

export const TAG_LIMIT = 8;
export const TAGS_PER_CARD = 3;
export const TAG_NAME_MAX = 12;

/** The tags on one card, in the kanban's order. A removed tag is not shown. */
export function tagsOf(tags: CardTag[], ids: string[]): CardTag[] {
  return tags.filter((tag) => ids.includes(tag.key));
}

export function unusedColour(tags: CardTag[]): TagColour {
  return TAG_COLOURS.find((colour) => tags.every((tag) => tag.colour !== colour)) ?? TAG_COLOURS[0];
}

/** The tool pressed on the ledge: only these notes stay on the board. */
export type NoteFilter = { kind: "type" | "tag"; key: string };

export function matchesFilter(
  card: { card_type: string; tag_ids: string[] },
  filter: NoteFilter,
): boolean {
  return filter.kind === "type" ? card.card_type === filter.key : card.tag_ids.includes(filter.key);
}
