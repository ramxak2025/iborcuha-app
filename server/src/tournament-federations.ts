import { load } from "cheerio/slim";
import { tournamentFact, type TournamentCandidate } from "./tournament-types.js";

const samboCalendar = "https://sambo.ru/events/";
const samboHosts = ["sambo.ru", "www.sambo.ru"];
const nationalJudoCalendar = "https://judo.ru/events";
const nationalJudoHosts = ["judo.ru", "www.judo.ru"];

function normalizedText(text: string) {
  return text.replace(/\s+/gu, " ").trim();
}

function federationURL(href: string | undefined, base: string, hosts: readonly string[], path: RegExp): URL {
  const url = href?.trim() ? URL.parse(href, base) : null;
  if (!url || url.protocol !== "https:" || !hosts.includes(url.hostname) || url.username || url.password || url.port || !path.test(url.pathname)) {
    throw new Error("Unrecognized federation calendar link");
  }
  return url;
}

function civilDate(value: string): string {
  const date = new Date(`${value}T00:00:00Z`);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith("0000") ||
      !Number.isFinite(date.valueOf()) || date.toISOString().slice(0, 10) !== value) {
    throw new Error("Invalid federation event date");
  }
  return value;
}

function dayInMonth(year: string, month: string, day: string) {
  return civilDate(`${year}-${month.padStart(2, "0")}-${day.padStart(2, "0")}`);
}

function validEnd(startsOn: string, endsOn: string) {
  if (endsOn < startsOn) throw new Error("Invalid federation event date range");
  return endsOn === startsOn ? null : endsOn;
}

function samboDates(date: string, daysLabel: string, monthsLabel: string) {
  const startsOn = civilDate(date);
  const days = /^(\d{1,2})(?:\s*[-–—]\s*(\d{1,2}))?$/.exec(daysLabel);
  const months = /^(\d{1,2})\.(\d{4})(?:\s*[-–—]\s*(\d{1,2})\.(\d{4}))?$/.exec(monthsLabel);
  if (!days || !months || dayInMonth(months[2]!, months[1]!, days[1]!) !== startsOn || (months[3] && !days[2])) {
    throw new Error("Unrecognized sambo event dates");
  }
  const endsOn = days[2] ? validEnd(startsOn, dayInMonth(months[4] ?? months[2]!, months[3] ?? months[1]!, days[2])) : null;
  return { startsOn, endsOn };
}

export function parseSamboPage(html: string): TournamentCandidate[] {
  const $ = load(html);
  const results = $("[data-sm-results-area]");
  const list = results.find("[data-sm-results]");
  const count = /^Найдено: (\d+) событи[ейя]$/u.exec(normalizedText(results.find("[data-sm-found]").text()));
  const cards = list.find(".sm-eventcard");
  if (!count || results.length !== 1 || list.length !== 1) throw new Error("Unrecognized sambo calendar");
  const total = Number(count[1]);
  if (total === 0 && cards.length === 0 && list.find(".sm-results-empty").length === 1) return [];
  if (cards.length === 0 || cards.length > total) throw new Error("Missing sambo event cards");

  const items: TournamentCandidate[] = [];
  for (const card of cards.get()) {
    const row = $(card);
    const link = row.find(".sm-eventcard__title a.sm-eventcard__link").first();
    const title = normalizedText(link.text());
    if (!title) throw new Error("Missing sambo event title");
    if (/^(?:учебно[-‑ ]тренировочн\p{L}* мероприят|тренировочн\p{L}* (?:сбор|мероприят)|сборы|семинар|мастер[-‑ ]класс|аттестация)/iu.test(title)) continue;

    const url = federationURL(link.attr("href"), samboCalendar, samboHosts, /^\/events\/[a-z\d-]+\/?$/i);
    url.search = "";
    url.hash = "";
    const time = row.find(".sm-evdate time").first();
    const dates = samboDates(time.attr("datetime") ?? "", normalizedText(time.find(".sm-evdate__days").text()),
      normalizedText(time.find(".sm-evdate__month").text()));
    const place = row.find(".sm-evplace__lines > span").map((_, field) => normalizedText($(field).text())).get()
      .filter(Boolean).join(", ");
    const facts = row.find(".sm-discipline").toArray().flatMap(field => {
      const discipline = $(field);
      const name = normalizedText(discipline.find(".sm-discipline__title").text());
      const groups = discipline.find(".sm-discipline__ages > li").map((_, age) => normalizedText($(age).text())).get();
      const ages = [...new Set(groups)].filter(Boolean).join(" · ");
      return name && name.length <= 60 ? tournamentFact(ages ? name : "Дисциплина", ages || name) : [];
    }).slice(0, 4);
    items.push({ sourceKey: url.pathname.replace(/\/$/, ""), title, sports: ["sambo"], ...dates,
      location: place || null, sourceURL: url.href, organizer: null, ...(facts.length ? { facts } : {}) });
  }
  return items;
}

