import { setTimeout as pause } from "node:timers/promises";
import robotsParser from "robots-parser";

const agent = "MatoriEventCalendar";
const requestTimeout = 8_000;
const redirects = new Set([301, 302, 303, 307, 308]);

export class TournamentFetchError extends Error {
  constructor(message: string, readonly retryAfterSeconds = 0) {
    super(message);
  }
}

function retryAfter(response: Response) {
  const header = response.headers.get("retry-after") ?? "";
  const value = /^\d{1,8}$/.test(header) ? Number(header) : (Date.parse(header) - Date.now()) / 1000;
  return Number.isFinite(value) && value > 0 ? Math.ceil(value) : 0;
}

async function boundedResponseText(response: Response, maxBytes: number) {
  if (!response.body) throw new TournamentFetchError("Missing response body");
  const reader = response.body.getReader();
  const encoding = /charset\s*=\s*["']?(?:windows-1251|cp1251)\b/i.test(response.headers.get("content-type") ?? "")
    ? "windows-1251" : "utf-8";
  const decoder = new TextDecoder(encoding, { fatal: true });
  const parts: string[] = [];
  let bytes = 0;
  try {
    if (Number(response.headers.get("content-length")) > maxBytes) throw new TournamentFetchError("Response too large");
    for (let chunk = await reader.read(); !chunk.done; chunk = await reader.read()) {
      bytes += chunk.value.length;
      if (bytes > maxBytes) throw new TournamentFetchError("Response too large");
      parts.push(decoder.decode(chunk.value, { stream: true }));
    }
    parts.push(decoder.decode());
    return parts.join("");
  } finally {
    await reader.cancel().catch(() => undefined);
    reader.releaseLock();
  }
}

export function createTournamentPageReader(entryURL: string, signal: AbortSignal, request: typeof fetch = fetch, options: {
  minimumDelay?: number;
  budget?: number;
  beforeRequest?: (delay: number, signal: AbortSignal) => Promise<void>;
} = {}) {
  const origin = new URL(entryURL).origin;
  const robotsURL = new URL("/robots.txt", origin).href;
  const deadline = AbortSignal.any([signal, AbortSignal.timeout(options.budget ?? 150_000)]);
  let lastRequestAt = 0;
  let crawlDelay = options.minimumDelay ?? 300;
  let pages = 0;

  function allowedURL(raw: string, base: string) {
    const url = URL.parse(raw, base);
    if (!url || url.protocol !== "https:" || url.origin !== origin || url.username || url.password || url.href.length > 2048) {
      throw new TournamentFetchError("Unexpected source origin");
    }
    url.hash = "";
    return url.href;
  }

  async function download(raw: string, robots?: ReturnType<typeof robotsParser>): Promise<string> {
    let url = allowedURL(raw, origin);
    for (let hop = 0; hop <= 3; hop++) {
      if (robots && robots.isAllowed(url, agent) !== true) throw new TournamentFetchError("Source blocks this calendar path");
      const delay = crawlDelay - (Date.now() - lastRequestAt);
      if (delay > 0) await pause(delay, undefined, { signal: deadline });
      await options.beforeRequest?.(crawlDelay, deadline);
      lastRequestAt = Date.now();
      const requestSignal = AbortSignal.any([deadline, AbortSignal.timeout(requestTimeout)]);
      let response: Response;
      try {
        response = await request(url, {
          redirect: "manual", credentials: "omit", signal: requestSignal,
          headers: { "user-agent": `${agent}/1.0 (+https://iborcuha.ru/support)`, accept: robots ? "text/html, application/xhtml+xml" : "text/plain" },
        });
      } catch {
        throw new TournamentFetchError(requestSignal.aborted ? "Source request timed out or stopped" : "Source network request failed");
      }
      if (!response.ok) {
        await response.body?.cancel().catch(() => undefined);
        if (!robots && (response.status === 404 || response.status === 410)) return "";
        const target = response.headers.get("location");
        if (redirects.has(response.status) && target) {
          url = allowedURL(target, url);
          continue;
        }
        throw new TournamentFetchError(`Source returned HTTP ${response.status}`, retryAfter(response));
      }
      const contentType = response.headers.get("content-type") ?? "";
      const matches = robots ? /^(?:text\/html|application\/xhtml\+xml)\b/i : /^text\/plain\b/i;
      if (!matches.test(contentType)) {
        await response.body?.cancel().catch(() => undefined);
        throw new TournamentFetchError("Unexpected source content type");
      }
      return boundedResponseText(response, robots ? 2_500_000 : 512_000);
    }
    throw new TournamentFetchError("Too many source redirects");
  }

  let policy: ReturnType<typeof robotsParser> | undefined;
  return async (url: string) => {
    if (++pages > 24) throw new TournamentFetchError("Source page limit reached");
    if (!policy) {
      policy = robotsParser(robotsURL, await download(robotsURL));
      const requestedDelay = policy.getCrawlDelay(agent) ?? 0;
      if (requestedDelay > 120) throw new TournamentFetchError("Source crawl delay exceeds sync budget", requestedDelay);
      crawlDelay = Math.max(crawlDelay, requestedDelay * 1000);
    }
    return download(url, policy);
  };
}
