import assert from "node:assert/strict";
import { createHash, randomBytes, randomUUID } from "node:crypto";
import { readFile, readdir } from "node:fs/promises";
import { test } from "node:test";
import type { FastifyInstance } from "fastify";
import { buildApp } from "../src/app.js";
import { digest, passwordHash } from "../src/crypto.js";
import { createPool, one } from "../src/db.js";
import { migrate } from "../src/migrations.js";
import { createTournamentPageReader, TournamentFetchError } from "../src/tournament-fetch.js";
import { parseACBJJPage, parseShakaDetail, parseShakaPage } from "../src/tournament-promoters.js";
import { refreshShakaDetail, refreshShakaPoster, shakaPageReader } from "../src/tournament-shaka.js";
import { tournamentSources } from "../src/tournament-sources.js";
import type { TournamentCandidate, TournamentPage, TournamentSource } from "../src/tournament-types.js";
import { synchronizeTournaments } from "../src/tournaments.js";

const acbjjCard = (id: string, key: string, title: string, dates: string) => `<article class="evt">
  <a class="evt-link" href="https://acbjj.smoothcomp.com/en/event/${id}/schedule">
    <div class="evt-media"><img class="evt-img" src="acbjj24/${key}-1080.webp"
      srcset="acbjj24/${key}-640.webp 640w, acbjj24/${key}-1920.webp 1920w, acbjj24/show-1920.webp 1920w"
      alt="${title} · ${dates} · Hamdan Sports Complex"></div>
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
  assert.deepEqual(items.map(item => [item.posterURL, item.posterThumbnailURL]), [
    ["https://acbjj.com/acbjj24/world-1920.webp", "https://acbjj.com/acbjj24/world-1080.webp"],
    ["https://acbjj.com/acbjj24/supercup-1920.webp", "https://acbjj.com/acbjj24/supercup-1080.webp"],
  ]);
  assert.equal(parseACBJJPage(html.replace('alt="WORLD OPEN CHAMPIONSHIP · 11–14 DECEMBER 2026 · Hamdan Sports Complex"',
    'alt="Hamdan Sports Complex"')).items[0]?.posterURL, undefined);
  assert.ok(items.every(item => item.registrationURL === null && item.facts?.some(fact => fact.value === "Gi · No-Gi")));
  const withRegistration = html.replace("/en/event/36388/schedule", "/en/event/36388/registration")
    .replace("<p class=\"evt-format\">GI · NO-GI</p>", '<p class="evt-format">GI · NO-GI</p><span class="evt-cta">Register</span>');
  assert.equal(parseACBJJPage(withRegistration).items[0]?.registrationURL, "https://acbjj.smoothcomp.com/en/event/36388/registration");
  assert.equal(parseACBJJPage(withRegistration.replace("/en/event/36388/registration", "/en/event/36388/schedule")).items[0]?.registrationURL, null);
  assert.throws(() => parseACBJJPage(html.replace('class="evt-date">13–15 DECEMBER 2026', 'class="evt-date">TBD')), /Incomplete/);
});

test("Shaka recognizes supported matches, fact fields and explicit cancellations", () => {
  const card = (id: number, title: string, day: string, art?: string) => `<article class="card"><h6 class="card-title"><a href="/event/${id}">${title}</a></h6>
    ${art ? `<div class="card-thumb"><a href="/event/${id}"><img src="${art}"></a></div>` : ""}
    <div class="card-date"><span>${day}</span></div><div class="card-adress"><a href="https://yandex.ru/maps/?text=Омск">г. Омск &amp; область</a></div></article>`;
  const html = `<h1 class="section-title">BJJ / Grappling / Wrestling</h1><main class="card-list">${card(1, "Турнир по бразильскому джиу-джитсу", "31 декабря 2026 – 2 января 2027")}
    ${card(2, "Кубок по грэпплингу UWW", "12 Декабря 2026", "/images/rsz_1796648131_афиша №2.jpg")}${card(3, "Первенство по самбо", "ОТМЕНА ТУРНИРА")}
    ${card(4, "MMA + BJJ", "12 декабря 2026")}${card(5, "BJJ Open Mat", "13 декабря 2026")}
    ${card(6, "Соревнования по дзюдо", "1 мая")}${card(7, "AJP TOUR MOSCOW FESTIVAL - GI", "19 декабря 2026", "/images/shakasports_wide.jpg")}
    ${card(8, "ADCC Rostov Open 2026", "12 Декабря 2026", "https://shakasports.com.evil.invalid/images/rsz_1796648131_other.jpg")}
    <article class="card"><h6 class="card-title"><a href="/add">Разместить турнир</a></h6></article></main>`;
  const page = parseShakaPage(html);
  assert.deepEqual(page.cancelledKeys, ["3"]);
  assert.deepEqual(page.items.map(({ sourceKey, startsOn, endsOn, sports }) => [sourceKey, startsOn, endsOn, sports]), [
    ["1", "2026-12-31", "2027-01-02", ["bjj"]], ["2", "2026-12-12", null, ["grappling"]],
    ["7", "2026-12-19", null, ["bjj"]], ["8", "2026-12-12", null, ["grappling"]],
  ]);
  assert.equal(page.items.find(item => item.sourceKey === "2")?.posterURL,
    "https://shakasports.com/images/rsz_1796648131_%D0%B0%D1%84%D0%B8%D1%88%D0%B0%20%E2%84%962.jpg");
  assert.ok(page.items.filter(item => ["7", "8"].includes(item.sourceKey)).every(item => item.posterURL === undefined));
  assert.ok(parseShakaPage(html.replace("shakasports_wide.jpg", "rsz_1796648131_афиша №2.jpg")).items.every(item => item.posterURL === undefined));
  assert.ok(page.items.every(item => item.location === "г. Омск & область"));
  assert.throws(() => parseShakaPage("<main>Service unavailable</main>"), /Unrecognized/);
});

test("publisher poster markup keeps the largest advertised version of the same art", () => {
  const shaka = `<h1 class="section-title">BJJ / Grappling / Wrestling</h1><main class="card-list">
    <article class="card"><h6 class="card-title"><a href="/event/2">Кубок по грэпплингу</a></h6>
    <div class="card-date">12 Декабря 2026</div>
    <div class="card-thumb"><a href="./images/1796648131_event.jpg"><picture>
      <source srcset="/images/1796648131_unrelated.webp 3840w">
      <img src="/images/rsz_1796648131_event.jpg" data-original="https://elsewhere.invalid/images/1796648131_event.jpg">
    </picture></a></div></article></main>`;
  const { posterURL, posterThumbnailURL } = parseShakaPage(shaka).items[0]!;
  assert.equal(posterURL, "https://shakasports.com/images/1796648131_event.jpg");
  assert.equal(posterThumbnailURL, "https://shakasports.com/images/rsz_1796648131_event.jpg");

  const acbjj = `<section class="fight-program"><div class="program-events">${acbjjCard("36388", "world",
    "WORLD OPEN CHAMPIONSHIP", "11–14 DECEMBER 2026")}</div></section>`
    .replace('<img class="evt-img"', '<picture><source srcset="acbjj24/world-2160.png 2160w, acbjj24/show-3240.png 3240w"><img class="evt-img"')
    .replace('Hamdan Sports Complex"></div>', 'Hamdan Sports Complex"></picture></div>');
  assert.equal(parseACBJJPage(acbjj).items[0]?.posterURL, "https://acbjj.com/acbjj24/world-2160.png");
  assert.equal(parseACBJJPage(acbjj).items[0]?.posterThumbnailURL, "https://acbjj.com/acbjj24/world-1080.webp");
  assert.equal(parseACBJJPage(acbjj.replace('src="acbjj24/world-1080.webp"', 'src="acbjj24/world-3840.webp"'))
    .items[0]?.posterURL, "https://acbjj.com/acbjj24/world-3840.webp");
});

const shakaEventDetail = (id: string, title: string) => `<a href="/event/${id}/lang/en">English</a>
  <main><h1 class="section-title">${title}</h1><div class="single"><div class="widget info"><ul>
    <li><svg class="s-calendar"></svg>20 Декабря 2090</li><li><svg class="s-user"></svg>Дети и взрослые Gi и No-Gi</li>
    <li><a href="/reg/${id}"><span class="register_btn">Регистрация на турнир</span></a></li></ul></div>
    <div class="section-body">Информация<br>Поздняя регистрация до 17 декабря (взнос 4 000 рублей)<br>
      10:00 — начало соревнований<br>Телефон: +7 999 111-22-33</div></div></main>`;

test("Shaka extracts only public sporting facts and accepts the current official signup link", () => {
  const event = { sourceKey: "2306", title: "Турнир", startsOn: "2090-12-20" };
  const html = shakaEventDetail(event.sourceKey, event.title);
  const detail = parseShakaDetail(html, event);
  assert.equal(detail.registrationURL, "https://shakasports.com/reg/2306");
  assert.equal(detail.registrationEndsOn, "2090-12-17");
  assert.deepEqual(detail.facts, [
    { label: "Формат", value: "Gi · No-Gi" }, { label: "Участники", value: "Дети и взрослые" },
    { label: "Регистрация до", value: "17 декабря" }, { label: "Начало соревнований", value: "10:00" },
  ]);
  assert.equal(parseShakaDetail(html.replace("Информация<br>", "Регистрация закрыта.<br>"), event).registrationURL, null);
  assert.equal(parseShakaDetail(html.replace("/reg/2306", "https://outside.invalid/reg/2306"), event).registrationURL, null);
  assert.throws(() => parseShakaDetail(html, { ...event, startsOn: "2090-12-21" }), /date has changed/);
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
    const dir = new URL("../../migrations/", import.meta.url);
    await db.query(`CREATE TABLE schema_migrations (
      name text PRIMARY KEY, digest text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())`);
    for (const name of (await readdir(dir)).filter(name => /^00[1-7]_.*\.sql$/.test(name)).sort()) {
      const sql = await readFile(new URL(name, dir), "utf8");
      await db.query(sql);
      await db.query("INSERT INTO schema_migrations (name,digest) VALUES ($1,$2)", [name, digest(sql)]);
    }
    const legacyPoster = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLrtAAAAABJRU5ErkJggg==", "base64");
    const legacyID = `shaka:${digest("legacy")}`;
    const legacySource = "https://shakasports.com/images/rsz_1796648131_legacy.png";
    // Reuse the INSERT and conflict target issued by the deployed 007 worker.
    const saveLegacy = (version: string, content: Buffer) => db.query(`INSERT INTO tournament_poster_cache
      (tournament_id,source_url,version,content_type,content) VALUES ($1,$2,$3,'image/png',$4)
      ON CONFLICT (tournament_id) DO UPDATE SET source_url=EXCLUDED.source_url,version=EXCLUDED.version,
        content_type=EXCLUDED.content_type,content=EXCLUDED.content`, [legacyID, legacySource, version, content]);
    const version = createHash("sha256").update(legacyPoster).digest("hex");
    await db.query(`INSERT INTO tournaments (id,source_id,source_key,title,sports,starts_on,source_url,poster_url)
      VALUES ($1,'shaka','555','Migration fixture',ARRAY['bjj'],'2090-12-20','https://shakasports.com/event/555',$2)`,
    [legacyID, legacySource]);
    await saveLegacy(version, legacyPoster);
    await migrate(db);
    await saveLegacy(randomBytes(32).toString("hex"), legacyPoster);
    app = await buildApp({ databaseUrl: url.href, environment: "test", secret: randomBytes(32),
      host: "127.0.0.1", port: 0, businessTimeZone: timezone, publicOrigin: new URL("https://example.invalid") }, db);
    const endpoint = "/api/v1/tournaments";
    const migratedPoster = await app.inject({ url: `${endpoint}/${encodeURIComponent(legacyID)}/poster/${version}` });
    assert.equal(migratedPoster.statusCode, 200);
    assert.deepEqual(migratedPoster.rawPayload, legacyPoster);
    assert.equal(migratedPoster.headers.etag, `"${version}"`);
    await db.query("DELETE FROM tournaments WHERE id=$1", [legacyID]);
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
      endsOn: today, location: "Москва", sourceURL: "https://acbjj.com/athletes/?event=fixtures&utm_source=ignore", organizer: null,
      facts: [{ label: "Расписание", value: " 11 декабря — Gi, взрослые \r\n 12 декабря — No-Gi, взрослые  " }] };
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
    assert.ok(!("facts" in first.items[0]) && !("registrationURL" in first.items[0]));
    const detailRoute = (id: string) => `${endpoint}/${encodeURIComponent(id)}`;
    async function readDetail(id: string, access: string | null = tokens[0]!, expected = 200) {
      const response = await app!.inject({ url: detailRoute(id), headers: access ? { authorization: `Bearer ${access}` } : {} });
      assert.equal(response.statusCode, expected, response.body);
      return response.json();
    }
    assert.deepEqual(await readDetail(first.items[0].id), { event: first.items[0],
      facts: [{ label: "Расписание", value: "11 декабря — Gi, взрослые\n12 декабря — No-Gi, взрослые" }], registrationURL: null });
    await readDetail(first.items[0].id, null, 401);
    await readDetail("https://acbjj.com/", tokens[0]!, 404);
    await readDetail(`acbjj:${digest(singleDay.sourceKey)}`, tokens[0]!, 404);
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
    await readDetail(first.items[0].id, tokens[0]!, 404);

    const fixture = (sourceKey: string): TournamentCandidate => ({
      ...item, sourceKey, title: `Турнир ${sourceKey}`, startsOn: "2090-12-20", endsOn: null,
      sourceURL: `https://shakasports.com/event/${sourceKey}`, facts: [{ label: "Формат", value: "Gi" }],
      posterURL: `https://shakasports.com/images/rsz_1796648131_${sourceKey}.png`,
    });
    const shakaFixture = { ...mirror, linkHosts: ["shakasports.com"],
      load: async () => ({ items: [fixture("1765"), fixture("2306")] }) };
    const syncShakaFixture = async () => {
      await db.query("UPDATE tournament_sources SET next_attempt_at=now() WHERE id='shaka'");
      await synchronizeTournaments(db, { ...options, sources: [shakaFixture] });
    };
    await syncShakaFixture();
    const id = `shaka:${digest("2306")}`;
    const initialDetail = await readDetail(id, tokens[1]!);
    assert.deepEqual(initialDetail.facts, [{ label: "Формат", value: "Gi" }]);
    assert.equal(initialDetail.event.posterURL, fixture("2306").posterURL);
    assert.ok((await one(db, "SELECT detail_priority_at FROM tournaments WHERE id=$1", [id]))?.detail_priority_at);
    assert.ok((await one(db, "SELECT poster_priority_at FROM tournaments WHERE id=$1", [id]))?.poster_priority_at);

    const image = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLrtAAAAABJRU5ErkJggg==", "base64");
    const readImage = (imageResponse: Response) => createTournamentPageReader("https://shakasports.com/bjj", options.signal, async target => {
      if (String(target).endsWith("/robots.txt")) return new Response("User-agent: *\n");
      assert.equal(String(target), fixture("2306").posterURL);
      return imageResponse;
    });
    await assert.rejects(refreshShakaPoster(db, readImage(new Response("<h1>Login</h1>", { headers: { "content-type": "image/png" } })),
      today, options.signal), /Unexpected source image bytes/);
    assert.equal((await readDetail(id)).event.posterURL, initialDetail.event.posterURL);
    await db.query("UPDATE tournaments SET poster_next_attempt_at=now() WHERE id=$1", [id]);
    await refreshShakaPoster(db, readImage(new Response(image, { headers: { "content-type": "image/png" } })), today, options.signal);
    const cachedEvent = (await readDetail(id)).event;
    const asset = new URL(cachedEvent.posterURL);
    assert.equal(asset.origin, "https://example.invalid");
    assert.equal(cachedEvent.posterThumbnailURL, null);
    assert.equal((await read()).items.find((event: { id: string }) => event.id === id).posterURL, asset.href);
    const response = await app.inject({ url: asset.pathname });
    assert.equal(response.statusCode, 200);
    assert.equal(response.headers["content-type"], "image/png");
    assert.match(String(response.headers["cache-control"]), /^public,.*immutable/);
    assert.deepEqual(response.rawPayload, image);
    assert.equal((await app.inject({ url: asset.pathname, headers: { "if-none-match": String(response.headers.etag) } })).statusCode, 304);
    const original = fixture("2306").posterURL!.replace("/rsz_", "/");
    await refreshShakaDetail(db, async url => {
      assert.equal(url, "https://shakasports.com/event/2306");
      return shakaEventDetail("2306", "Турнир 2306").replace('<div class="section-body">',
        `<a href="${original}"><img src="${fixture("2306").posterURL}"></a><div class="section-body">`);
    }, today, options.signal);
    await syncShakaFixture();
    const verifyPosterURLs = async (expectedOriginal: string) => {
      const feed = (await read()).items.find((event: { id: string }) => event.id === id);
      const detail = (await readDetail(id)).event;
      for (const event of [feed, detail]) {
        assert.equal(event.posterURL, expectedOriginal);
        assert.equal(event.posterThumbnailURL, asset.href);
      }
    };
    await verifyPosterURLs(original);
    const originalFixture = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAEElEQVR4nGP4z8DwH4QZYAwAR8oH+dYOMJAAAAAASUVORK5CYII=", "base64");
    const readOriginal = (response: Response) => createTournamentPageReader("https://shakasports.com/bjj", options.signal, async target => {
      if (String(target).endsWith("/robots.txt")) return new Response("User-agent: *\n");
      assert.equal(String(target), original);
      return response;
    }, { minimumDelay: 0 });
    await assert.rejects(refreshShakaPoster(db, readOriginal(new Response(null, { status: 404 })), today, options.signal), /HTTP 404/);
    await verifyPosterURLs(original);
    await db.query("UPDATE tournaments SET poster_next_attempt_at=now() WHERE id=$1", [id]);
    const oversizedImage = Buffer.from(originalFixture);
    oversizedImage.writeUInt32BE(12_000, 16);
    await assert.rejects(refreshShakaPoster(db, readOriginal(new Response(oversizedImage, { headers: { "content-type": "image/png" } })),
      today, options.signal), /excessive dimensions/);
    await db.query("UPDATE tournaments SET poster_next_attempt_at=now() WHERE id=$1", [id]);
    await refreshShakaPoster(db, readOriginal(new Response(originalFixture, { headers: { "content-type": "image/png" } })),
      today, options.signal);
    const upgraded = (await readDetail(id)).event;
    const originalAsset = new URL(upgraded.posterURL);
    assert.equal(originalAsset.origin, asset.origin);
    assert.notEqual(originalAsset.href, asset.href);
    await verifyPosterURLs(originalAsset.href);
    assert.deepEqual((await app.inject({ url: originalAsset.pathname })).rawPayload, originalFixture);
    assert.deepEqual((await app.inject({ url: asset.pathname })).rawPayload, image);
    await db.query("UPDATE tournaments SET poster_thumbnail_url=NULL WHERE id=$1", [id]);
    await db.query("UPDATE tournaments SET poster_url=$2 WHERE id=$1", [id, "https://shakasports.com/images/rsz_1796648131_replaced.jpg"]);
    assert.equal((await app.inject({ url: asset.pathname })).statusCode, 404);
    const enriched = await readDetail(id);
    assert.equal(enriched.registrationURL, "https://shakasports.com/reg/2306");
    assert.ok(enriched.facts.some((fact: { value: string }) => fact.value === "Gi · No-Gi"));
    await db.query("UPDATE tournaments SET detail_registration_ends_on=$2 WHERE id=$1", [id, yesterday]);
    assert.equal((await readDetail(id)).registrationURL, null);
    await db.query("UPDATE tournament_sources SET last_attempt_failed=true WHERE id='shaka'");
    assert.deepEqual((await readDetail(id)).facts, enriched.facts);

    await db.query("UPDATE tournament_origin_requests SET next_request_at=now() WHERE origin='https://shakasports.com'");
    const calls: string[] = [];
    const shakaRequest: typeof fetch = async target => {
      calls.push(String(target));
      return new Response("User-agent: *\nCrawl-delay: 60\n");
    };
    const readShaka = () => shakaPageReader("https://shakasports.com/bjj", db, AbortSignal.timeout(500), shakaRequest);
    await assert.rejects(readShaka()("https://shakasports.com/bjj"));
    assert.deepEqual(calls, ["https://shakasports.com/robots.txt"]);
    await assert.rejects(readShaka()("https://shakasports.com/event/2306"));
    assert.deepEqual(calls, ["https://shakasports.com/robots.txt"], "the detail reader shares the calendar reader's origin cooldown");
  } finally {
    await app?.close();
    await db.end();
    await management.query(`DROP SCHEMA "${schema}" CASCADE`);
    await management.end();
  }
});