export function nextSamboPage(html: string): string | null {
  const $ = load(html);
  const link = $("head link[rel~=next]").first();
  if (!link.length) return null;
  const url = federationURL(link.attr("href"), samboCalendar, samboHosts, /^\/events\/page\/[1-9]\d*\/$/);
  url.hash = "";
  return url.href;
}

const russianMonths = ["января", "февраля", "марта", "апреля", "мая", "июня",
  "июля", "августа", "сентября", "октября", "ноября", "декабря"];

function monthNumber(label: string) {
  const index = russianMonths.indexOf(label.toLowerCase());
  if (index < 0) throw new Error("Unrecognized judo event month");
  return String(index + 1);
}

function judoDates(date: string, label: string) {
  const startsOn = civilDate(date);
  // The regional calendar publishes 4 декабря 2026, 4–5 декабря 2026, and 31 января — 1 февраля 2027.
  const days = /^(\d{1,2})(?: ([а-яё]+)(?: (\d{4}))?)?(?:\s*[-–—]\s*(\d{1,2}))? ([а-яё]+) (\d{4})$/iu.exec(label);
  if (!days || (days[2] && !days[4])) throw new Error("Unrecognized judo event dates");
  const startYear = days[3] ?? (days[2] ? startsOn.slice(0, 4) : days[6]!);
  if (dayInMonth(startYear, monthNumber(days[2] ?? days[5]!), days[1]!) !== startsOn) {
    throw new Error("Mismatched judo event dates");
  }
  const endsOn = days[4] ? validEnd(startsOn, dayInMonth(days[6]!, monthNumber(days[5]!), days[4])) : null;
  return { startsOn, endsOn };
}

export function parseJudoPage(html: string): TournamentCandidate[] {
  const $ = load(html);
  const calendar = $(".jpnz-fdr-calendar#calendar-fdr");
  if (calendar.length !== 1) throw new Error("Missing national judo calendar");
  const cards = calendar.find(".jpnz-fdr-calendar__grid > article.jpnz-fdr-event");
  if (!cards.length) {
    if (normalizedText(calendar.find(".jpnz-empty-state h2").text()) === "Мероприятий пока нет") return [];
    throw new Error("Missing judo event cards");
  }

  const items: TournamentCandidate[] = [];
  for (const card of cards.get()) {
    const row = $(card);
    const body = row.find(".jpnz-fdr-event__body").first();
    const type = normalizedText(body.find(".jpnz-fdr-event__type").text());
    if (["Семинары", "Тренировочные лагеря"].includes(type)) continue;
    if (type !== "Соревнования") throw new Error("Unrecognized judo event type");
    const title = normalizedText(body.find("h3").text());
    if (!title) throw new Error("Missing judo event title");
    const url = federationURL(row.find("a.jpnz-round-link").first().attr("href"), nationalJudoCalendar,
      nationalJudoHosts, /^\/events\/\d+\/?$/);
    url.search = "";
    url.hash = "";
    const time = row.find(".jpnz-fdr-event__date time").first();
    const dates = judoDates(time.attr("datetime") ?? "", normalizedText(time.text()));
    const facts = body.children("p").map((_, field) => normalizedText($(field).text())).get();
    const location = facts.find(fact => fact.startsWith("Место:"))?.slice("Место:".length).trim() || null;
    const organizer = facts.find(fact => fact.startsWith("Организатор:"))?.slice("Организатор:".length).trim() || null;
    const eventFacts = tournamentFact("Категория", facts.find(fact => fact.startsWith("Категория:"))?.slice("Категория:".length));
    items.push({ sourceKey: url.pathname.replace(/\/$/, ""), title, sports: ["judo"], ...dates,
      location, sourceURL: url.href, organizer, ...(eventFacts.length ? { facts: eventFacts } : {}) });
  }
  return items;
}
