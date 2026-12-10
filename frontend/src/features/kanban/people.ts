/** A person who can be pinned to a note, as their profile names them. */
export type Person = { id: string; name: string; initials: string; magnet: number };

export const MAGNET_COLOURS = 5;
export const PINS_PER_NOTE = 3;

export function initialsOf(first: string, last: string): string {
  const letters =
    first && last ? `${first.charAt(0)}${last.charAt(0)}` : (first || last).slice(0, 2);
  return letters.toUpperCase() || "?";
}

/** The same magnet colour for the same person on every board. */
function magnetOf(id: string): number {
  let hash = 0;
  for (const character of id) hash = (hash * 31 + character.charCodeAt(0)) % 997;
  return hash % MAGNET_COLOURS;
}

export function personFrom(id: string, first: string, last: string): Person {
  return {
    id,
    name: [first, last].filter(Boolean).join(" "),
    initials: initialsOf(first, last),
    magnet: magnetOf(id),
  };
}

/** "Jay Eruelo and Mara", for the people who have no pin text to read. */
export function namesOf(people: Person[]): string {
  const names = people.map((person) => person.name || "someone without a name");
  const last = names.pop() ?? "";
  return names.length > 0 ? `${names.join(", ")} and ${last}` : last;
}
