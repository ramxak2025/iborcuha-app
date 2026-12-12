import { load, type Cheerio, type CheerioAPI } from "cheerio/slim";
import type { AnyNode } from "domhandler";
import { date } from "./http.js";
import { acbjjPosters, shakaPosterIdentity, shakaPosters, shakaPosterURL } from "./tournament-posters.js";
import { tournamentFact, type SportID, type TournamentCandidate, type TournamentDetails, type TournamentPage } from "./tournament-types.js";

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

function displayDay(day: string, withYear = false) {
  const [year, month, number] = day.split("-").map(Number);
  return `${number} ${russianMonths[month! - 1]}${withYear ? ` ${year}` : ""}`;
}

function giFormat(text: string) {
  const noGi = /\bno[\s‑–-]*gi\b|(?:^|[^а-яё])но[\s-]*ги(?:[^а-яё]|$)/iu.test(text);
  const gi = /\bgi\b|(?:^|[^а-яё])ги(?:[^а-яё]|$)/iu.test(text.replace(/\bno[\s‑–-]*gi\b|но[\s-]*ги/giu, ""));
  return [gi ? "Gi" : "", noGi ? "No-Gi" : ""].filter(Boolean).join(" · ");
}

function publishedAgeGroups(text: string) {
  const both = /дет(?:и|ей|ский|ских)\s+и\s+взросл[а-яё]+|\bkids\b.*\badults\b|\badults\b.*\bkids\b/iu.test(text);
  if (both) return "Дети и взрослые";
  const age = /(?:дет[а-яё]*|юнош[а-яё]*|девуш[а-яё]*|юниор[а-яё]*|спортсмен[а-яё]*)\s+(?:до|от)\s+\d{1,2}\s+(?:лет|года)/iu.exec(text)?.[0];
  return age ?? (/(?:детский турнир|детский день борьбы)/iu.test(text) ? "Дети" : undefined);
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

function posterMarkup($: CheerioAPI, image: Cheerio<AnyNode>) {
  const sources = image.parent("picture").children("source").toArray();
  return {
    displayed: [image.attr("src"), image.attr("data-src"), image.attr("data-lazy-src")],
    linked: [image.closest("a[href]").attr("href"), ...["data-original", "data-full", "data-fullsize", "data-large", "data-zoom-image"]
      .map(attribute => image.attr(attribute))],
    srcsets: [image.attr("srcset"), image.attr("data-srcset"), ...sources.flatMap(source => [
      $(source).attr("srcset"), $(source).attr("data-srcset"),
    ])],
  };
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
  const posterOwners = new Map<string, Set<string>>();
  const cardPosters = new Map<string, ReturnType<typeof shakaPosters>>();
  for (const card of cards) {
    const item = $(card);
    const id = shakaEventId(item.find(".card-title a[href]").first().attr("href"));
    const image = item.find(".card-thumb > img, .card-thumb > picture > img, .card-thumb > a[href] > img, .card-thumb > a[href] > picture > img").first();
    if (!id || !image.length) continue;
    const link = image.closest("a[href]").attr("href");
    if (link && shakaEventId(link) !== id && !shakaPosterURL(link)) continue;
    const posters = shakaPosters(posterMarkup($, image), "https://shakasports.com/bjj");
    if (!posters.posterURL || (shakaEventId(link) !== id && shakaPosterIdentity(shakaPosterURL(link) ?? posters.posterURL) !== shakaPosterIdentity(posters.posterURL))) continue;
    const identity = shakaPosterIdentity(posters.posterURL);
    const owners = posterOwners.get(identity) ?? new Set<string>();
    owners.add(id);
    posterOwners.set(identity, owners);
    cardPosters.set(id, posters);
  }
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
    const early = /ранняя регистрация|early registration/iu.test(clean(card.find(".badge-action-3").text()));
    const cutoff = early ? /^(20\d\d-\d\d-\d\d) (\d\d:\d\d):\d\d[+-]\d\d:\d\d$/.exec(card.find(".countdown").attr("data-end") ?? "") : null;
    const rules = /\b(?:ADCC|AJP|JJIF|IBJJF|UWW)\b/i.exec(title)?.[0].toUpperCase();
    const facts = [...tournamentFact("Формат", giFormat(title)), ...tournamentFact("Участники", publishedAgeGroups(title)),
      ...tournamentFact("Правила", rules),
      ...tournamentFact("Ранняя регистрация до", cutoff && date.safeParse(cutoff[1]).success ? `${displayDay(cutoff[1]!, true)}, ${cutoff[2]}` : undefined)];
    const poster = cardPosters.get(id);
    if (!items.has(id)) items.set(id, { sourceKey: id, title, sports, ...dates, location: location || null,
      sourceURL: `https://shakasports.com/event/${id}`, organizer: null, ...(facts.length ? { facts } : {}),
      ...(poster?.posterURL && posterOwners.get(shakaPosterIdentity(poster.posterURL))?.size === 1 ? poster : {}) });
  }
  if (undated * 2 > classified) throw new Error("Dates missing from Shaka event listing");
  return { items: [...items.values()].filter(item => !cancelled.has(item.sourceKey)), cancelledKeys: [...cancelled] };
}

