import { invalid } from "./http.js";

const youtubeHosts = new Set(["youtube.com", "www.youtube.com", "m.youtube.com"]);
const youtubeEmbedHosts = new Set(["youtube-nocookie.com", "www.youtube-nocookie.com"]);
const vkHosts = new Set(["vk.com", "www.vk.com", "m.vk.com", "vk.ru", "www.vk.ru", "m.vk.ru",
  "vkvideo.ru", "www.vkvideo.ru", "m.vkvideo.ru"]);
const youtubeId = /^[A-Za-z0-9_-]{11}$/;
const vkOwnerId = /^-?\d{1,19}$/;
const vkVideoId = /^\d{1,10}$/;
const vkToken = /^[A-Za-z0-9_-]{1,256}$/;

function uniqueParam(params: URLSearchParams, name: string) {
  const values = params.getAll(name);
  return values.length === 1 ? values[0] : undefined;
}

function isVKOwnerId(owner: string) {
  if (!vkOwnerId.test(owner)) return false;
  const id = BigInt(owner);
  return id !== 0n && id >= -9223372036854775808n && id <= 9223372036854775807n;
}

function isVKVideoId(video: string) {
  return vkVideoId.test(video) && Number(video) > 0 && Number(video) <= 2147483647;
}

function isVKVideo(token: string) {
  const match = /^(?:video|clip)(-?\d{1,19})_(\d{1,10})$/.exec(token);
  return match !== null && isVKOwnerId(match[1]!) && isVKVideoId(match[2]!);
}

function isVKListPath(path: string) {
  if (["/", "/feed", "/video", "/videos"].includes(path)) return true;
  if (path.startsWith("/videos")) return isVKOwnerId(path.slice("/videos".length));
  return path.startsWith("/wall") && isVKVideo(`video${path.slice("/wall".length)}`);
}

function isSupportedVideo(raw: string): boolean {
  if (!/^https:\/\/[a-z0-9.-]+(?::443)?(?:[/?#]|$)/i.test(raw) || /[\t\r\n\\]/.test(raw)) return false;
  const url = URL.parse(raw);
  if (!url || url.protocol !== "https:" || url.username || url.password || url.port) return false;
  const { hostname, searchParams } = url;
  const path = url.pathname === "/" ? "/" : url.pathname.replace(/\/$/, "");
  if (hostname === "youtu.be" || hostname === "www.youtu.be") return youtubeId.test(path.slice(1));
  if (youtubeHosts.has(hostname)) {
    if (path === "/watch") return youtubeId.test(uniqueParam(searchParams, "v") ?? "");
    return /^\/(?:embed|shorts|live)\/[A-Za-z0-9_-]{11}$/.test(path);
  }
  if (youtubeEmbedHosts.has(hostname)) return /^\/embed\/[A-Za-z0-9_-]{11}$/.test(path);
  if (!vkHosts.has(hostname)) return false;
  if (["hash", "list"].some(name => searchParams.has(name) && !vkToken.test(uniqueParam(searchParams, name) ?? ""))) {
    return false;
  }
  if (path === "/video_ext.php" || path === "/clip_ext.php") {
    return isVKOwnerId(uniqueParam(searchParams, "oid") ?? "") && isVKVideoId(uniqueParam(searchParams, "id") ?? "");
  }
  if (isVKVideo(path.slice(1))) return true;
  const candidate = uniqueParam(searchParams, "z")?.split("/", 1)[0] ?? "";
  return isVKListPath(path) && isVKVideo(candidate);
}

export function requireMaterialVideoURL(url: string) {
  if (!isSupportedVideo(url)) throw invalid("Укажите HTTPS-ссылку на видео YouTube или VK Видео");
}
