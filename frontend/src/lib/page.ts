import { z } from "zod";

export const PAGE_SIZE = 20;

export const pageSchema = <T>(item: z.ZodType<T>) =>
  z.object({ total: z.number().int(), items: z.array(item) });

/** URL input is untrusted: anything that is not a positive integer means page 1. */
export const parsePage = (value: string | null) =>
  z.coerce.number().int().min(1).catch(1).parse(value);