export function parseShakaDetail(html: string, event: Pick<TournamentCandidate, "sourceKey" | "title" | "startsOn" | "posterURL">): TournamentDetails {
  const $ = load(html);
  const widget = $(".single .widget.info").first();
  const info = $(".single .section-body").first();
  const title = clean($("main .section-title").first().text());
  if (title.toLowerCase() !== event.title.toLowerCase() || !widget.length || !info.length ||
      !$("a[href]").toArray().some(link => shakaEventId($(link).attr("href")) === event.sourceKey)) {
    throw new Error("Unrecognized Shaka event detail");
  }
  const publishedDate = dateSpan(clean(widget.find("svg.s-calendar").closest("li").text()));
  if (publishedDate && publishedDate.startsOn !== event.startsOn) throw new Error("Shaka event date has changed");
  info.find("br").replaceWith("\n");
  const lines = info.text().split("\n").map(clean);
  const category = clean(widget.find("svg.s-user").closest("li").text());
  const rules = (/^(?:правила|rules)\s+(ADCC|AJP|JJIF|IBJJF|UWW)$/iu.exec(category)?.[1] ??
    lines.map(line => /^турнир будет проходить по правилам (?:лиги\s+)?(ADCC|AJP|JJIF|IBJJF|UWW)(?:[.!]|$)/iu.exec(line)).find(Boolean)?.[1])?.toUpperCase();
  const cutoffText = lines.find(line => /^регистрация\s+(?:заканчивается|завершается|до\s|завершится)/iu.test(line)) ??
    lines.find(line => /^поздняя регистрация до\s+/iu.test(line));
  const cutoff = cutoffText ? dateSpan(cutoffText) : undefined;
  const cutoffClock = cutoffText?.match(/\b([01]?\d|2[0-3]):([0-5]\d)\b/);
  const namedDay = cutoffText && new RegExp(`(?:^|\\s)(\\d{1,2})\\s+(${monthPattern})(?![\\p{L}\\d])`, "iu").exec(cutoffText);
  const cutoffWithoutYear = namedDay && monthNumber(namedDay[2]!.toLowerCase()) === Number(event.startsOn.slice(5, 7))
    ? `${event.startsOn.slice(0, 8)}${namedDay[1]!.padStart(2, "0")}` : undefined;
  const cutoffDay = cutoff?.startsOn ?? (cutoffWithoutYear && cutoffWithoutYear <= event.startsOn && date.safeParse(cutoffWithoutYear).success
    ? cutoffWithoutYear : undefined);
  const cutoffLabel = cutoff?.startsOn ? displayDay(cutoff.startsOn, true) : namedDay ? `${namedDay[1]} ${namedDay[2]!.toLowerCase()}` : undefined;
  const deadlineLabel = cutoffLabel ? `${cutoffLabel}${cutoffClock ? `, ${cutoffClock[1]!.padStart(2, "0")}:${cutoffClock[2]}` : ""}` : undefined;
  const start = lines.map(line => /^начало\s+(?:соревнований|турнира)\s*[:–-]?\s*(?:в\s+)?([01]?\d|2[0-3])[:.]([0-5]\d)\b/iu.exec(line) ??
    /^([01]?\d|2[0-3])[:.]([0-5]\d)\s*[-–—]\s*начало\s+(?:соревнований|турнира)/iu.exec(line)).find(Boolean);
  const weighIn = lines.map(line => /^взвешивание(?:\s|:).*?(?:\sс\s+|:\s*)([01]?\d|2[0-3])[:.]([0-5]\d)\s*(?:до|[-–—])\s*([01]?\d|2[0-3])[:.]([0-5]\d)\b/iu.exec(line)).find(Boolean);
  const ageGroups = publishedAgeGroups(category) ?? (lines.some(line => /^дети:/iu.test(line)) && lines.some(line => /^взрослые:/iu.test(line))
    ? "Дети и взрослые" : undefined);
  const facts = [
    ...tournamentFact("Формат", giFormat(category)),
    ...tournamentFact("Правила", rules),
    ...tournamentFact("Участники", ageGroups),
    ...tournamentFact("Регистрация до", deadlineLabel),
    ...tournamentFact("Начало соревнований", start ? `${start[1]!.padStart(2, "0")}:${start[2]}` : undefined),
    ...tournamentFact("Взвешивание", weighIn ? `${weighIn[1]!.padStart(2, "0")}:${weighIn[2]}–${weighIn[3]!.padStart(2, "0")}:${weighIn[4]}` : undefined),
  ];
  const explicitlyClosed = lines.some(line => /^(?:регистрация\s+(?:закрыта|завершена|окончена)|registration\s+(?:is\s+)?closed)(?:[.!]|$)/iu.test(line));
  const registrationURL = explicitlyClosed ? null : shakaRegistrationLink(widget.find("a:has(.register_btn)[href]").toArray().map(link => ({
    href: $(link).attr("href")!, text: clean($(link).text()),
  })), event.sourceKey);
  const pageURL = `https://shakasports.com/event/${event.sourceKey}`;
  const listedPoster = shakaPosterURL(event.posterURL);
  let posterURL: string | undefined;
  if (listedPoster) {
    const markup = $(".single img").toArray().map(image => posterMarkup($, $(image)));
    const posters = shakaPosters({
      displayed: [listedPoster, ...markup.flatMap(image => image.displayed)],
      linked: [$('meta[property="og:image"]').attr("content"), ...markup.flatMap(image => image.linked)],
      srcsets: markup.flatMap(image => image.srcsets),
    }, pageURL);
    if (posters.posterURL !== listedPoster) posterURL = posters.posterURL;
  }
  return { facts, registrationURL, registrationEndsOn: cutoffDay ?? null, ...(posterURL ? { posterURL } : {}) };
}

