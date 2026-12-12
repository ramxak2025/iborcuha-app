import { load } from "cheerio/slim";
import { date } from "./http.js";
import { type SportID, type TournamentCandidate, type TournamentPage } from "./tournament-types.js";

const englishMonths = "january february march april may june july august september october november december".split(" ");
const russianMonths = "января февраля марта апреля мая июня июля августа сентября октября ноября декабря".split(" ");
const monthPattern = [...englishMonths, ...russianMonths].join("|");
const namedDate = new RegExp(`(?<![\\p{L}\\d])(?:(\\d{1,2})\\s*(?:(${monthPattern})(?:\\s+(20\\d{2}))?\\s*)?[-–—]\\s*)?` +
  `(\\d{1,2})\\s+(${monthPattern})\\s+(20\\d{2})(?!\\d)`, "iu");

function clean(value: string) {
  return value.replace(/\s+/gu, " ").trim();
}

function isoDay(year: number, month: number, day: number) {
  return `${year}-${String(month).padStart(2, "0")}-${String(day).padStart(2, "0")}`;
}

function monthNumber(label: string) {
  return Math.max(englishMonths.indexOf(label), russianMonths.indexOf(label)) + 1;
}

function dateSpan(value: string): Pick<TournamentCandidate, "startsOn" | "endsOn"> | undefined {
  const found = namedDate.exec(value);
  if (!found) return;
  const [, firstDay, firstMonth, firstYear, lastDay, lastMonth, lastYear] = found;
  const month = monthNumber(lastMonth!.toLowerCase());
  const year = Number(lastYear);
  const startingMonth = firstMonth ? monthNumber(firstMonth.toLowerCase()) : month;
  const startingYear = firstYear ? Number(firstYear) : startingMonth > month ? year - 1 : year;
  const startsOn = isoDay(startingYear, startingMonth, Number(firstDay ?? lastDay));
  const end = isoDay(year, month, Number(lastDay));
  if (!date.safeParse(startsOn).success || !date.safeParse(end).success || end < startsOn) return;
  return { startsOn, endsOn: startsOn === end ? null : end };
}

function shakaSports(title: string): SportID[] {
  if (/\b(?:mma|pankration|open\s*mat|fight\s+night|combat\s+sambo)\b|(?:^|[^а-яё])мма(?:[^а-яё]|$)|панкратион|семинар|тренировочн[а-яё]* сбор|открыт[а-яё]+ ков[её]р|боев[а-яё]+ самбо|боев[а-яё]+ джиу/iu.test(title)) return [];

  const brazilian = /\b(?:bjj|ajp|rgsa)\b|бразильск[а-яё]+\s+джиу/iu.test(title);
  const grappling = /\b(?:grappling|adcc|submission\s+only|luta\s+livre)\b|гр[еэ]пп?линг/iu.test(title);
  const jujitsu = /\b(?:jujitsu|jiu[\s-]*jitsu|jjif)\b|джиу[\s–—-]*джитсу/iu.test(title);
  const sports: SportID[] = [];
  if (brazilian) sports.push("bjj");
  if (grappling) sports.push("grappling");
  if (/\bsambo\b|самбо/iu.test(title)) sports.push("sambo");
  if (/\bjudo\b|дзюдо/iu.test(title)) sports.push("judo");
  if (jujitsu && !brazilian) sports.push("jujitsu");
  if (!grappling && /\bwrestling\b|(?:вольн[а-яё]+|греко-римск[а-яё]+|спортивн[а-яё]+)\s+борьб/iu.test(title)) sports.push("wrestling");
  if (!sports.length && /\bgi\s*[+&/]\s*no[-\s]*gi\b/iu.test(title)) sports.push("bjj");
  return sports;
}

function shakaEventId(href: string | undefined) {
  const url = href && URL.parse(href, "https://shakasports.com/bjj");
  if (!url || !["https://shakasports.com", "https://www.shakasports.com"].includes(url.origin)) return;
  return /^\/event\/(\d{1,12})(?:\/lang\/(?:ru|en))?\/?$/.exec(url.pathname)?.[1];
}

