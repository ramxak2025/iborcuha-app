import type { FastifyRequest } from "fastify";
import { z } from "zod";

export class ApiError extends Error {
  constructor(public statusCode: number, public code: string, message: string) {
    super(message);
  }
}
export const missing = () => new ApiError(404, "NOT_FOUND", "Запись не найдена или недоступна");
export const conflict = (message: string) => new ApiError(409, "CONFLICT", message);
export const unauthorized = () => new ApiError(401, "UNAUTHORIZED", "Войдите в аккаунт снова");
export const forbidden = () => new ApiError(403, "FORBIDDEN", "Недостаточно прав для этого действия");
export const invalid = (message: string) => new ApiError(400, "INVALID_INPUT", message);
export const ok = { ok: true } as const;

export const uuid = z.uuid();
export const title = z.string().trim().min(1).max(160);
export const detail = z.string().trim().max(500);
export const note = z.string().trim().max(2_000);
export const date = z.iso.date();
export const instant = z.iso.datetime({ offset: true });
export const positiveMoney = z.number().int().min(1).max(1_000_000_000);
export const nonnegativeMoney = z.number().int().min(0).max(1_000_000_000);
export const role = z.enum(["athlete", "coach"]);
export type Role = z.infer<typeof role>;

export function parse<T>(schema: z.ZodType<T>, value: unknown): T {
  const result = schema.safeParse(value);
  if (!result.success) {
    const field = result.error.issues[0]?.path.join(".");
    throw invalid(field ? `Проверьте поле «${field}»` : "Проверьте введённые данные");
  }
  return result.data;
}

export function param(req: FastifyRequest, name: string) {
  return parse(uuid, (req.params as Record<string, unknown>)[name]);
}
export function readRole(req: FastifyRequest): Role {
  return parse(role.default("athlete"), (req.query as Record<string, unknown>).role);
}

export function requireRow<T>(row: T | undefined): T {
  if (row === undefined) throw missing();
  return row;
}
