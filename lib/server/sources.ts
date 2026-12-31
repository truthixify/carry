import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { randomUUID } from 'node:crypto';
import { parse } from 'csv-parse/sync';
import type { Project, Snapshot, Source, SourceKind, Space } from '../model.ts';

const samples = {
  methods: { brief: 'assignment-brief.txt', table: 'survey-responses.csv' },
  field: { brief: 'field-guide.txt', table: 'bird-counts.csv' },
};

export function readSource(
  project: Project,
  kind: SourceKind,
  content: string,
  filename: string,
  origin: Source['origin'],
  revision: string,
): Source {
  const methods = project === 'methods';
  const title =
    kind === 'brief'
      ? methods
        ? 'Assignment brief'
        : 'Field guide'
      : methods
        ? 'Survey responses'
        : 'Bird counts';
  const source: Source = { kind, title, filename, origin, revision, rows: [], anchor: -1 };
  try {
    if (!content.trim() || content.includes('\0') || content.length > 65536) throw new Error();
    const rows: string[][] =
      kind === 'brief'
        ? content
            .trimEnd()
            .replace(/^\uFEFF/, '')
            .split(/\r?\n/)
            .map((line) => [line])
        : parse(content, { bom: true, trim: true, skip_empty_lines: true, max_record_size: 4096 });
    if (
      !rows.length ||
      rows.length > 500 ||
      rows[0].length > 12 ||
      (kind === 'table' && (rows.length < 2 || rows[0].length < 2))
    )
      throw new Error();
    source.rows = rows;
    const pattern = methods
      ? kind === 'brief'
        ? /\bincomplete (?:survey )?responses\b/i
        : /\busable responses\b/i
      : kind === 'brief'
        ? /wind direction/i
        : /reed bed/i;
    source.anchor = rows.findIndex(
      (row, index) => (index > 0 || kind === 'brief') && pattern.test(row.join(' ')),
    );
    if (source.anchor < 0) source.problem = 'No matching passage. Check this file and its revision.';
  } catch {
    source.problem = 'Could not read this source. Check the file format and try again.';
  }
  return source;
}

function sampleText(filename: string) {
  return readFileSync(join(process.cwd(), 'samples', filename), 'utf8');
}

export function sampleSource(project: Project, kind: SourceKind, read = sampleText) {
  const filename = samples[project][kind];
  let content = '';
  try {
    content = read(filename);
  } catch {
    /* Return a recoverable source. */
  }
  const source = readSource(project, kind, content, filename, 'sample', 'A');
  if (!content) source.problem = 'Source unavailable. Restore ' + filename + ' and retry.';
  return source;
}

// Only suggest an action when its linked passage actually exists.
export function suggest(space: Space): Snapshot['suggestion'] {
  const {
    question,
    sources: { brief },
  } = space;
  if (question.resolved || brief.problem || !brief.rows[brief.anchor]) return null;
  return {
    task: space.project === 'methods' ? 'Explain the exclusions' : 'Describe the wind conditions',
    section: question.section,
    source: 'brief',
    evidence: brief.rows[brief.anchor][0],
  };
}

export function createSpace(project: Project): Space {
  const methods = project === 'methods';
  const paragraphs = methods
    ? [
        [
          '3.1',
          'Study design',
          'We used a cross-sectional survey to explore how university students balance coursework with part-time employment. The survey was open for two weeks during the spring term.',
        ],
        [
          '3.2',
          'Sampling and selection',
          'We invited undergraduate students from three faculties to complete an online questionnaire. Incomplete responses were excluded from the final analysis.',
        ],
        [
          '3.3',
          'Data analysis',
          'We grouped responses by weekly working hours and compared the time students reported spending on independent study.',
        ],
      ]
    : [
        [
          '1.1',
          'Observation site',
          'At sunrise we walked the east shore from the footbridge to the north bank, stopping at each marked site.',
        ],
        [
          '1.2',
          'Weather conditions',
          'A steady wind moved across the water. Most birds sheltered in the reed bed.',
        ],
        [
          '1.3',
          'Count method',
          'Two observers recorded sightings for ten minutes at each stop, then compared their counts.',
        ],
      ];
  const section = paragraphs[1][0];
  return {
    id: randomUUID(),
    project,
    title: methods ? 'Methods thesis' : 'Field notes',
    document: methods ? 'Research methods' : 'Shoreline survey',
    sections: paragraphs.map(([id, title, text]) => ({ id, title, text, revision: 1 })),
    question: {
      by: methods ? 'Dr. Maya Chen' : 'Leo Park',
      role: methods ? 'Supervisor' : 'Field partner',
      text: methods
        ? 'Why did you exclude incomplete responses? Explain how that affected your sample.'
        : 'How did wind direction affect where you spotted the birds?',
      section,
      resolved: false,
    },
    focus: { section, source: 'brief' },
    sources: { brief: sampleSource(project, 'brief'), table: sampleSource(project, 'table') },
    version: 1,
    activity: [],
  };
}
