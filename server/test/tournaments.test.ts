import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { test } from "node:test";
import type { FastifyInstance } from "fastify";
import { buildApp } from "../src/app.js";
import { passwordHash } from "../src/crypto.js";
import { createPool, one } from "../src/db.js";
import { migrate } from "../src/migrations.js";
import { createTournamentPageReader, TournamentFetchError } from "../src/tournament-fetch.js";
import { parseACBJJPage, parseShakaPage } from "../src/tournament-promoters.js";
import { tournamentSources } from "../src/tournament-sources.js";
import type { TournamentCandidate, TournamentPage, TournamentSource } from "../src/tournament-types.js";
import { synchronizeTournaments } from "../src/tournaments.js";

const acbjjCard = (id: string, key: string, title: string, dates: string) => `<article class="evt">
  <a class="evt-link" href="https://acbjj.smoothcomp.com/en/event/${id}/schedule">
    <img alt="${title} · Hamdan Sports Complex">
    <span class="evt-date">${dates}</span><h3 class="evt-name">${title}</h3><p class="evt-format">GI · NO-GI</p>
  </a><a class="schedule-guide-link" href="athletes/?event=${key}#schedule">Athlete guide</a></article>`;

test("ACBJJ imports the two athlete events and skips the ticket show", () => {
  const html = `<section><p class="fight-date"><span data-i18n="city">Dubai</span><time datetime="2026-12-20">20 December</time></p>
    <a class="fight-venue">Hamdan Sports Complex ↗</a><a class="fight-tickets">ACBJJ 24</a></section>
  <section class="fight-program"><div class="program-events">
    ${acbjjCard("36388", "world", "WORLD OPEN CHAMPIONSHIP", "11–14 DECEMBER 2026")}
    ${acbjjCard("36389", "supercup", "WORLD SUPER CUP", "13–15 DECEMBER 2026")}
  </div></section>`;
  const { items } = parseACBJJPage(html);
  assert.deepEqual(items.map(item => [item.sourceKey, item.startsOn, item.endsOn, item.sports]), [
    ["36388", "2026-12-11", "2026-12-14", ["bjj"]], ["36389", "2026-12-13", "2026-12-15", ["bjj"]],
  ]);
  assert.ok(items.every(item => item.location === "Dubai, Hamdan Sports Complex" && item.sourceURL.startsWith("https://acbjj.com/athletes/")));
  assert.throws(() => parseACBJJPage(html.replace("13–15 DECEMBER 2026", "TBD")), /Incomplete/);
});

test("Shaka recognizes supported matches, fact fields and explicit cancellations", () => {
  const card = (id: number, title: string, day: string) => `<article class="card"><h6 class="card-title"><a href="/event/${id}">${title}</a></h6>
    <div class="card-date"><span>${day}</span></div><div class="card-adress"><a href="https://yandex.ru/maps/?text=Омск">г. Омск &amp; область</a></div></article>`;
  const html = `<h1 class="section-title">BJJ / Grappling / Wrestling</h1><main class="card-list">${card(1, "Турнир по бразильскому джиу-джитсу", "31 декабря 2026 – 2 января 2027")}
    ${card(2, "Кубок по грэпплингу UWW", "12 Декабря 2026")}${card(3, "Первенство по самбо", "ОТМЕНА ТУРНИРА")}
    ${card(4, "MMA + BJJ", "12 декабря 2026")}${card(5, "BJJ Open Mat", "13 декабря 2026")}
    ${card(6, "Соревнования по дзюдо", "1 мая")}${card(7, "AJP TOUR MOSCOW FESTIVAL - GI", "19 декабря 2026")}
    ${card(8, "ADCC Rostov Open 2026", "12 Декабря 2026")}
    <article class="card"><h6 class="card-title"><a href="/add">Разместить турнир</a></h6></article></main>`;
  const page = parseShakaPage(html);
  assert.deepEqual(page.cancelledKeys, ["3"]);
  assert.deepEqual(page.items.map(({ sourceKey, startsOn, endsOn, sports }) => [sourceKey, startsOn, endsOn, sports]), [
    ["1", "2026-12-31", "2027-01-02", ["bjj"]], ["2", "2026-12-12", null, ["grappling"]],
    ["7", "2026-12-19", null, ["bjj"]], ["8", "2026-12-12", null, ["grappling"]],
  ]);
  assert.ok(page.items.every(item => item.location === "г. Омск & область"));
  assert.throws(() => parseShakaPage("<main>Service unavailable</main>"), /Unrecognized/);
});

