import type { CardType } from "./schema";

export const TYPE_LABEL: Record<CardType, string> = {
  task: "Task",
  bug: "Bug",
  story: "Story",
  chore: "Chore",
};

function startOfDay(date: Date) {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
}

/** Calendar days on this device, so a card moved last evening reads as one day. */
export function daysSince(iso: string | null | undefined, now = new Date()): number | null {
  if (!iso) return null;
  const days = Math.round((startOfDay(now) - startOfDay(new Date(iso))) / 86_400_000);
  return Number.isFinite(days) ? Math.max(0, days) : null;
}

/** A fixed small angle for each card, so a note does not move between visits. */
export function noteTilt(cardId: string): number {
  let hash = 0;
  for (const character of cardId) hash = (hash * 31 + character.charCodeAt(0)) % 997;
  return ((hash % 41) - 20) / 10;
}

export function noteDescription(type: CardType, days: number | null): string {
  if (days === null) return TYPE_LABEL[type];
  if (days === 0) return `${TYPE_LABEL[type]}, in this column since today`;
  return `${TYPE_LABEL[type]}, ${days} ${days === 1 ? "day" : "days"} in this column`;
}
