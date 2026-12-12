import assert from "node:assert/strict";
import { test } from "node:test";
import { nextSamboPage, parseJudoPage, parseSamboPage } from "../src/tournament-federations.js";

const samboCalendar = (body: string, count = 1) => `<section data-sm-results-area>
  <p data-sm-found>Найдено: ${count} ${count === 1 ? "событие" : "событий"}</p>
  <div data-sm-results>${body}</div></section>`;

const samboCard = (title: string, href = "/events/kubok/", date = "2026-12-29") => `<li class="sm-eventcard">
  <p class="sm-evdate"><time datetime="${date}"><span class="sm-evdate__days">29–03</span>
    <span class="sm-evdate__month">12.2026–01.2027</span></time></p>
  <span class="sm-evplace__lines"><span>Казань</span><span>Россия</span></span>
  <h2 class="sm-eventcard__title"><a class="sm-eventcard__link" href="${href}">${title}</a></h2></li>`;

const judoCalendar = (body: string) => `<div id="calendar-fdr" class="jpnz-fdr-calendar">${body}</div>`;
const judoCard = (href: string, type = "Соревнования") => `<article class="jpnz-fdr-event">
  <div class="jpnz-fdr-event__date"><time datetime="2027-01-31">31 января &mdash; 1 февраля 2027</time><span>ФДР</span></div>
  <div class="jpnz-fdr-event__body"><span class="jpnz-fdr-event__type">${type}</span>
    <h3>Открытый кубок</h3><p><strong>Место:</strong> Россия, Казань</p><p><strong>Категория:</strong> девушки до 18 лет</p></div>
  <a class="jpnz-round-link" href="${href}">Открыть</a></article>`;

test("sambo reads a cross-year range, normalizes text, and keeps the published event URL", () => {
  const html = `<html><head><link rel="next" href="/events/page/2/?event-season=2026&#038;event-month=december"></head>
    <body>${samboCalendar(`<ul>${samboCard("Кубок&nbsp;&laquo;Самбо&raquo;").replace("</li>", `<div class="sm-discipline">
      <p class="sm-discipline__title">Спортивное самбо</p><ul class="sm-discipline__ages"><li>Юноши 12–14 лет</li></ul></div></li>`)}
      ${samboCard("Учебно-тренировочное мероприятие")}</ul>`, 2)}</body></html>`;
  assert.deepEqual(parseSamboPage(html), [{
    sourceKey: "/events/kubok", title: "Кубок «Самбо»", sports: ["sambo"], startsOn: "2026-12-29",
    endsOn: "2027-01-03", location: "Казань, Россия", sourceURL: "https://sambo.ru/events/kubok/", organizer: null,
    facts: [{ label: "Спортивное самбо", value: "Юноши 12–14 лет" }],
  }]);
  assert.equal(nextSamboPage(html), "https://sambo.ru/events/page/2/?event-season=2026&event-month=december");
});

test("sambo requires an explicit empty monthly result and rejects invalid cards and pagination", () => {
  assert.deepEqual(parseSamboPage(samboCalendar('<p class="sm-results-empty">Нет таких мероприятий!</p>', 0)), []);
  assert.throws(() => parseSamboPage(samboCalendar("", 0)), /Missing sambo event/);
  assert.throws(() => parseSamboPage(samboCalendar(samboCard("Кубок", "https://sambo.ru.example.org/events/kubok/"))), /link/);
  assert.throws(() => parseSamboPage(samboCalendar(samboCard("Кубок", "/events/kubok/", "2026-02-31"))), /Invalid federation event date/);
  assert.equal(nextSamboPage("<html><head></head><body></body></html>"), null);
  assert.throws(() => nextSamboPage('<head><link rel="next" href="https://example.org/events/page/2/"></head>'), /link/);
});

test("judo uses the national event permalink from the regional calendar and omits seminars", () => {
  const html = `<article class="jpnz-fdr-event"><h3>Локальная заметка</h3></article>${judoCalendar(`
    <div class="jpnz-fdr-calendar__grid">${judoCard("https://judo.ru/events/123")}${judoCard("/events/124", "Семинары")}</div>`)}`;
  assert.deepEqual(parseJudoPage(html), [{
    sourceKey: "/events/123", title: "Открытый кубок", sports: ["judo"], startsOn: "2027-01-31",
    endsOn: "2027-02-01", location: "Россия, Казань", sourceURL: "https://judo.ru/events/123", organizer: null,
    facts: [{ label: "Категория", value: "девушки до 18 лет" }],
  }]);
});

test("judo accepts the published empty state and fails closed on changed markup and non-federation links", () => {
  assert.deepEqual(parseJudoPage(judoCalendar('<div class="jpnz-empty-state"><h2>Мероприятий пока нет</h2></div>')), []);
  assert.throws(() => parseJudoPage(judoCalendar("<p>Нет карточек</p>")), /Missing judo event/);
  assert.throws(() => parseJudoPage(judoCalendar(`<div class="jpnz-fdr-calendar__grid">${judoCard("https://judo.ru.example.org/events/123")}</div>`)), /link/);
  assert.throws(() => parseJudoPage(judoCalendar(`<div class="jpnz-fdr-calendar__grid">${judoCard("/events/123", "Новости")}</div>`)), /event type/);
});
