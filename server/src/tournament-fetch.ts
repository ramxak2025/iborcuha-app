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

async function boundedResponseBytes(response: Response, maxBytes: number) {
  if (!response.body) throw new TournamentFetchError("Missing response body");
  const reader = response.body.getReader();
  const parts: Uint8Array[] = [];
  let bytes = 0;
  try {
    if (Number(response.headers.get("content-length")) > maxBytes) throw new TournamentFetchError("Response too large");
    for (let chunk = await reader.read(); !chunk.done; chunk = await reader.read()) {
      bytes += chunk.value.length;
      if (bytes > maxBytes) throw new TournamentFetchError("Response too large");
      parts.push(chunk.value);
    }
    return Buffer.concat(parts, bytes);
  } finally {
    await reader.cancel().catch(() => undefined);
    reader.releaseLock();
  }
}

async function boundedResponseText(response: Response, maxBytes: number) {
  const encoding = /charset\s*=\s*["']?(?:windows-1251|cp1251)\b/i.test(response.headers.get("content-type") ?? "")
    ? "windows-1251" : "utf-8";
  return new TextDecoder(encoding, { fatal: true }).decode(await boundedResponseBytes(response, maxBytes));
}

export const tournamentPosterMaxBytes = 1_000_000;

function rasterType(data: Buffer) {
  if (data.length < 12) return;
  if (data[0] === 255 && data[1] === 216 && data[2] === 255 && data.at(-2) === 255 && data.at(-1) === 217) return "image/jpeg";
  if (data.subarray(0, 8).toString("hex") === "89504e470d0a1a0a") return "image/png";
  if (data.toString("ascii", 0, 4) === "RIFF" && data.toString("ascii", 8, 12) === "WEBP" && data.readUInt32LE(4) + 8 === data.length) {
    return "image/webp";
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

  async function download(raw: string, accept: string, robots?: ReturnType<typeof robotsParser>,
                          allowsPath?: (url: string) => boolean): Promise<Response | null> {
    let url = allowedURL(raw, origin);
    for (let hop = 0; hop <= 3; hop++) {
      if (robots && robots.isAllowed(url, agent) !== true) throw new TournamentFetchError("Source blocks this calendar path");
      if (allowsPath && !allowsPath(url)) throw new TournamentFetchError("Unexpected source image path");
      const delay = crawlDelay - (Date.now() - lastRequestAt);
      if (delay > 0) await pause(delay, undefined, { signal: deadline });
      await options.beforeRequest?.(crawlDelay, deadline);
      lastRequestAt = Date.now();
      const requestSignal = AbortSignal.any([deadline, AbortSignal.timeout(requestTimeout)]);
      let response: Response;
      try {
        response = await request(url, {
          redirect: "manual", credentials: "omit", signal: requestSignal,
          headers: { "user-agent": `${agent}/1.0 (+https://iborcuha.ru/support)`, accept },
        });
      } catch {
        throw new TournamentFetchError(requestSignal.aborted ? "Source request timed out or stopped" : "Source network request failed");
      }
      if (!response.ok) {
        await response.body?.cancel().catch(() => undefined);
        if (!robots && (response.status === 404 || response.status === 410)) return null;
        const target = response.headers.get("location");
        if (redirects.has(response.status) && target) {
          url = allowedURL(target, url);
          continue;
        }
        throw new TournamentFetchError(`Source returned HTTP ${response.status}`, retryAfter(response));
      }
      return response;
    }
    throw new TournamentFetchError("Too many source redirects");
  }

  let policy: ReturnType<typeof robotsParser> | undefined;
  async function currentPolicy() {
    if (++pages > 24) throw new TournamentFetchError("Source page limit reached");
    if (!policy) {
      const robots = await download(robotsURL, "text/plain");
      if (robots && !/^text\/plain\b/i.test(robots.headers.get("content-type") ?? "")) {
        await robots.body?.cancel().catch(() => undefined);
        throw new TournamentFetchError("Unexpected source content type");
      }
      policy = robotsParser(robotsURL, robots ? await boundedResponseText(robots, 512_000) : "");
      const requestedDelay = policy.getCrawlDelay(agent) ?? 0;
      if (requestedDelay > 120) throw new TournamentFetchError("Source crawl delay exceeds sync budget", requestedDelay);
      crawlDelay = Math.max(crawlDelay, requestedDelay * 1000);
    }
    return policy;
  }

  async function readPage(url: string) {
    const response = await download(url, "text/html, application/xhtml+xml", await currentPolicy());
    if (!response || !/^(?:text\/html|application\/xhtml\+xml)\b/i.test(response.headers.get("content-type") ?? "")) {
      await response?.body?.cancel().catch(() => undefined);
      throw new TournamentFetchError("Unexpected source content type");
    }
    return boundedResponseText(response, 2_500_000);
  }

  async function readPoster(url: string, allowsPath: (candidate: string) => boolean) {
    const response = await download(url, "image/jpeg,image/png,image/webp", await currentPolicy(), allowsPath);
    const declaredType = response?.headers.get("content-type")?.split(";", 1)[0]?.trim().toLowerCase();
    if (!response || !["image/jpeg", "image/png", "image/webp"].includes(declaredType ?? "")) {
      await response?.body?.cancel().catch(() => undefined);
      throw new TournamentFetchError("Unexpected source image content type");
    }
    const content = await boundedResponseBytes(response, tournamentPosterMaxBytes);
    const contentType = rasterType(content);
    if (!contentType || contentType !== declaredType) throw new TournamentFetchError("Unexpected source image bytes");
    return { content, contentType };
  }

  return Object.assign(readPage, { readPoster });
}
