export type SourceKind = 'brief' | 'table';
export type Project = 'methods' | 'field';
export type Source = {
  kind: SourceKind;
  title: string;
  filename: string;
  origin: 'sample' | 'box';
  revision: string;
  rows: string[][];
  anchor: number;
  problem?: string;
};
export type Section = {
  id: string;
  title: string;
  text: string;
  revision: number;
};
export type Activity = {
  id: string;
  at: number;
  device: string;
  label: string;
  section: string;
  citation?: { title: string; origin: Source['origin']; revision: string; line: number };
  before?: string;
  after?: string;
};
export type Space = {
  id: string;
  project: Project;
  title: string;
  document: string;
  sections: Section[];
  question: {
    by: string;
    role: string;
    text: string;
    section: string;
    resolved: boolean;
  };
  focus: { section: string; source: SourceKind };
  sources: Record<SourceKind, Source>;
  activity: Activity[];
  version: number;
};
export type Client = {
  id: string;
  label: string;
  lastSeen: number;
};
export type Snapshot = {
  account: string;
  device: string;
  devices: Client[];
  spaces: Pick<Space, 'id' | 'project' | 'title'>[];
  space: Space;
  selected: string;
  checkedAt: number;
  suggestion: { task: string; evidence: string; section: string; source: SourceKind } | null;
};
export type Edit = {
  operation: string;
  section: string;
  base: number;
  source: SourceKind;
  text: string;
};
export type Draft = Edit & {
  original: string;
  state: 'writing' | 'pending' | 'review';
};
export type Invite = { code: string; expires: number; kind: 'pair' | 'box' };
export type Reply = { data: Snapshot; invite?: Invite; conflict?: boolean };
