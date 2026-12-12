export const tournamentSports = ["bjj", "grappling", "sambo", "judo", "jujitsu", "wrestling"] as const;
export type SportID = typeof tournamentSports[number];

export interface TournamentFact {
  label: string;
  value: string;
}

export interface TournamentDetails {
  facts: TournamentFact[];
  registrationURL: string | null;
  registrationEndsOn: string | null;
  posterURL?: string;
}

export interface TournamentCandidate {
  sourceKey: string;
  title: string;
  sports: SportID[];
  startsOn: string;
  endsOn: string | null;
  location: string | null;
  sourceURL: string;
  organizer: string | null;
  facts?: TournamentFact[];
  registrationURL?: string | null;
  posterURL?: string;
  posterThumbnailURL?: string;
}

export interface TournamentPage {
  items: TournamentCandidate[];
  cancelledKeys?: string[];
}

export type ReadTournamentPage = (url: string) => Promise<string>;

export interface TournamentSource {
  id: string;
  name: string;
  entryURL: string;
  linkHosts: readonly string[];
  load(read: ReadTournamentPage, today: string): Promise<TournamentPage>;
}

export function tournamentFact(label: string, value: string | undefined): TournamentFact[] {
  const text = value && normalizeTournamentFactValue(value);
  return text ? [{ label, value: text }] : [];
}

export function normalizeTournamentFactValue(value: string) {
  const lines = value.split(/\r\n?|\n/u).map(line => line.replace(/\s+/gu, " ").trim()).filter(Boolean);
  const normalized = lines.join("\n");
  return lines.length <= 6 && normalized.length > 0 && normalized.length <= 180 ? normalized : undefined;
}
