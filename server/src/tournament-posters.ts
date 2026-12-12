export function tournamentPosterURL(raw: string | undefined, publisherURL: string, hosts: readonly string[], path: RegExp) {
  if (!raw || raw.length > 1500 || /[\r\n\t\\]/.test(raw)) return undefined;
  const url = URL.parse(raw, publisherURL);
  if (!url || url.protocol !== "https:" || url.port || url.username || url.password || !hosts.includes(url.hostname) ||
      !path.test(url.pathname) || /%(?:00|2f|5c)/i.test(url.pathname) || !/\.(?:png|jpe?g|webp)$/i.test(url.pathname)) return undefined;
  url.search = "";
  url.hash = "";
  return url.href.length <= 2048 ? url.href : undefined;
}

export function shakaPosterURL(raw: string | undefined) {
  return tournamentPosterURL(raw, "https://shakasports.com/", ["shakasports.com"], /^\/images\/(?:rsz_)?\d{9,14}_[^/]+$/);
}

export function acbjjPosters(raw: string | undefined, srcset: string | undefined) {
  const asset = (value: string | undefined) => tournamentPosterURL(value, "https://acbjj.com/", ["acbjj.com"],
    /^\/acbjj\d+\/[A-Za-z0-9_-]+\.[A-Za-z]+$/i);
  const main = asset(raw);
  if (!main) return {};
  // Use only sizes of the same official image, never a sibling card or the ticket show's art.
  const mainStem = main.replace(/-\d+(?=\.[a-z]+$)/i, "");
  const versions = (srcset ?? "").split(",").flatMap(entry => {
    const [path, descriptor] = entry.trim().split(/\s+/);
    const url = asset(path);
    if (!url || url.replace(/-\d+(?=\.[a-z]+$)/i, "") !== mainStem || !/^\d{2,4}w$/.test(descriptor ?? "")) return [];
    return [{ url, width: Number(descriptor!.slice(0, -1)) }];
  }).sort((a, b) => a.width - b.width);
  const posterURL = versions.at(-1)?.url ?? main;
  const thumbnail = versions.find(item => item.width >= 256 && item.width <= 768)?.url;
  return { posterURL, ...(thumbnail && thumbnail !== posterURL ? { posterThumbnailURL: thumbnail } : {}) };
}
