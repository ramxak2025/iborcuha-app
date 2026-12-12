export const tournamentSports = ["bjj", "grappling", "sambo", "judo", "jujitsu", "wrestling"] as const;
export type SportID = typeof tournamentSports[number];

export interface TournamentCandidate {
  sourceKey: string;
  title: string;
  sports: SportID[];
  startsOn: string;
  endsOn: string | null;
  location: string | null;
  sourceURL: string;
  organizer: string | null;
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
