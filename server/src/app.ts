import fastify, { LogController } from "fastify";
import cookie from "@fastify/cookie";
import rateLimit from "@fastify/rate-limit";
import { registerAdmin } from "./admin.js";
import { registerAttendance } from "./attendance.js";
import { registerAuth } from "./auth.js";
import type { Config } from "./config.js";
import { registerContent } from "./content.js";
import type { Pool } from "./db.js";
import { registerFinance } from "./finance.js";
import { registerGroups } from "./groups.js";
import { ApiError, missing } from "./http.js";
import { registerMaterialCategories } from "./material-categories.js";
import { registerNotifications } from "./notifications.js";
import { registerPractice } from "./practice.js";
import { registerTournaments } from "./tournaments.js";

export async function buildApp(config: Config, pool: Pool) {
  const app = fastify({
    logger: config.environment !== "test",
    logController: new LogController({ disableRequestLogging: true }),
    bodyLimit: 32 * 1024,
    trustProxy: ["127.0.0.1", "::1"],
  });
  await app.register(cookie);
  await app.register(rateLimit, { global: true, max: 900, timeWindow: "1 minute" });

  app.addHook("onSend", async (_req, reply, payload) => {
    const brandSources = reply.getHeader("Content-Type") === "text/html; charset=utf-8"
      ? "; img-src 'self'; font-src 'self';"
      : "";
    if (!reply.hasHeader("Cache-Control")) reply.header("Cache-Control", "no-store");
    reply.header("X-Content-Type-Options", "nosniff")
      .header("Referrer-Policy", "no-referrer")
      .header("Content-Security-Policy", `default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'${brandSources}`);
    return payload;
  });

  app.setErrorHandler((error, req, reply) => {
    if (error instanceof ApiError) {
      return reply.code(error.statusCode).send({ error: { code: error.code, message: error.message } });
    }
    if (error instanceof Error && "statusCode" in error && typeof error.statusCode === "number" &&
        error.statusCode >= 400 && error.statusCode < 500) {
      const throttled = error.statusCode === 429;
      return reply.code(error.statusCode).send({
        error: {
          code: throttled ? "RATE_LIMITED" : "INVALID_INPUT",
          message: throttled ? "Слишком много запросов. Повторите позже" : "Проверьте формат запроса",
        },
      });
    }
    const code = error instanceof Error && "code" in error ? error.code : undefined;
    req.log.error({ method: req.method, route: req.routeOptions.url, errorType: error instanceof Error ? error.name : "unknown", code },
      "Request failed");
    return reply.code(500).send({ error: { code: "INTERNAL_ERROR", message: "Сервер временно недоступен. Повторите позже" } });
  });
  app.setNotFoundHandler((_req, reply) => {
    const error = missing();
    return reply.code(404).send({ error: { code: error.code, message: error.message } });
  });
  app.get("/healthz", async () => {
    await pool.query("SELECT 1");
    return { ok: true };
  });
  await app.register(async api => {
    registerAuth(api, pool, config);
    registerGroups(api, pool);
    registerAttendance(api, pool, config);
    registerFinance(api, pool, config);
    registerContent(api, pool);
    registerMaterialCategories(api, pool);
    registerPractice(api, pool, config);
    registerNotifications(api, pool);
    registerTournaments(api, pool, config);
  }, { prefix: "/api/v1" });
  registerAdmin(app, pool, config);
  return app;
}
