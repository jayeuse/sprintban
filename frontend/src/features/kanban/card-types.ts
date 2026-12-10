/** The papers a note can be written on. The database allows exactly these. */
export const PAPERS = [
  "yellow",
  "pink",
  "blue",
  "green",
  "orange",
  "purple",
  "mint",
  "coral",
  "white",
  "kraft",
] as const;

export type Paper = (typeof PAPERS)[number];

/** One kind of work in a kanban. Its paper is the colour of its notes. */
export type CardTypeInfo = { key: string; name: string; paper: Paper };

/** Every kanban has this one. A new card starts as it, and it cannot be removed. */
export const DEFAULT_TYPE_KEY = "task";

export const TYPE_LIMIT = 8;

export const DEFAULT_TYPES: CardTypeInfo[] = [
  { key: DEFAULT_TYPE_KEY, name: "Task", paper: "yellow" },
  { key: "bug", name: "Bug", paper: "pink" },
  { key: "story", name: "Story", paper: "blue" },
  { key: "chore", name: "Chore", paper: "green" },
];

export function findType(types: CardTypeInfo[], key: string): CardTypeInfo {
  return (
    types.find((type) => type.key === key) ??
    types.find((type) => type.key === DEFAULT_TYPE_KEY) ?? { key, name: "Task", paper: "yellow" }
  );
}

export function paperName(paper: Paper) {
  return paper.charAt(0).toUpperCase() + paper.slice(1);
}

/** The first paper no type uses, so that two types do not look the same. */
export function unusedPaper(types: CardTypeInfo[]): Paper {
  return PAPERS.find((paper) => types.every((type) => type.paper !== paper)) ?? PAPERS[0];
}
