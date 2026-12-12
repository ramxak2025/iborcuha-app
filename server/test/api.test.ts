import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { mkdtemp, readdir, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import type { FastifyInstance, InjectOptions } from "fastify";
import nodemailer, { type SendMailOptions } from "nodemailer";
import { buildApp } from "../src/app.js";
import type { Config } from "../src/config.js";
import { hmac } from "../src/crypto.js";
import { createPool, one } from "../src/db.js";
import { createDelivery } from "../src/delivery.js";
import { migrate } from "../src/migrations.js";

const password = "test-fixture-password-42";
const timestamp = (day: number, hour: number) => `2026-03-${day}T${hour}:00:00Z`;

test("PostgreSQL API invariants", async t => {
  const url = new URL(process.env.TEST_DATABASE_URL ?? "postgres://localhost/missing");
  assert.match(url.pathname, /_test$/, "Set TEST_DATABASE_URL to a dedicated database ending in _test");
  const management = createPool(url.href);
  const schema = `test_${randomUUID().replaceAll("-", "")}`;
  const mailDirectory = await mkdtemp(join(tmpdir(), "iborcuha-api-test-"));
  await management.query(`CREATE SCHEMA "${schema}"`);
  url.searchParams.set("options", `-c search_path=${schema}`);
  const config: Config = {
    databaseUrl: url.href, environment: "test", secret: randomBytes(32),
    publicOrigin: new URL("https://example.invalid"), host: "127.0.0.1", port: 0,
    devMailDirectory: mailDirectory, businessTimeZone: "Europe/Moscow",
  };
  const db = createPool(url.href);
  let app: FastifyInstance | undefined;
  try {
    await migrate(db);
    await migrate(db);
    app = await buildApp(config, db);
    const deliveryCodes: string[] = [];
    const delivery = createDelivery(db, config, code => deliveryCodes.push(code));
    let ip = 1;

    async function http(method: InjectOptions["method"], route: string, payload?: object, access?: string,
                        headers: Record<string, string> = {}, expected = 200) {
      const response = await app!.inject({
        method, url: `/api/v1${route}`, payload, remoteAddress: `127.0.1.${ip % 254 + 1}`,
        headers: access ? { authorization: `Bearer ${access}`, ...headers } : headers,
      });
      assert.equal(response.statusCode, expected, `${method} ${route} returned ${response.statusCode}: ${response.statusCode >= 400 ? response.body : ""}`);
      return response.json();
    }

    async function actionToken(email: string, kind: string) {
      while (await delivery.sendOne()) { /* drain immediately available fixture messages */ }
      const files = await readdir(mailDirectory);
      for (const file of files) {
        const path = join(mailDirectory, file);
        const item = JSON.parse(await readFile(path, "utf8")) as { to: string; url: string };
        const url = new URL(item.url);
        if (item.to === email && url.pathname === kind) {
          await rm(path);
          return new URLSearchParams(url.hash.slice(1)).get("token")!;
        }
      }
      assert.fail(`Fixture message ${kind} was not delivered`);
    }

    async function createAccount(name: string, isCoach = false) {
      ip++;
      const email = `${name.toLowerCase()}@iborcuha.test.invalid`;
      const registration = await http("POST", "/auth/register", {
        email: ` ${email.toUpperCase()} `, password, name, isCoach,
      });
      assert.equal(registration.verificationRequired, true);
      assert.equal(registration.email, email);
      assert.match(registration.registrationAttempt, /^[A-Za-z0-9_-]{43}$/);
      await http("POST", "/auth/login", { email, password }, undefined, {}, 403);
      const token = await actionToken(email, "/verify");
      assert.deepEqual(await http("POST", "/auth/verify", { token, registrationAttempt: registration.registrationAttempt }),
        { ok: true, email });
      await http("POST", "/auth/verify", { token, registrationAttempt: registration.registrationAttempt }, undefined, {}, 400);
      return await http("POST", "/auth/login", { email, password });
    }

    await t.test("worker sends Matori mail with the existing address and link format", async mailTest => {
      const stream = nodemailer.createTransport({ streamTransport: true, buffer: true });
      const sent: { options: SendMailOptions; from: string | false; to: string[]; message: string }[] = [];
      mailTest.mock.method(nodemailer, "createTransport", () => ({
        async sendMail(options: SendMailOptions) {
          const result = await stream.sendMail(options);
          sent.push({ options, ...result.envelope, message: result.message.toString() });
          return { accepted: result.envelope.to };
        },
      }));
      const smtpDelivery = createDelivery(db, {
        ...config, devMailDirectory: undefined, smtpUrl: "smtp://127.0.0.1",
        mailFrom: '"iBorcuha" <hello@iborcuha.ru>',
      });
      const email = "matori-mail@example.invalid";
      const registration = await http("POST", "/auth/register", {
        email, password, name: "Mail fixture", isCoach: false,
      });
      assert.equal(await smtpDelivery.sendOne(), true);
      const verify = sent[0];
      assert.equal(verify.from, "hello@iborcuha.ru");
      assert.deepEqual(verify.to, [email]);
      assert.match(verify.message, /^From: Matori <hello@iborcuha\.ru>\r?$/m);
      assert.equal(verify.options.subject, "Подтвердите почту в Matori");
      assert.match(String(verify.options.text), /Откройте ссылку в Matori/);
      const token = (text: unknown, path: string) => {
        const url = new URL(String(text).split("\n")[2]);
        assert.equal(url.origin, config.publicOrigin.origin);
        assert.equal(url.pathname, path);
        return new URLSearchParams(url.hash.slice(1)).get("token");
      };
      await http("POST", "/auth/verify", {
        token: token(verify.options.text, "/verify"), registrationAttempt: registration.registrationAttempt,
      });
      await http("POST", "/auth/forgot-password", { email });
      assert.equal(await smtpDelivery.sendOne(), true);
      const reset = sent[1];
      assert.equal(reset.options.subject, "Сброс пароля в Matori");
      assert.match(String(reset.options.text), /^Сброс пароля в Matori/);
      await http("POST", "/auth/reset-password", {
        token: token(reset.options.text, "/reset-password"), password: "new-mail-fixture-password-42",
      });
    });

    await t.test("branded pages serve only allowlisted same-origin assets and keep old account links", async () => {
      for (const url of ["/admin", "/verify", "/reset-password", "/support", "/privacy"]) {
        const response = await app!.inject({ url });
        assert.equal(response.statusCode, 200);
        const csp = String(response.headers["content-security-policy"]);
        assert.match(csp, /default-src 'none';/);
        assert.match(csp, /img-src 'self';/);
        assert.match(csp, /font-src 'self';/);
      }
      const support = await app!.inject({ url: "/support" });
      assert.match(support.body, /Поддержка Matori/);
      assert.match(support.body, /href="mailto:hello@iborcuha\.ru"/);
      assert.match(support.body, /href="\/privacy"/);
      const privacy = await app!.inject({ url: "/privacy" });
      assert.match(privacy.body, /Конфиденциальность в Matori/);
      assert.match(privacy.body, /href="\/support"/);
      const script = await app!.inject({ url: "/account-action.js" });
      assert.equal(script.statusCode, 200);
      assert.match(script.body, /iborcuha:\/\//);
      assert.doesNotMatch(String(script.headers["content-security-policy"]), /img-src|font-src/);

      for (const [file, type] of [
        ["logo-primary.svg", "image/svg+xml"],
        ["logo-reverse.svg", "image/svg+xml"],
        ["favicon.ico", "image/x-icon"],
        ["golos-text.woff2", "font/woff2"],
      ]) {
        const response = await app!.inject({ url: `/admin/brand/${file}` });
        assert.equal(response.statusCode, 200);
        assert.equal(response.headers["content-type"], type);
        assert.equal(response.headers["x-content-type-options"], "nosniff");
        assert.ok(response.rawPayload.length > 0);
      }
      for (const url of ["/admin/brand/unknown.svg", "/admin/brand/%2e%2e%2findex.html"]) {
        assert.equal((await app!.inject({ url })).statusCode, 404);
      }
    });

    await t.test("registration links and resends bind to their own attempts", async () => {
      ip++;
      const email = "duplicate-registration@iborcuha.test.invalid";
      const otherPassword = "another-fixture-password-42";
      const first = await http("POST", "/auth/register", {
        email, password, name: "First attempt", isCoach: true,
      });
      const firstLink = await actionToken(email, "/verify");
      const second = await http("POST", "/auth/register", {
        email, password: otherPassword, name: "Second attempt", isCoach: false,
      });
      const secondLink = await actionToken(email, "/verify");
      assert.notEqual(first.registrationAttempt, second.registrationAttempt);
      assert.notEqual(firstLink, secondLink);

      await http("POST", "/auth/resend-verification", { email });
      assert.equal(await delivery.sendOne(), false);
      await http("POST", "/auth/resend-verification", { email, registrationAttempt: first.registrationAttempt });
      const resentFirstLink = await actionToken(email, "/verify");
      await http("POST", "/auth/verify", { token: firstLink }, undefined, {}, 400);
      assert.notEqual(resentFirstLink, secondLink);

      const missing = await http("POST", "/auth/verify", { token: resentFirstLink }, undefined, {}, 428);
      assert.equal(missing.error.code, "VERIFICATION_PROOF_REQUIRED");
      assert.match(missing.error.message, /Откройте ссылку в Matori/);
      const wrongAttempt = await http("POST", "/auth/verify", {
        token: resentFirstLink, registrationAttempt: second.registrationAttempt,
      }, undefined, {}, 403);
      assert.equal(wrongAttempt.error.code, "VERIFICATION_ATTEMPT_MISMATCH");
      const wrongPassword = await http("POST", "/auth/verify", {
        token: resentFirstLink, registrationAttempt: second.registrationAttempt, password: otherPassword,
      }, undefined, {}, 403);
      assert.equal(wrongPassword.error.code, "INVALID_VERIFICATION_PASSWORD");
      const attempts = await one(db, `SELECT count(*)::int AS count FROM auth_tokens
        WHERE purpose='verify' AND used_at IS NULL`);
      assert.equal(attempts?.count, 2);
      assert.deepEqual(await http("POST", "/auth/verify", {
        token: secondLink, registrationAttempt: first.registrationAttempt, password: otherPassword,
      }), { ok: true, email });
      await http("POST", "/auth/verify", { token: resentFirstLink }, undefined, {}, 400);
      await http("POST", "/auth/resend-verification", { email, registrationAttempt: first.registrationAttempt });
      assert.equal(await delivery.sendOne(), false);
      await http("POST", "/auth/login", { email, password }, undefined, {}, 401);
      const authenticated = await http("POST", "/auth/login", { email, password: otherPassword });
      assert.equal(authenticated.user.name, "Second attempt");
      assert.equal(authenticated.user.isCoach, false);
      await http("POST", "/auth/register", { email, password, name: "Third attempt", isCoach: true });
      assert.equal(await delivery.sendOne(), false);
      await http("POST", "/auth/login", { email, password }, undefined, {}, 401);
    });

    await t.test("password guesses are rate limited per link across IPs", async () => {
      ip++;
      const email = "verification-rate@iborcuha.test.invalid";
      const registration = await http("POST", "/auth/register", {
        email, password, name: "Rate fixture", isCoach: false,
      });
      const token = await actionToken(email, "/verify");
      for (let count = 0; count < 8; count++) {
        ip++;
        const response = await http("POST", "/auth/verify", { token, password: "wrong-password" }, undefined, {}, 403);
        assert.equal(response.error.code, "INVALID_VERIFICATION_PASSWORD");
      }
      ip++;
      const blocked = await http("POST", "/auth/verify", { token, password }, undefined, {}, 429);
      assert.equal(blocked.error.code, "RATE_LIMITED");
      assert.deepEqual(await http("POST", "/auth/verify", { token, registrationAttempt: registration.registrationAttempt }),
        { ok: true, email });
    });

    const owner = await createAccount("Owner");
    const coach = await createAccount("Coach", true);
    const coach2 = await createAccount("Coach2", true);
    const athlete = await createAccount("Athlete");
    const outsider = await createAccount("Outsider");
    const ap = athlete.accessToken;
    const cp = coach.accessToken;
    const cp2 = coach2.accessToken;
    const op = outsider.accessToken;
    const groupInput = { name: "Юниоры", sport: "БЖЖ", location: "Зал 2", scheduleText: "Суббота 20:00" };
    const group = await http("POST", "/groups", groupInput, cp);
    const group2 = await http("POST", "/groups", { ...groupInput, name: "Другая команда" }, cp2);
    const hiddenGroup = await http("POST", "/groups", { ...groupInput, name: "Другая группа" }, cp);
    const invite = await http("POST", "/invitations", { groupId: group.id }, cp);
    const invite2 = await http("POST", "/invitations", { groupId: group2.id }, cp2);

    await t.test("identity and scoped groups", async () => {
      await http("POST", "/connections/join", { code: invite.code }, cp, {}, 403);
      await http("POST", "/connections/join", { code: invite.code, athleteId: outsider.user.id }, ap);
      await http("POST", "/connections/join", { code: invite2.code }, ap);
      assert.equal((await http("GET", "/connections", undefined, ap)).items.length, 2);
      assert.equal((await http("GET", "/connections", undefined, op)).items.length, 0);
      assert.equal((await http("GET", "/groups?role=athlete", undefined, ap)).items.length, 2);
      assert.equal((await http("GET", "/groups?role=coach", undefined, cp)).items.length, 2);
      await http("GET", "/groups?role=coach", undefined, ap, {}, 403);
      await http("PATCH", `/groups/${group.id}`, { name: "Чужая группа" }, cp2, {}, 404);
      await http("GET", `/athletes?groupId=${group.id}`, undefined, cp2, {}, 404);
      await http("PUT", `/groups/${group.id}/members/${outsider.user.id}`, undefined, cp, {}, 404);
      const inviteToRevoke = await http("POST", "/invitations", {}, cp);
      await http("DELETE", `/invitations/${inviteToRevoke.code}`, undefined, cp);
      await http("POST", "/connections/join", { code: inviteToRevoke.code }, op, {}, 400);
      await http("PATCH", "/me", { phone: "+79990000100", isSuperadmin: true }, ap);
      const profile = await http("GET", "/me", undefined, ap);
      assert.equal(profile.phone, "+79990000100");
      assert.equal(profile.isSuperadmin, false);
    });

    const visit = { athleteId: athlete.user.id, title: "Три посещения", type: "visits", priceMinor: 120000,
      startsOn: "2026-03-16", visitsTotal: 3, paymentAmountMinor: 120000 };
    let generic: { id: string };
    let trainingPlan: { id: string };
    await t.test("atomic idempotent finance", async () => {
      const key = randomUUID();
      const responses = await Promise.all(Array.from({ length: 8 }, () =>
        http("POST", "/memberships", visit, cp, { "idempotency-key": key })));
      generic = responses[0];
      assert.ok(responses.every(response => response.id === generic.id));
      assert.equal((await http("GET", "/payments?role=coach", undefined, cp)).items.length, 1);
      await http("POST", "/memberships", { ...visit, title: "Другое" }, cp, { "idempotency-key": key }, 409);
      trainingPlan = await http("POST", "/memberships", { ...visit, groupId: group.id, visitsTotal: 1 }, cp,
        { "idempotency-key": randomUUID() });
      const receiptInput = { membershipId: trainingPlan.id, amountMinor: 500, paidAt: timestamp(15, 21), note: "Доплата" };
      await http("POST", "/payments", receiptInput, cp2, { "idempotency-key": randomUUID() }, 404);
      const paymentKey = randomUUID();
      const [a, b] = await Promise.all(Array.from({ length: 2 }, () =>
        http("POST", "/payments", receiptInput, cp, { "idempotency-key": paymentKey })));
      assert.equal(a.id, b.id);
      assert.equal((await http("GET", "/payments?role=athlete", undefined, ap)).items.length, 3);
      assert.equal((await http("GET", "/payments?role=coach", undefined, cp2)).items.length, 0);
    });

    let session: { id: string };
    const training = { groupId: group.id, startsAt: timestamp(15, 21), endsAt: timestamp(15, 22), location: "Зал 2" };
    await t.test("concurrent QR and manual marks, scoped eligibility, exact refunds", async () => {
      session = await http("POST", "/sessions", training, cp);
      const second = await http("POST", "/sessions", { ...training, startsAt: timestamp(16, 20), endsAt: timestamp(16, 21) }, cp);
      const row = `/sessions/${session.id}/attendance/${athlete.user.id}`;
      const qr = await http("POST", `/sessions/${session.id}/qr`, undefined, cp);
      await http("GET", `/sessions/${session.id}/attendance`, undefined, cp2, {}, 404);
      await http("POST", "/attendance/check-in", { token: qr.token }, op, {}, 404);
      await http("POST", "/attendance/check-in", { token: qr.token }, cp, {}, 403);
      await http("POST", "/attendance/check-in", { token: `${qr.token}x` }, ap, {}, 400);
      const old = `attendance-v1.${session.id}.${Math.floor(Date.now()/1000)-1}`;
      await http("POST", "/attendance/check-in", { token: `${old}.${hmac(config.secret, old)}` }, ap, {}, 400);
      await Promise.all([
        ...Array.from({ length: 6 }, () => http("POST", "/attendance/check-in", { token: qr.token }, ap)),
        ...Array.from({ length: 6 }, () => http("PUT", row, { present: true }, cp)),
      ]);
      let plans = (await http("GET", "/memberships", undefined, ap)).items;
      assert.equal(plans.find((m: { id: string }) => m.id === trainingPlan.id).visitsRemaining, 0, "Moscow local date is March 16");
      assert.equal(plans.find((m: { id: string }) => m.id === generic.id).visitsRemaining, 3);
      const later = await http("PUT", `/sessions/${second.id}/attendance/${athlete.user.id}`, { present: true }, cp);
      assert.equal(later.remainingVisits, 2);
      await Promise.all(Array.from({ length: 5 }, () => http("PUT", row, { present: false }, cp)));
      plans = (await http("GET", "/memberships", undefined, ap)).items;
      assert.equal(plans.find((m: { id: string }) => m.id === trainingPlan.id).visitsRemaining, 1);
      assert.equal(plans.find((m: { id: string }) => m.id === generic.id).visitsRemaining, 2);
      await http("PUT", row, { present: true }, cp);
      const cancelled = await http("PATCH", `/sessions/${session.id}`, { status: "cancelled" }, cp);
      assert.equal(cancelled.attendanceCount, 0);
      await http("POST", "/attendance/check-in", { token: qr.token }, ap, {}, 409);
      const ledger = await db.query("SELECT delta FROM visit_ledger WHERE session_id=$1 ORDER BY id", [session.id]);
      assert.deepEqual(ledger.rows.map(e => e.delta), [-1, 1, -1, 1]);

      const period = { athleteId: athlete.user.id, title: "Март", type: "period", priceMinor: 1,
        startsOn: "2026-03-16", endsOn: "2026-03-31", paymentAmountMinor: 0 };
      await http("POST", "/memberships", period, cp, { "idempotency-key": randomUUID() });
      const third = await http("POST", "/sessions", { ...training, startsAt: timestamp(17, 20), endsAt: timestamp(17, 21) }, cp);
      const mark = await http("PUT", `/sessions/${third.id}/attendance/${athlete.user.id}`, { present: true }, cp);
      assert.equal(mark.accounting, "period");
      const uncovered = await http("POST", "/sessions", { ...training, startsAt: timestamp(14, 20), endsAt: timestamp(14, 21) }, cp);
      const unpaid = await http("PUT", `/sessions/${uncovered.id}/attendance/${athlete.user.id}`, { present: true }, cp);
      assert.equal(unpaid.accounting, "uncharged");

      await http("POST", "/connections/join", { code: invite2.code }, op);
      const tiny = await http("POST", "/memberships", {
        ...visit, athleteId: outsider.user.id, groupId: group2.id, visitsTotal: 1,
      }, cp2, { "idempotency-key": randomUUID() });
      const scheduled = await Promise.all([18, 19].map(day => http("POST", "/sessions", {
        ...training, groupId: group2.id, startsAt: timestamp(day, 20), endsAt: timestamp(day, 21),
      }, cp2)));
      const marks = await Promise.all(scheduled.map(item =>
        http("PUT", `/sessions/${item.id}/attendance/${outsider.user.id}`, { present: true }, cp2)));
      assert.deepEqual(marks.map(mark => mark.accounting).sort(), ["uncharged", "visit"]);
      assert.equal((await http("GET", "/memberships", undefined, op)).items.find((m: { id: string }) =>
        m.id === tiny.id).visitsRemaining, 0);
    });

    await t.test("content, progress, notification preference and revoked relationships", async () => {
      const deviceToken = "ab".repeat(32);
      await http("PUT", "/devices", { token: deviceToken, environment: "sandbox" }, ap);
      const material = { title: "Проход в ноги", url: "https://youtu.be/abcdefghijk", category: "Техника", groupIds: [group.id] };
      const entry = await http("POST", "/materials", material, cp);
      await http("POST", "/materials", { ...material, groupIds: [group2.id] }, cp, {}, 404);
      await http("POST", "/materials", { ...material, url: "https://youtube.com.evil.invalid/test" }, cp, {}, 400);
      await http("PATCH", `/materials/${entry.id}`, { title: "Чужой материал" }, cp2, {}, 404);
      await http("POST", "/materials", { ...material, groupIds: [hiddenGroup.id] }, cp);
      assert.equal((await http("GET", "/materials", undefined, ap)).items.length, 1);
      assert.equal((await http("GET", "/materials", undefined, op)).items.length, 0);
      const announcement = await http("POST", "/announcements", { title: "Новости", body: "Тренировка завтра", groupIds: [group.id] }, cp);
      await http("POST", `/announcements/${announcement.id}/read`, {}, op, {}, 404);
      await http("POST", `/announcements/${announcement.id}/read`, {}, ap);
      assert.ok((await http("GET", "/announcements", undefined, ap)).items[0].readAt);
      assert.equal(await delivery.sendOne(), true);
      assert.ok(deliveryCodes.includes("apns_not_configured"));
      assert.deepEqual(await one(db, "SELECT payload->>'body' AS body FROM delivery_outbox WHERE payload->>'resourceId'=$1",
        [announcement.id]), { body: "Откройте Matori, чтобы прочитать" });
      await http("PATCH", "/notification-settings", { announcements: false }, ap);
      const silent = await http("POST", "/announcements", { title: "Без push", body: "Сообщение", groupIds: [] }, cp);
      assert.equal(await one(db, "SELECT 1 FROM delivery_outbox WHERE payload->>'resourceId'=$1", [silent.id]), undefined);
      const progress = await http("POST", "/progress", { kind: "weight", value: "68,7", occurredOn: "2026-03-16", note: "" }, ap);
      assert.equal(progress.value, "68.7");
      assert.equal((await http("GET", "/progress", undefined, cp)).items.length, 0);
      await http("DELETE", `/progress/${progress.id}`, undefined, cp, {}, 404);
      assert.equal((await http("GET", "/athletes", undefined, cp)).items[0].weight, undefined);
      await http("DELETE", `/connections/${coach.user.id}`, undefined, ap);
      assert.equal((await http("GET", "/materials", undefined, ap)).items.length, 0);
      assert.equal((await http("GET", "/announcements", undefined, ap)).items.length, 0);
      assert.equal((await http("GET", "/connections", undefined, ap)).items.length, 1);
      assert.equal((await http("GET", "/progress", undefined, ap)).items.length, 1);
      assert.equal((await http("GET", "/payments", undefined, ap)).items.length, 4);
      const history = await http("GET", "/sessions?from=2026-03-14T00:00:00Z&to=2026-03-18T00:00:00Z", undefined, ap);
      assert.ok(history.items.some((item: { isPresent: boolean }) => item.isPresent));
    });

    await t.test("refresh replay, single-use reset and session-bound devices", async () => {
      const next = await http("POST", "/auth/refresh", { refreshToken: athlete.refreshToken });
      await http("GET", "/me", undefined, ap, {}, 401);
      await http("POST", "/auth/refresh", { refreshToken: athlete.refreshToken }, undefined, {}, 401);
      await http("GET", "/me", undefined, next.accessToken, {}, 401);
      assert.equal(await one(db, "SELECT 1 FROM devices WHERE account_id=$1", [athlete.user.id]), undefined);
      const { email } = outsider.user;
      await http("POST", "/auth/forgot-password", { email });
      const token = await actionToken(email, "/reset-password");
      const changed = "new-fixture-password-123";
      await http("POST", "/auth/reset-password", { token, password: changed });
      await http("POST", "/auth/reset-password", { token, password: changed }, undefined, {}, 400);
      await http("POST", "/auth/refresh", { refreshToken: outsider.refreshToken }, undefined, {}, 401);
      await http("POST", "/auth/login", { email, password }, undefined, {}, 401);
      const fresh = await http("POST", "/auth/login", { email, password: changed });
      await http("PUT", "/devices", { token: "cd".repeat(32), environment: "production" }, fresh.accessToken);
      await http("POST", "/auth/logout", { refreshToken: fresh.refreshToken });
      assert.equal(await one(db, "SELECT 1 FROM devices WHERE account_id=$1", [outsider.user.id]), undefined);
      await http("GET", "/me", undefined, fresh.accessToken, {}, 401);
    });

    await t.test("owner-only secure cookie, CSRF, audit and account tombstone", async ownerTest => {
      const agent = app!;
      const origin = config.publicOrigin.origin;
      await db.query("UPDATE accounts SET is_superadmin=true WHERE id=$1", [owner.user.id]);
      const production = await buildApp({ ...config, environment: "production" }, db);
      try {
        const response = await production.inject({ method: "POST", url: "/api/v1/auth/register",
          payload: { email: "never-sent@example.invalid", password, name: "Fixture", isCoach: false } });
        assert.equal(response.statusCode, 503);
        assert.equal(response.json().error.code, "EMAIL_DELIVERY_UNAVAILABLE");
        assert.equal(await one(db, "SELECT 1 FROM accounts WHERE email='never-sent@example.invalid'"), undefined);
      } finally {
        await production.close();
      }
      const anonymous = await agent.inject({ method: "GET", url: "/admin/summary" });
      assert.equal(anonymous.statusCode, 401);
      const ordinary = await agent.inject({ method: "POST", url: "/admin/login", headers: { origin },
        payload: { email: coach.user.email, password } });
      assert.equal(ordinary.statusCode, 403);
      const login = await agent.inject({ method: "POST", url: "/admin/login", headers: { origin },
        payload: { email: owner.user.email, password } });
      assert.equal(login.statusCode, 200);
      const cookieHeader = String(login.headers["set-cookie"]);
      assert.match(cookieHeader, /__Host-iborcuha_admin=.*HttpOnly; Secure; SameSite=Strict/);
      const cookie = cookieHeader.split(";")[0];
      const csrf = login.json().csrfToken;
      await ownerTest.test("owner-only club lifecycle preserves independent coach data", async () => {
        const headers = { cookie, origin, "x-csrf-token": csrf };
        const clubAthleteAccess = (await http("POST", "/auth/login", {
          email: outsider.user.email, password: "new-fixture-password-123",
        })).accessToken;
        async function clubRequest(method: InjectOptions["method"], route: string, payload?: object, expected = 200) {
          const response = await agent.inject({ method, url: `/admin/clubs${route}`, headers, payload });
          assert.equal(response.statusCode, expected, response.statusCode >= 400 ? response.body : "");
          return response.json();
        }
        const unauthorized = await agent.inject({ method: "GET", url: "/admin/clubs",
          headers: { authorization: `Bearer ${cp2}` } });
        assert.equal(unauthorized.statusCode, 401);
        const noCSRF = await agent.inject({ method: "POST", url: "/admin/clubs", headers: { cookie, origin },
          payload: { name: "Открытый клуб", city: "Москва" } });
        assert.equal(noCSRF.statusCode, 403);
        const club = await clubRequest("POST", "", { name: "Борцовский клуб", city: "Москва" });
        assert.equal(club.coachCount, 0);
        const edited = await clubRequest("PATCH", `/${club.id}`, { city: "Казань" });
        assert.equal(edited.city, "Казань");
        await clubRequest("PUT", `/${club.id}/coaches`, { email: athlete.user.email }, 400);
        await clubRequest("PUT", `/${club.id}/coaches`, { email: coach2.user.email });
        await clubRequest("PUT", `/${club.id}/coaches`, { email: coach2.user.email });
        const roster = await clubRequest("GET", `/${club.id}/coaches?limit=1`);
        assert.deepEqual(roster.items.map((item: { id: string }) => item.id), [coach2.user.id]);
        const page = await clubRequest("GET", "?limit=1");
        assert.equal(page.items[0].coachCount, 1);
        assert.equal((await http("GET", "/connections", undefined, clubAthleteAccess)).items[0].clubName, "Борцовский клуб");
        const rejoined = await http("POST", "/connections/join", { code: invite2.code },
          (await http("POST", "/auth/login", { email: athlete.user.email, password })).accessToken);
        assert.equal(rejoined.clubName, "Борцовский клуб");
        assert.equal((await http("GET", "/connections", undefined, cp)).items.length, 0);
        await clubRequest("DELETE", `/${club.id}/coaches/${coach2.user.id}`);
        assert.equal((await http("GET", "/connections", undefined, clubAthleteAccess)).items[0].clubName, null);

        const other = await clubRequest("POST", "", { name: "Второй клуб", city: "Москва" });
        await clubRequest("PUT", `/${club.id}/coaches`, { email: coach2.user.email });
        await clubRequest("PUT", `/${other.id}/coaches`, { email: coach2.user.email });
        const moved = (await clubRequest("GET", "")).items;
        assert.equal(moved.find((entry: { id: string }) => entry.id === club.id).coachCount, 0);
        assert.equal(moved.find((entry: { id: string }) => entry.id === other.id).coachCount, 1);
        await clubRequest("DELETE", `/${other.id}`);
        await clubRequest("DELETE", `/${other.id}`);
        await clubRequest("PUT", `/${other.id}/coaches`, { email: coach2.user.email }, 409);
        const archived = (await clubRequest("GET", "")).items.find((entry: { id: string }) => entry.id === other.id);
        assert.ok(archived.archivedAt);
        assert.equal((await http("GET", "/connections", undefined, clubAthleteAccess)).items[0].clubName, null);
        assert.equal((await http("GET", "/me", undefined, cp2)).id, coach2.user.id);
        assert.equal((await http("GET", "/groups?role=coach", undefined, cp2)).items[0].id, group2.id);
        assert.equal((await http("GET", "/payments?role=coach", undefined, cp2)).items.length, 1);
        const audit = await agent.inject({ method: "GET", url: "/admin/audit", headers });
        const archivedEvent = audit.json().items.find((entry: { action: string }) => entry.action === "club_archived");
        assert.equal(archivedEvent.clubName, "Второй клуб");
      });
      const users = await agent.inject({ method: "GET", url: "/admin/users?search=coach&limit=1", headers: { cookie } });
      assert.equal(users.statusCode, 200);
      assert.equal(users.json().hasMore, true);
      const url = `/admin/users/${coach.user.id}`;
      const invalid = await agent.inject({ method: "PATCH", url, headers: { cookie, origin }, payload: { disabled: true } });
      assert.equal(invalid.statusCode, 403);
      const headers = { cookie, origin, "x-csrf-token": csrf };
      const disabled = await agent.inject({ method: "PATCH", url, headers, payload: { disabled: true } });
      assert.equal(disabled.statusCode, 200);
      await http("GET", "/me", undefined, cp, {}, 401);
      await http("POST", "/auth/refresh", { refreshToken: coach.refreshToken }, undefined, {}, 401);
      const enabled = await agent.inject({ method: "PATCH", url, headers, payload: { disabled: false } });
      assert.equal(enabled.statusCode, 200);
      const audit = await agent.inject({ method: "GET", url: "/admin/audit", headers: { cookie } });
      assert.equal(audit.json().items[0].action, "account_enabled");
      const loginAgain = await http("POST", "/auth/login", { email: athlete.user.email, password });
      await http("DELETE", "/me", { password: "wrong" }, loginAgain.accessToken, {}, 403);
      const previousTombstoneEmail = `${athlete.user.id}@deleted.invalid`;
      await http("POST", "/auth/register", { email: previousTombstoneEmail, name: "Sentinel", password, isCoach: false });
      await http("DELETE", "/me", { password }, loginAgain.accessToken);
      await http("GET", "/me", undefined, loginAgain.accessToken, {}, 401);
      const deleted = await one(db, "SELECT name,email FROM accounts WHERE id=$1", [athlete.user.id]);
      assert.deepEqual(deleted, { name: "Удалённый аккаунт", email: null });
      assert.ok(await one(db, "SELECT id FROM accounts WHERE email=$1", [previousTombstoneEmail]));
      assert.equal((await one(db, "SELECT count(*)::int AS count FROM payments WHERE athlete_id=$1", [athlete.user.id]))?.count, 4);
    });
  } finally {
    await app?.close();
    await db.end();
    await management.query(`DROP SCHEMA "${schema}" CASCADE`);
    await management.end();
    await rm(mailDirectory, { recursive: true, force: true });
  }
});
