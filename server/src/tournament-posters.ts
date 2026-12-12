export function tournamentPosterURL(raw: string | undefined, publisherURL: string, hosts: readonly string[], path: RegExp) {
  if (!raw || raw.length > 1500 || /[\r\n\t\\]/.test(raw)) return undefined;
  const url = URL.parse(raw, publisherURL);
  if (!url || url.protocol !== "https:" || url.port || url.username || url.password || !hosts.includes(url.hostname) ||
      !path.test(url.pathname) || /%(?![0-9a-f]{2})/i.test(url.pathname) || /%(?:00|2f|5c)/i.test(url.pathname) || !/\.(?:png|jpe?g|webp)$/i.test(url.pathname)) return undefined;
  url.search = "";
  url.hash = "";
  return url.href.length <= 2048 ? url.href : undefined;
}

export function shakaPosterURL(raw: string | undefined, publisherURL = "https://shakasports.com/") {
  return tournamentPosterURL(raw, publisherURL, ["shakasports.com"], /^\/images\/(?:rsz_)?\d{9,14}_[^/]+$/);
}

export function acbjjPosterURL(raw: string | undefined) {
  return tournamentPosterURL(raw, "https://acbjj.com/", ["acbjj.com"], /^\/acbjj\d+\/[A-Za-z0-9_-]+\.[A-Za-z]+$/i);
}

export function shakaPosterIdentity(url: string) {
  return new URL(url).pathname.replace(/%[a-f0-9]{2}/gi, match => match.toUpperCase()).replace("/images/rsz_", "/images/").replace(/\.[a-z]+$/i, "");
}

interface PosterMarkup {
  displayed: (string | undefined)[];
  linked: (string | undefined)[];
  srcsets: (string | undefined)[];
}

function selectPosters({ displayed, linked, srcsets }: PosterMarkup, verify: (raw: string | undefined) => string | undefined,
                       identify: (url: string) => string, naturalWidth: (url: string) => number): { posterURL?: string; posterThumbnailURL?: string } {
  const sources = srcsets.flatMap(srcset => (srcset ?? "").split(",").flatMap<{ url: string; width: number; density?: number }>(entry => {
    const [path, descriptor = "1x", extra] = entry.trim().split(/\s+/);
    const url = verify(path);
    if (!url || extra) return [];
    if (/^[1-9]\d{1,4}w$/.test(descriptor)) return [{ url, width: Number(descriptor.slice(0, -1)) }];
    if (/^(?:[1-9]\d*(?:\.\d+)?|0\.\d+)x$/.test(descriptor)) {
      const density = Number(descriptor.slice(0, -1));
      if (density > 0 && density <= 8) return [{ url, width: naturalWidth(url), density }];
    }
    return [];
  }));
  const shown = displayed.map(verify).filter(url => url !== undefined);
  const links = linked.map(verify).filter(url => url !== undefined);
  const main = shown[0] ?? sources[0]?.url ?? links[0];
  if (!main) return {};
  const identity = identify(main);
  const sameArt = (url: string) => identify(url) === identity;
  const advertised = new Map<string, number>();
  const baseline = naturalWidth(main);
  for (const { url, width, density } of sources.filter(source => sameArt(source.url))) {
    const size = density ? Math.max(width, (Number.isFinite(baseline) && baseline > 0 ? baseline : 1) * density) : width;
    advertised.set(url, Math.max(advertised.get(url) ?? 0, size));
  }
  const ranked = [...new Set([...shown, ...links, ...advertised.keys()].filter(sameArt))]
    .map(url => [url, advertised.get(url) ?? naturalWidth(url)] as const)
    .sort((a, b) => b[1] - a[1]);
  const posterURL = ranked[0]![0];
  const previewSizes = ranked.slice(1).filter(([, width]) => width >= 640 && width <= 1_600);
  const preferredPreview = previewSizes.findLast(([, width]) => width >= 1_080) ?? previewSizes[0];
  const thumbnail = preferredPreview?.[0]
    ?? shown.find(url => url !== posterURL && sameArt(url) && naturalWidth(url) < naturalWidth(posterURL));
  return { posterURL, ...(thumbnail ? { posterThumbnailURL: thumbnail } : {}) };
}

export function shakaPosters(markup: PosterMarkup, publisherURL: string) {
  return selectPosters(markup, raw => shakaPosterURL(raw, publisherURL), shakaPosterIdentity,
    url => new URL(url).pathname.startsWith("/images/rsz_") ? 0 : Infinity);
}

export function acbjjPosters(markup: PosterMarkup) {
  return selectPosters(markup, acbjjPosterURL,
    url => url.replace(/(?:-\d{2,5})?\.[a-z]+$/i, ""),
    url => Number(/-(\d{2,5})\.[a-z]+$/i.exec(url)?.[1]) || Infinity);
}
