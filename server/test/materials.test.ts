import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import type { FastifyInstance, InjectOptions } from "fastify";
import { buildApp } from "../src/app.js";
import type { Config } from "../src/config.js";
import { digest, passwordHash } from "../src/crypto.js";
import { createPool, one, transaction } from "../src/db.js";
import { migrate } from "../src/migrations.js";

const password = "materials-fixture-password-42";
const youtube = "https://youtu.be/abcdefghijk";
const vk = "https://vkvideo.ru/video-212509704_456240364";
const day = "2026-03-16";

test("PostgreSQL material catalog and group practice", async t => {
  const url = new URL(process.env.TEST_DATABASE_URL ?? "postgres://localhost/missing");
  assert.match(url.pathname, /_test$/, "Set TEST_DATABASE_URL to a dedicated database ending in _test");
  const management = createPool(url.href);
  const schema = `test_${randomUUID().replaceAll("-", "")}`;
  await management.query(`CREATE SCHEMA "${schema}"`);
  url.searchParams.set("options", `-c search_path=${schema}`);
  const db = createPool(url.href);
  const config: Config = { databaseUrl: url.href, environment: "test", secret: randomBytes(32),
    publicOrigin: new URL("https://example.invalid"), host: "127.0.0.1", port: 0, businessTimeZone: "Europe/Moscow" };
  let app: FastifyInstance | undefined;

  async function http(method: InjectOptions["method"], route: string, access?: string, payload?: object, expected = 200) {
    const response = await app!.inject({ method, url: `/api/v1${route}`, payload,
      headers: access ? { authorization: `Bearer ${access}` } : {} });
    assert.equal(response.statusCode, expected, `${method} ${route}: ${response.body}`);
    return response.json();
  }

  const passwordDigest = await passwordHash(password);
  async function accountFixture(name: string, isCoach = false) {
    const email = `${name.toLowerCase()}@fixture.invalid`;
    const row = await one<{ id: string }>(db, `INSERT INTO accounts (name,email,password_hash,is_coach,verified_at)
      VALUES ($1,$2,$3,$4,now()) RETURNING id`, [name, email, passwordDigest, isCoach]);
    return { id: row!.id, email };
  }
  async function groupFixture(name: string, coach: { id: string }) {
    const row = await one<{ id: string }>(db, `INSERT INTO training_groups (coach_id,name,sport,location,schedule_text)
      VALUES ($1,$2,'БЖЖ','Зал','') RETURNING id`, [coach.id, name]);
    return row!.id;
  }
  async function addMember(coach: { id: string }, athlete: { id: string }, groupId?: string) {
    await db.query(`INSERT INTO connections (coach_id,athlete_id) VALUES ($1,$2) ON CONFLICT DO NOTHING`, [coach.id, athlete.id]);
    if (groupId) await db.query("INSERT INTO group_members (group_id,coach_id,athlete_id) VALUES ($1,$2,$3)", [groupId, coach.id, athlete.id]);
  }
  async function legacyFixture(coach: { id: string }, category: string, video: string, groupId?: string) {
    const row = await one<{ id: string }>(db, `INSERT INTO materials (coach_id,title,url,category)
      VALUES ($1,$2,$3,$2) RETURNING id`, [coach.id, category, video]);
    if (groupId) await db.query("INSERT INTO material_groups VALUES ($1,$2,$3)", [row!.id, coach.id, groupId]);
    return row!.id;
  }

  type Item = { id: string; name: string; coachId: string; parentId: string | null; position: number };
  const ids = (items: { id: string }[]) => items.map(item => item.id);

  try {
    await db.query(`CREATE TABLE schema_migrations (
      name text PRIMARY KEY, digest text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())`);
    for (const name of ["001_initial.sql", "002_registration_attempts.sql", "003_clubs.sql"]) {
      const sql = await readFile(new URL(`../../migrations/${name}`, import.meta.url), "utf8");
      await transaction(db, async tx => {
        await tx.query(sql);
        await tx.query("INSERT INTO schema_migrations (name,digest) VALUES ($1,$2)", [name, digest(sql)]);
      });
    }
    const [mainCoach, otherCoach, giAthlete, noGiAthlete, kidsAthlete, independent] = await Promise.all([
      accountFixture("MainCoach", true), accountFixture("OtherCoach", true), accountFixture("GiAthlete"),
      accountFixture("NoGiAthlete"), accountFixture("KidsAthlete"), accountFixture("Independent"),
    ]);
    const [gi, noGi, kids, other] = await Promise.all([
      groupFixture("Gi", mainCoach), groupFixture("No-Gi", mainCoach), groupFixture("Дети", mainCoach),
      groupFixture("Другая команда", otherCoach),
    ]);
    await Promise.all([
      addMember(mainCoach, giAthlete, gi), addMember(mainCoach, noGiAthlete, noGi),
      addMember(mainCoach, kidsAthlete, kids), addMember(otherCoach, kidsAthlete, other),
    ]);
    const oldURL = "https://youtu.be/old";
    const [giVideo, noGiVideo, childVideo, otherVideo, teamVideo] = await Promise.all([
      legacyFixture(mainCoach, "Болевые / На руки", oldURL, gi),
      legacyFixture(mainCoach, "Гард / Проходы гарда", youtube, noGi),
      legacyFixture(mainCoach, "Школа / индивидуальная метка", vk, kids),
      legacyFixture(otherCoach, "Болевые / На руки", youtube, other),
      legacyFixture(mainCoach, "Техника", youtube),
    ]);
    await migrate(db);
    const migrated = await db.query(`SELECT id,category_id,category FROM materials ORDER BY id`);
    await migrate(db);
    assert.deepEqual((await db.query(`SELECT id,category_id,category FROM materials ORDER BY id`)).rows, migrated.rows);
    app = await buildApp(config, db);
    const [coach, otherAccess, ga, ng, ka, ia] = await Promise.all(
      [mainCoach, otherCoach, giAthlete, noGiAthlete, kidsAthlete, independent].map(async fixture =>
        (await http("POST", "/auth/login", undefined, { email: fixture.email, password })).accessToken));

    const categories = (access: string, role = "coach"): Promise<{ items: Item[] }> =>
      http("GET", `/material-categories?role=${role}`, access);
    const library = (access: string) => http("GET", "/materials?role=athlete", access);
    const material = (id: string, access: string, role = "athlete", expected = 200) =>
      http("GET", `/materials/${id}?role=${role}`, access, undefined, expected);
    const practice = (access: string, query = `date=${day}`, role = "athlete") =>
      http("GET", `/practice?role=${role}&${query}`, access);
    const setPractice = (groupId: string, materialIds: string[], access = coach, expected = 200, date = day) =>
      http("PUT", `/groups/${groupId}/practice/${date}`, access, { materialIds }, expected);
    const roots = (items: Item[]) => items.filter(item => item.parentId === null);
    const memberLibrary = (access: string) => library(access).then(value => new Set(ids(value.items)));

    await t.test("upgrades existing paths and audiences with independent coach catalogs", async () => {
      const { items } = await categories(coach);
      const arms = items.find(row => row.name === "На руки")!;
      const guard = items.find(row => row.name === "Проходы гарда")!;
      const importedCustom = items.find(row => row.name === "Школа / индивидуальная метка")!;
      const old = await material(giVideo, ga);
      assert.equal(old.categoryId, arms.id);
      assert.equal(old.url, oldURL);
      assert.equal(old.category, "Болевые / На руки");
      assert.deepEqual(old.groupIds, [gi]);
      assert.equal(items.find(row => row.id === arms.parentId)?.name, "Болевые");
      assert.equal(items.find(row => row.id === guard.parentId)?.name, "Гард");
      assert.equal(importedCustom.parentId, null);
      assert.equal((await material(childVideo, ka)).categoryId, importedCustom.id);
      const otherCategory = (await material(otherVideo, otherAccess, "coach")).categoryId;
      assert.notEqual(otherCategory, arms.id);
      assert.deepEqual(await memberLibrary(ga), new Set([giVideo, teamVideo]));
      assert.deepEqual(await memberLibrary(ng), new Set([noGiVideo, teamVideo]));
      assert.deepEqual(await memberLibrary(ka), new Set([childVideo, otherVideo, teamVideo]));
      assert.deepEqual(await memberLibrary(ia), new Set());
      assert.deepEqual((await categories(ia, "athlete")).items, []);
      const athleteItems = (await categories(ga, "athlete")).items;
      assert.deepEqual(new Set(athleteItems.map(item => item.name)), new Set(["Болевые", "На руки", "Техника"]));
      assert.ok(athleteItems.every(item => item.coachId === mainCoach.id));
      await material(otherVideo, ga, "athlete", 404);
      await material(giVideo, otherAccess, "coach", 404);
      await material(giVideo, ga, "coach", 403);
      await http("GET", "/material-categories?role=coach", ga, undefined, 403);
    });

    await t.test("stable category IDs, owner-only management, v9 updates and safe deletion", async () => {
      const { items } = await categories(coach);
      const arms = items.find(row => row.name === "На руки")!;
      const parent = items.find(row => row.id === arms.parentId)!;
      const privateRoot = await http("POST", "/material-categories", coach, { name: "Gi отработка" });
      const child = await http("POST", "/material-categories", coach, { name: "Кэмп", parentId: privateRoot.id });
      const foreign = await http("POST", "/material-categories", otherAccess, { name: "Gi отработка" });
      await http("POST", "/material-categories", coach, { name: "КЭМП", parentId: privateRoot.id }, 409);
      await http("POST", "/material-categories", coach, { name: "Третий этаж", parentId: child.id }, 400);
      await http("POST", "/material-categories", coach, { name: "Чужая", parentId: foreign.id }, 404);
      await http("POST", "/material-categories", ga, { name: "Скрытая" }, 403);
      await http("PATCH", `/material-categories/${child.id}`, otherAccess, { name: "Чужая" }, 404);
      await http("DELETE", `/material-categories/${child.id}`, otherAccess, undefined, 404);
      assert.ok(!(await categories(ga, "athlete")).items.some(row => row.id === privateRoot.id));
      const renamed = await http("PATCH", `/material-categories/${parent.id}`, coach, { name: "Болевые в ги" });
      assert.equal(renamed.id, parent.id);
      assert.equal((await material(giVideo, ga)).category, "Болевые в ги / На руки");
      const stale = await http("PATCH", `/materials/${giVideo}`, coach, { title: "Прежний ролик", url: oldURL,
        category: "Болевые приёмы на руки" });
      assert.equal(stale.categoryId, arms.id);
      assert.equal(stale.category, "Болевые в ги / На руки");
      assert.deepEqual(stale.groupIds, [gi]);
      await material(giVideo, ng, "athlete", 404);
      await http("PATCH", `/materials/${giVideo}`, coach, { url: "https://www.youtube.com/@coach" }, 400);

      const rootIds = ids(roots((await categories(coach)).items)).reverse();
      await Promise.all([0, 1, 2].map(() => http("PUT", "/material-categories/order", coach,
        { parentId: null, categoryIds: rootIds })));
      await http("PUT", "/material-categories/order", coach, { parentId: null, categoryIds: [...rootIds, foreign.id] }, 404);
      await http("PUT", "/material-categories/order", coach, { parentId: null, categoryIds: rootIds.slice(1) }, 409);
      assert.deepEqual(ids(roots((await categories(coach)).items)), rootIds);
      assert.deepEqual(roots((await categories(coach)).items).map(row => row.position), rootIds.map((_, index) => index));

      await http("POST", "/materials", coach, { title: "Кэмп", url: vk, categoryId: foreign.id, groupIds: [gi] }, 404);
      const video = await http("POST", "/materials", coach, { title: "Кэмп", url: vk, categoryId: child.id, groupIds: [gi] });
      assert.equal(video.category, "Gi отработка / Кэмп");
      const sibling = await http("POST", "/material-categories", coach, { name: "Разбор", parentId: privateRoot.id });
      const siblingVideo = await http("POST", "/materials", coach,
        { title: "Разбор", url: vk, categoryId: sibling.id, groupIds: [gi] });
      await setPractice(gi, [siblingVideo.id]);
      await http("DELETE", `/material-categories/${child.id}`, coach);
      const moved = await material(video.id, ga);
      assert.equal(moved.categoryId, privateRoot.id);
      assert.equal(moved.category, "Gi отработка");
      assert.deepEqual(moved.groupIds, [gi]);
      assert.equal((await http("PATCH", `/materials/${video.id}`, coach, { category: video.category })).categoryId, privateRoot.id);
      await http("DELETE", `/material-categories/${privateRoot.id}`, coach);
      const replayed = await http("PATCH", `/materials/${video.id}`, coach, { category: video.category });
      assert.equal(replayed.categoryId, null);
      assert.equal(replayed.category, "Без категории");
      assert.deepEqual(replayed.groupIds, [gi]);
      assert.equal((await material(siblingVideo.id, ga)).categoryId, null);
      assert.deepEqual(ids((await practice(ga)).items[0].materials), [siblingVideo.id]);
      await material(video.id, ng, "athlete", 404);
      await http("PATCH", `/materials/${video.id}`, coach, { categoryId: child.id }, 404);
      assert.ok(!(await categories(coach)).items.some(row => row.name.includes("Gi отработка") || row.name === "Кэмп"));
      assert.ok((await categories(otherAccess)).items.some(row => row.id === foreign.id));

      const legacy = await http("POST", "/materials", coach, { title: "Метка v9", url: youtube,
        category: "Произвольная / метка v9", groupIds: [noGi] });
      assert.ok((await categories(coach)).items.some(row => row.id === legacy.categoryId && row.parentId === null));
      const changed = await http("PATCH", `/materials/${legacy.id}`, coach, { category: "Физическая подготовка" });
      assert.notEqual(changed.categoryId, legacy.categoryId);
      const cleared = await http("PATCH", `/materials/${legacy.id}`, coach, { categoryId: null });
      assert.equal(cleared.categoryId, null);
      assert.equal(cleared.category, "Без категории");
    });

    await t.test("group practice is atomic and still honors current audience, roster and connection", async () => {
      await addMember(mainCoach, independent);
      assert.deepEqual(await memberLibrary(ia), new Set([teamVideo]));
      const team = [teamVideo, giVideo];
      const [first, second] = await Promise.all([setPractice(gi, team), setPractice(gi, team)]);
      assert.deepEqual(first, second);
      assert.equal(first.date, day);
      assert.equal(first.groupName, "Gi");
      assert.deepEqual(ids(first.materials), team);
      assert.deepEqual(first.materials[1], await material(giVideo, ga));
      assert.equal(await one(db, "SELECT 1 FROM training_sessions WHERE group_id=$1", [gi]), undefined);
      await setPractice(noGi, [noGiVideo]);
      await setPractice(kids, [childVideo, teamVideo]);
      await setPractice(other, [otherVideo], otherAccess);
      assert.deepEqual((await practice(ga)).items.map((item: { groupId: string }) => item.groupId), [gi]);
      assert.deepEqual((await practice(ng)).items.map((item: { groupId: string }) => item.groupId), [noGi]);
      assert.deepEqual(new Set((await practice(ka)).items.map((item: { groupId: string }) => item.groupId)), new Set([kids, other]));
      assert.deepEqual((await practice(ia)).items, []);
      assert.deepEqual((await practice(ka, `date=${day}&groupId=${gi}`)).items, []);
      assert.equal((await practice(coach, `date=${day}`, "coach")).items.length, 3);
      await http("GET", `/practice?role=coach&date=${day}`, ga, undefined, 403);
      await setPractice(gi, [giVideo], ga, 403);
      await setPractice(gi, [giVideo, childVideo], coach, 404);
      await setPractice(gi, [giVideo, otherVideo], coach, 404);
      await setPractice(other, [teamVideo], coach, 404);
      await setPractice(gi, [giVideo, giVideo], coach, 400);
      assert.deepEqual(ids((await practice(ga)).items[0].materials), team);

      await addMember(mainCoach, giAthlete, noGi);
      await http("PATCH", `/materials/${giVideo}`, coach, { groupIds: [noGi] });
      assert.deepEqual(ids((await practice(ga, `date=${day}&groupId=${gi}`)).items[0].materials), [teamVideo]);
      await material(giVideo, ga);
      await http("DELETE", `/groups/${noGi}/members/${giAthlete.id}`, coach);
      await material(giVideo, ga, "athlete", 404);
      await material(giVideo, ng);

      const shared = await http("POST", "/materials", coach, { title: "Общая пара", url: vk, groupIds: [gi, kids] });
      assert.deepEqual((await material(shared.id, ga)).groupIds, [gi]);
      assert.deepEqual((await material(shared.id, ka)).groupIds, [kids]);
      await db.query("UPDATE connections SET revoked_at=now() WHERE coach_id=$1 AND athlete_id=$2", [mainCoach.id, giAthlete.id]);
      await material(shared.id, ga, "athlete", 404);
      await material(teamVideo, ga, "athlete", 404);
      assert.deepEqual((await practice(ga)).items, []);
      assert.deepEqual((await categories(ga, "athlete")).items, []);
      assert.ok(await one(db, "SELECT 1 FROM group_members WHERE group_id=$1 AND athlete_id=$2", [gi, giAthlete.id]));

      await http("DELETE", `/groups/${noGi}`, coach);
      await material(noGiVideo, ng, "athlete", 404);
      await material(teamVideo, ng);
      assert.deepEqual((await practice(ng)).items, []);
      await setPractice(noGi, [teamVideo], coach, 404);
      await http("DELETE", `/materials/${childVideo}`, coach);
      assert.deepEqual(ids((await practice(ka, `date=${day}&groupId=${kids}`)).items[0].materials), [teamVideo]);
      assert.deepEqual((await setPractice(kids, [])).materials, []);
      assert.deepEqual((await practice(ka, `date=${day}&groupId=${kids}`)).items, []);

      const today = await one<{ day: string }>(db, `SELECT (CURRENT_TIMESTAMP AT TIME ZONE 'Europe/Moscow')::date::text AS day`);
      await setPractice(kids, [teamVideo], coach, 200, today!.day);
      assert.equal((await practice(ka, `groupId=${kids}`)).items[0].date, today!.day);
      await http("DELETE", "/me", coach, { password });
      assert.deepEqual((await practice(ka, `groupId=${kids}`)).items, []);
      assert.equal(await one(db, "SELECT 1 FROM material_categories WHERE coach_id=$1", [mainCoach.id]), undefined);
      assert.equal(await one(db, "SELECT 1 FROM material_category_redirects WHERE coach_id=$1", [mainCoach.id]), undefined);
    });

    await t.test("new and changed URLs must refer to supported YouTube or VK videos", async () => {
      for (const url of [
        "https://www.youtube.com/watch?v=abcdefghijk", "https://www.youtube.com/shorts/abcdefghijk",
        "https://www.youtube-nocookie.com/embed/abcdefghijk", "https://vk.ru/clip_ext.php?oid=-212509704&id=456240364",
        "https://vk.com/video?z=video-212509704_456240364%2Fplaylist", `${vk}?list=some_token`,
      ]) {
        const entry = await http("POST", "/materials", otherAccess, { title: "Видео", url, groupIds: [other] });
        assert.equal(entry.url, url);
      }
      for (const url of [
        "http://youtu.be/abcdefghijk", "https://youtube.com.evil.invalid/watch?v=abcdefghijk", "https://user@youtube.com/watch?v=abcdefghijk",
        "https://%79outube.com/watch?v=abcdefghijk", "https://youtube.com:444/watch?v=abcdefghijk", "https://youtube.com/@channel",
        "https://youtu.be/toolongabcdefghijk", "https://youtube.com/watch?v=abcdefghijk&v=different00", "https://vk.com/feed",
        "https://vk.com/away.php?z=video-212509704_456240364", "https://vkvideo.ru/video_ext.php?oid=bad&id=456240364",
        "https://vkvideo.ru/clip_ext.php?oid=-212509704&id=456240364&hash=https%3A%2F%2Fexample.invalid",
        "file:///private/video.mp4", "https://cdn.example.invalid/video.mp4",
      ]) await http("POST", "/materials", otherAccess, { title: "Видео", url, groupIds: [other] }, 400);
    });
  } finally {
    await app?.close();
    await db.end();
    await management.query(`DROP SCHEMA "${schema}" CASCADE`);
    await management.end();
  }
});