function shakaRegistrationLink(links: { href: string; text: string }[], sourceKey: string) {
  for (const { href, text } of links) {
    if (!/^(?:регистрация на турнир|зарегистрироваться на турнир|tournament registration)(?:\s|[.!]|$)/iu.test(text)) continue;
    const url = URL.parse(href, "https://shakasports.com/");
    if (url?.origin === "https://shakasports.com" && !url.username && !url.password && url.pathname === `/reg/${sourceKey}`) return url.href;
  }
  return null;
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
    const art = card.find(".evt-media img.evt-img").first();
    const alt = clean(art.attr("alt") ?? "");
    const publishedVenue = venue && alt.includes(venue) ? venue : "";
    const artDays = dateSpan(alt);
    const hasEventArt = alt.toLowerCase().includes(title.toLowerCase()) &&
      artDays?.startsOn === dates.startsOn && artDays.endsOn === dates.endsOn;
    const posters = hasEventArt ? acbjjPosters(posterMarkup($, art)) : {};
    const normalizedFormat = [giFormat(formats), /\bBATTLE\b/i.test(formats) ? "Battle" : ""].filter(Boolean).join(" · ");
    const days = card.find(".schedule-day").toArray().map(day => ({
      date: $(day).find("time[datetime]").attr("datetime")!,
      text: clean($(day).find("dd").contents().toArray().map(node => $(node).text()).join(" ")),
    }));
    const age = publishedAgeGroups(days.map(day => day.text).join(" "));
    const startTimes = [...new Set(days.map(day => /\b(\d{2}:\d{2})\s+Dubai time\b/i.exec(day.text)?.[1]).filter(Boolean))];
    const program = days.map(day => {
      if (!date.safeParse(day.date).success) return "";
      let stage = "";
      if (/^finals and third-place bouts/i.test(day.text)) stage = "финалы и схватки за бронзу";
      else if (/\bBattle\b/i.test(day.text)) {
        const formats = giFormat(day.text);
        if (formats) stage = `${formats} и Battle`;
      } else {
        const group = /\bAdults\b/i.test(day.text) ? "взрослые" : /\bKids\b/i.test(day.text) ? "дети" : "";
        const format = giFormat(day.text);
        if (format && group) stage = `${format}, ${group}`;
      }
      return stage ? `${displayDay(day.date)} — ${stage}` : "";
    });
    const facts = [
      ...tournamentFact("Формат", normalizedFormat), ...tournamentFact("Участники", age),
      ...tournamentFact("Расписание", program.length && program.every(Boolean) ? program.join("\n") : undefined),
      ...tournamentFact("Начало", startTimes.length === 1 && days.every(day => day.text.includes(startTimes[0]!)) ? `${startTimes[0]} по времени Дубая` : undefined),
    ];
    const cta = clean(card.find(".evt-cta").text());
    const registrationURL = /^(?:register|registration|регистрация)$/iu.test(cta) &&
      new RegExp(`^/[a-z]{2}/event/${sourceKey}(?:/registration)?/?$`).test(link.pathname) &&
      !link.username && !link.password ? link.href : null;
    return { sourceKey, title: /^acbjj\b/i.test(title) ? title : `ACBJJ ${title}`, sports: ["bjj" as const], ...dates,
      location: [city, publishedVenue].filter(Boolean).join(", ") || null,
      sourceURL: guideURL ? guide.href : `https://acbjj.smoothcomp.com/en/event/${sourceKey}`, organizer: "ACBJJ", facts, registrationURL, ...posters };
  });
  return { items };
}
