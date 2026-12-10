import { z } from "zod";

// The FastAPI error body (RFC 7807 problem details).
const problemSchema = z.object({
  detail: z.string(),
  request_id: z.string().optional(),
  errors: z
    .array(z.object({ loc: z.array(z.union([z.string(), z.number()])), msg: z.string() }))
    .optional(),
});

export class ApiError extends Error {
  readonly status: number;
  readonly requestId: string | undefined;
  readonly fields: Record<string, string>;

  constructor(
    status: number,
    message: string,
    requestId?: string,
    fields: Record<string, string> = {},
  ) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.requestId = requestId;
    this.fields = fields;
  }
}

/** Branch on the status the API documents: 401, 403, 404, 409, 422. */
export const isStatus = (error: Error | null, status: number) =>
  error instanceof ApiError && error.status === status;

async function request(path: string, init: RequestInit = {}): Promise<Response> {
  const url = new URL(`/api/v1${path}`, window.location.origin);
  const response = await fetch(url, {
    ...init,
    headers: { ...(init.body ? { "Content-Type": "application/json" } : {}), ...init.headers },
  });
  if (response.ok) return response;

  const problem = problemSchema.safeParse(await response.json().catch(() => null));
  if (!problem.success) throw new ApiError(response.status, "The request failed.");
  const { detail, request_id, errors = [] } = problem.data;
  const fields = Object.fromEntries(errors.map((e) => [String(e.loc.at(-1)), e.msg]));
  throw new ApiError(response.status, detail, request_id, fields);
}

/** Every response body is parsed: a TypeScript type alone proves nothing at runtime. */
export async function apiFetch<T>(path: string, schema: z.ZodType<T>, init?: RequestInit) {
  const response = await request(path, init);
  const body: unknown = await response.json();
  return schema.parse(body);
}

export async function apiSend(path: string, init: RequestInit): Promise<void> {
  await request(path, init);
}