test("source fetch honors robots and bounds redirects, responses and retries", async () => {
  const origin = "https://calendar.test.invalid";
  const calls: string[] = [];
  const request: typeof fetch = async input => {
    const url = new URL(String(input));
    calls.push(url.href);
    if (url.pathname === "/robots.txt") return new Response("User-agent: *\nDisallow: /hidden\n");
    if (url.pathname === "/redirect") return new Response(null, { status: 302, headers: { location: `${origin}/hidden` } });
    if (url.pathname === "/foreign") return new Response(null, { status: 302, headers: { location: "https://other.invalid/private" } });
    if (url.pathname === "/big") return new Response("x", { headers: { "content-type": "text/html", "content-length": "2500001" } });
    return new Response(null, { status: 429, headers: { "retry-after": "9000" } });
  };
  const read = createTournamentPageReader(origin, AbortSignal.timeout(10_000), request);
  await assert.rejects(read(`${origin}/redirect`), /Source blocks this calendar path/);
  await assert.rejects(read(`${origin}/foreign`), /Unexpected source origin/);
  await assert.rejects(read(`${origin}/big`), /Response too large/);
  await assert.rejects(read(`${origin}/rate`), (error: unknown) => error instanceof TournamentFetchError && error.retryAfterSeconds === 9000);
  assert.deepEqual(calls, ["/robots.txt", "/redirect", "/foreign", "/big", "/rate"].map(path => `${origin}${path}`));
});

test("the Sambo source follows pages across a year boundary and reports pagination limits", async () => {
  const source = tournamentSources.find(source => source.id === "sambo-russia")!;
  const fetched: string[] = [];
  const contents = (max: number) => async (raw: string) => {
    const url = new URL(raw);
    const month = url.searchParams.get("event-month");
    const season = url.searchParams.get("event-season");
    fetched.push(`${season}-${month}`);
    const page = Number(url.pathname.match(/\/page\/(\d+)/)?.[1] ?? "1");
    const next = month === "december" && page < max ? `<link rel="next" href="/events/page/${page + 1}/${url.search}">` : "";
    const row = month === "december" ? `<li class="sm-eventcard"><div class="sm-evdate"><time datetime="2026-12-30">
      <span class="sm-evdate__days">30</span><span class="sm-evdate__month">12.2026</span></time></div>
      <h2 class="sm-eventcard__title"><a class="sm-eventcard__link" href="/events/cup-${page}/">Кубок ${page}</a></h2></li>` :
      '<p class="sm-results-empty">Нет таких мероприятий!</p>';
    return `<html><head>${next}</head><body><section data-sm-results-area><p data-sm-found>Найдено: ${month === "december" ? max : 0} событий</p>
      <div data-sm-results>${row}</div></section></body></html>`;
  };
  const page = await source.load(contents(4), "2026-12-12");
  assert.equal(page.items.length, 4);
  assert.deepEqual(fetched, [...Array<string>(4).fill("2026-december"), "2027-january", "2027-february"]);
  await assert.rejects(source.load(contents(9), "2026-12-12"), /Sambo calendar exceeds the monthly page limit/);
});