export function parseShakaPage(html: string): TournamentPage {
  const $ = load(html);
  const cards = $(".card-list .card");
  const sectionName = clean($("h1.section-title").text());
  if (!/BJJ\s*\/\s*Grappling\s*\/\s*(?:борьба|wrestling)/i.test(sectionName) || !cards.length) {
    throw new Error("Unrecognized Shaka event listing");
  }

  const items = new Map<string, TournamentCandidate>();
  const cancelled = new Set<string>();
  let classified = 0;
  let undated = 0;
  for (const element of cards) {
    const card = $(element);
    const heading = card.find(".card-title a[href]").first();
    const href = heading.attr("href");
    if (href === "/add") continue;
    const id = shakaEventId(href);
    const title = clean(heading.text());
    if (!id || !title) throw new Error("Incomplete Shaka competition card");
    const calendar = card.find(".card-date");
    const label = clean(calendar.text());
    if (/отмена\s+турнира|турнир\s+отмен[её]н|\bcancell?ed\b/iu.test(label)) {
      cancelled.add(id);
      continue;
    }
    const sports = shakaSports(title);
    if (!sports.length) continue;
    classified++;

    const calendarDays = calendar.find("time[datetime]").toArray()
      .map(time => $(time).attr("datetime")?.slice(0, 10) ?? "")
      .filter(day => date.safeParse(day).success).sort();
    const startsOn = calendarDays[0];
    const endsOn = calendarDays.at(-1);
    const dates = startsOn && endsOn ? { startsOn, endsOn: startsOn === endsOn ? null : endsOn } : dateSpan(label);
    if (!dates) {
      undated++;
      continue;
    }
    const location = clean(card.find(".card-adress").text());
    if (!items.has(id)) items.set(id, { sourceKey: id, title, sports, ...dates, location: location || null,
      sourceURL: `https://shakasports.com/event/${id}`, organizer: null });
  }
  if (undated * 2 > classified) throw new Error("Dates missing from Shaka event listing");
  return { items: [...items.values()].filter(item => !cancelled.has(item.sourceKey)), cancelledKeys: [...cancelled] };
}

export function parseACBJJPage(html: string): TournamentPage {
  const $ = load(html);
  const program = $(".fight-program .program-events");
  const cards = program.find("article.evt");
  if (program.length !== 1 || !cards.length) throw new Error("Unrecognized ACBJJ competition program");

  const venue = clean($(".fight-venue").first().text().replace(/↗/g, ""));
  const city = clean($(".fight-date [data-i18n=city]").first().text());
  const items = cards.toArray().map(element => {
    const card = $(element);
    const title = clean(card.find(".evt-name").text());
    const formats = clean(card.find(".evt-format").text());
    const dates = dateSpan(clean(card.find(".evt-date").text()));
    const link = URL.parse(card.find(".evt-link").attr("href") ?? "", "https://acbjj.com/");
    const sourceKey = link?.origin === "https://acbjj.smoothcomp.com" && /^\/[a-z]{2}\/event\/(\d+)(?:\/|$)/.exec(link.pathname)?.[1];
    const schedule = card.find(".schedule-day time[datetime]").toArray().map(time => $(time).attr("datetime")!).sort();
    if (!title || !dates || !sourceKey || !/\bGI\b/i.test(formats) ||
        (schedule.length && (schedule[0] !== dates.startsOn || schedule.at(-1) !== (dates.endsOn ?? dates.startsOn)))) {
      throw new Error("Incomplete ACBJJ competition card");
    }
    const guide = URL.parse(card.find(".schedule-guide-link").attr("href") ?? "", "https://acbjj.com/");
    const guideURL = guide?.origin === "https://acbjj.com" && guide.pathname === "/athletes/" && guide.searchParams.has("event");
    const publishedVenue = venue && card.find("img[alt]").first().attr("alt")?.includes(venue) ? venue : "";
    return { sourceKey, title: /^acbjj\b/i.test(title) ? title : `ACBJJ ${title}`, sports: ["bjj" as const], ...dates,
      location: [city, publishedVenue].filter(Boolean).join(", ") || null,
      sourceURL: guideURL ? guide.href : `https://acbjj.smoothcomp.com/en/event/${sourceKey}`, organizer: "ACBJJ" };
  });
  return { items };
}
