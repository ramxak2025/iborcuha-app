import { nextSamboPage, parseJudoPage, parseSamboPage } from "./tournament-federations.js";
import { TournamentFetchError } from "./tournament-fetch.js";
import { parseACBJJPage, parseShakaPage } from "./tournament-promoters.js";
import type { TournamentCandidate, TournamentSource } from "./tournament-types.js";

const months = "january february march april may june july august september october november december".split(" ");
const shakaURL = "https://shakasports.com/bjj";
const acbjjURL = "https://acbjj.com/";
const samboURL = "https://sambo.ru/events/";
const judoURL = "https://judo-pnz.ru/kalendar/";

function calendarMonths(today: string) {
  const [year, month] = today.split("-").map(Number);
  return [0, 1, 2].map(offset => {
    const day = new Date(Date.UTC(year!, month! - 1 + offset, 1));
    return { year: day.getUTCFullYear(), monthIndex: day.getUTCMonth() };
  });
}

function samboPagination(candidate: string, current: URL, nextPage: number) {
  const url = URL.parse(candidate, current);
  if (!url || url.origin !== current.origin || url.pathname !== `/events/page/${nextPage}/` ||
      url.searchParams.get("event-season") !== current.searchParams.get("event-season") ||
      url.searchParams.get("event-month") !== current.searchParams.get("event-month")) {
    throw new Error("Unexpected Sambo calendar pagination");
  }
  return url;
}

export const tournamentSources: TournamentSource[] = [
  { id: "shaka", name: "Shaka Sports", entryURL: shakaURL, linkHosts: ["shakasports.com"],
    async load(read) { return parseShakaPage(await read(shakaURL)); } },
  { id: "acbjj", name: "ACBJJ", entryURL: acbjjURL, linkHosts: ["acbjj.com", "acbjj.smoothcomp.com"],
    async load(read) { return parseACBJJPage(await read(acbjjURL)); } },
  { id: "sambo-russia", name: "Всероссийская федерация самбо", entryURL: samboURL, linkHosts: ["sambo.ru", "www.sambo.ru"],
    async load(read, today) {
      const items: TournamentCandidate[] = [];
      for (const { year, monthIndex } of calendarMonths(today)) {
        let url = new URL(samboURL);
        url.searchParams.set("event-season", String(year));
        url.searchParams.set("event-month", months[monthIndex]!);
        for (let page = 1; ; page++) {
          const html = await read(url.href);
          items.push(...parseSamboPage(html));
          const next = nextSamboPage(html);
          if (!next) break;
          if (page === 8) throw new TournamentFetchError("Sambo calendar exceeds the monthly page limit");
          url = samboPagination(next, url, page + 1);
        }
      }
      return { items };
    } },
  { id: "judo-russia", name: "Федерация дзюдо Пензенской области · календарь ФДР", entryURL: judoURL,
    linkHosts: ["judo.ru", "www.judo.ru"], async load(read, today) {
      const items: TournamentCandidate[] = [];
      for (const { year, monthIndex } of calendarMonths(today)) {
        const url = new URL(judoURL);
        url.searchParams.set("calendar_month", String(monthIndex + 1));
        url.searchParams.set("calendar_year", String(year));
        items.push(...parseJudoPage(await read(url.href)));
      }
      return { items };
    } },
];