test("PostgreSQL tournament sync retains the last valid data and serves a filtered authenticated feed", async () => {
  const url = new URL(process.env.TEST_DATABASE_URL ?? "postgres://localhost/missing");
  assert.match(url.pathname, /_test$/, "Set TEST_DATABASE_URL to a dedicated database ending in _test");
  const management = createPool(url.href);
  const schema = `test_${randomUUID().replaceAll("-", "")}`;
  await management.query(`CREATE SCHEMA "${schema}"`);
  url.searchParams.set("options", `-c search_path=${schema}`);
  const db = createPool(url.href);
  let app: FastifyInstance | undefined;
  const timezone = "Europe/Moscow";
  try {
    await migrate(db);
    app = await buildApp({ databaseUrl: url.href, environment: "test", secret: randomBytes(32),
      host: "127.0.0.1", port: 0, businessTimeZone: timezone, publicOrigin: new URL("https://example.invalid") }, db);
    const endpoint = "/api/v1/tournaments";
    assert.equal((await app.inject({ url: endpoint })).statusCode, 401);
    const password = "calendar-test-password";
    await db.query(`INSERT INTO accounts (email,password_hash,name,is_coach,verified_at) VALUES
      ('athlete@fixture.invalid',$1,'Athlete',false,now()),('coach@fixture.invalid',$1,'Coach',true,now())`, [await passwordHash(password)]);
    const tokens = await Promise.all(["athlete", "coach"].map(async role => {
      const login = await app!.inject({ method: "POST", url: "/api/v1/auth/login", payload: { email: `${role}@fixture.invalid`, password } });
      assert.equal(login.statusCode, 200);
      return login.json().accessToken as string;
    }));
    async function read(access = tokens[0]!) {
      const response = await app!.inject({ url: endpoint, headers: { authorization: `Bearer ${access}` } });
      assert.equal(response.statusCode, 200, response.body);
      return response.json();
    }
    const initial = await read();
    assert.equal(initial.sources.length, 4);
    assert.ok(initial.sources.every((status: { lastUpdatedAt: string | null; isStale: boolean }) => status.lastUpdatedAt === null && status.isStale));
    assert.deepEqual(initial.items, []);

    const { yesterday, today } = (await one<{ yesterday: string; today: string }>(db, `SELECT local_day::text AS today,
      (local_day-1)::text AS yesterday FROM (SELECT (now() AT TIME ZONE $1::text)::date AS local_day) d`, [timezone]))!;
    const item: TournamentCandidate = { sourceKey: "fixture-one", title: "Fixtures Open", sports: ["bjj"], startsOn: yesterday,
      endsOn: today, location: "Москва", sourceURL: "https://acbjj.com/athletes/?event=fixtures&utm_source=ignore", organizer: null };
    const singleDay = { ...item, sourceKey: "fixture-ended", title: "Already ended", endsOn: null };
    let page: TournamentPage = { items: [item, item, singleDay] };
    let attempts = 0;
    const source: TournamentSource = { id: "acbjj", name: "ACBJJ", entryURL: "https://acbjj.com/", linkHosts: ["acbjj.com"],
      async load() { attempts++; return page; } };
    const options = { timezone, signal: AbortSignal.timeout(20_000), sources: [source] };
    await Promise.all([synchronizeTournaments(db, options), synchronizeTournaments(db, options)]);
    assert.equal(attempts, 1);
    const first = await read();
    assert.deepEqual(await read(tokens[1]!), first);
    assert.equal(first.items.length, 1);
    assert.equal(first.items[0].endsOn, today);
    assert.equal(first.items[0].sourceURL, "https://acbjj.com/athletes/?event=fixtures");
    const status = (result: typeof first) => result.sources.find((value: { id: string }) => value.id === "acbjj");
    assert.equal(status(first).isStale, false);

    // The same listing under an independently configured source is only deduplicated when its public link and facts agree.
    const mirror = { ...source, id: "shaka", name: "Mirror fixture", load: async () => ({ items: [
      { ...item, sourceKey: "mirror-key" }, { ...item, sourceKey: "similar-key", sourceURL: "https://acbjj.com/athletes/?event=another" },
    ] }) };
    await synchronizeTournaments(db, { ...options, sources: [mirror] });
    const withMirror = await read();
    assert.equal(withMirror.items.length, 2);
    assert.ok(withMirror.items.some((value: { id: string }) => value.id === first.items[0].id));

    const retry = () => db.query("UPDATE tournament_sources SET next_attempt_at=now() WHERE id='acbjj'");
    await retry(); page = { items: [] };
    await synchronizeTournaments(db, options);
    const empty = await read();
    assert.equal(status(empty).isStale, true);
    assert.equal(status(empty).lastUpdatedAt, status(first).lastUpdatedAt);
    assert.deepEqual(empty.items, withMirror.items);
    await retry(); page = { items: [{ ...item, title: "Corrupt", sourceURL: "http://unauthorized.invalid/" }] };
    await synchronizeTournaments(db, options);
    assert.deepEqual((await read()).items, withMirror.items);
    await retry(); page = { items: [{ ...item, title: "Updated title" }] };
    await synchronizeTournaments(db, options);
    const updated = await read();
    assert.equal(status(updated).isStale, false);
    assert.equal(updated.items.find((value: { title: string }) => value.title === "Updated title").id, first.items[0].id);
    assert.equal((await one(db, "SELECT count(*)::int AS count FROM tournaments WHERE source_id='acbjj'"))?.count, 2);
    await retry(); page = { items: [], cancelledKeys: [item.sourceKey] };
    await synchronizeTournaments(db, options);
    assert.ok(!(await read()).items.some((value: { id: string }) => value.id === first.items[0].id));
  } finally {
    await app?.close();
    await db.end();
    await management.query(`DROP SCHEMA "${schema}" CASCADE`);
    await management.end();
  }
});
