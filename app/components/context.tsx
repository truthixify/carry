import { useEffect, useRef, useState } from 'react';
import {
  ArrowUpRight,
  Check,
  ChevronDown,
  ClipboardList,
  FileText,
  MessageCircle,
  PencilLine,
  RotateCcw,
  Table2,
} from 'lucide-react';
import type { Source, SourceKind } from '../../lib/model';
import type { Workspace } from '../use-workspace';
import { CodePanel } from './devices';
import { Issue } from './common';

export function SourceIcon({ kind }: { kind: SourceKind }) {
  return kind === 'brief' ? <FileText /> : <Table2 />;
}

export function sourceLabel(source: Source) {
  return (source.origin === 'box' ? 'Box' : 'Sample file') + ' · Rev ' + source.revision;
}

function SourceProblem({ api, source }: { api: Workspace; source: Source }) {
  return (
    <>
      <Issue message={source.problem!} />
      {source.origin === 'sample' && (
        <button
          className="text-btn"
          disabled={api.busy}
          onClick={() => api.run({ action: 'retry', space: api.data.space.id, source: source.kind })}
        >
          <RotateCcw /> Retry source
        </button>
      )}
    </>
  );
}

export function Context({
  api,
  begin,
  select,
  show,
  disableResolve,
}: {
  api: Workspace;
  begin: (section: string) => void;
  select: (kind: SourceKind) => void;
  show: (kind: SourceKind) => void;
  disableResolve: boolean;
}) {
  const {
    data: { space, suggestion },
    run,
    busy,
  } = api;
  const { question: q, sources, focus } = space;
  const section = space.sections.find((s) => s.id === q.section)!;
  const [explain, setExplain] = useState(false);
  const initials = q.by
    .split(' ')
    .slice(-2)
    .map((word) => word[0])
    .join('');
  return (
    <div className="context">
      <div className="context-title">
        <MessageCircle /> {q.resolved ? 'Resolved question' : 'Open question'}
      </div>
      <div className="comment">
        <div className="flex items-center gap-3">
          <span className="avatar">{initials}</span>
          <div>
            <strong>{q.by}</strong>
            <div className="small">
              {q.role} · § {q.section}
            </div>
          </div>
        </div>
        <p>{q.text}</p>
        {!q.resolved && (
          <button
            className={'btn primary wide' + (q.section === focus.section ? ' same-section' : '')}
            onClick={() => begin(q.section)}
          >
            <PencilLine /> {q.section === focus.section ? 'Edit passage' : 'Edit § ' + q.section}
          </button>
        )}
        <button
          className="text-btn muted wide"
          disabled={busy || disableResolve}
          onClick={() =>
            run({ action: 'resolve', space: space.id, resolved: !q.resolved, revision: section.revision })
          }
        >
          {q.resolved ? <RotateCcw /> : <Check />}
          {q.resolved ? 'Reopen question' : 'Mark resolved'}
        </button>
        {disableResolve && <p className="small">Save your draft before changing the question.</p>}
      </div>
      <hr />
      <div className="context-title">
        <ClipboardList /> Linked sources
      </div>
      <div className="source-list">
        {[sources.brief, sources.table].map((source) => {
          const active = focus.source === source.kind;
          return (
            <div className="ref" key={source.kind}>
              <button
                className="source-row"
                aria-expanded={active}
                onClick={() => (active ? show(source.kind) : select(source.kind))}
              >
                <span className={'file-icon ' + source.kind}>
                  <SourceIcon kind={source.kind} />
                </span>
                <span className="flex-1 text-left">
                  <strong>{source.title}</strong>
                  <span className="small block">{sourceLabel(source)}</span>
                </span>
                {active ? <ArrowUpRight /> : <ChevronDown />}
              </button>
              {active && (
                <div className="excerpt">
                  {source.problem ? (
                    <SourceProblem api={api} source={source} />
                  ) : (
                    <>
                      {source.kind === 'brief' ? (
                        <blockquote>{source.rows[source.anchor][0]}</blockquote>
                      ) : (
                        <div className="table-excerpt">{source.rows[source.anchor].join(' · ')}</div>
                      )}
                      <button className="text-btn" onClick={() => show(source.kind)}>
                        Open source <ArrowUpRight />
                      </button>
                    </>
                  )}
                </div>
              )}
            </div>
          );
        })}
      </div>
      {suggestion && (
        <div className="why">
          <button className="text-btn muted" aria-expanded={explain} onClick={() => setExplain(!explain)}>
            Why this passage? <ChevronDown className={explain ? 'up' : ''} />
          </button>
          {explain && (
            <p className="small">
              {suggestion.task} in § {suggestion.section}. Your open question matches line{' '}
              {sources.brief.anchor + 1} of the {sources.brief.title.toLowerCase()} (revision{' '}
              {sources.brief.revision}). This suggestion uses a local text rule.
              <button className="text-btn" onClick={() => show('brief')}>
                See evidence <ArrowUpRight />
              </button>
            </p>
          )}
        </div>
      )}
    </div>
  );
}

export function SourceView({ api, kind }: { api: Workspace; kind: SourceKind }) {
  const { space } = api.data;
  const source = space.sources[kind];
  const active = useRef<HTMLDivElement>(null);
  const [importing, setImporting] = useState(false);
  useEffect(() => {
    active.current?.querySelector('[data-anchor=true]')?.scrollIntoView({ block: 'nearest' });
  }, [source.kind, source.revision]);
  return (
    <>
      <div className="file-meta">
        {source.filename} · {sourceLabel(source)}
      </div>
      {source.problem && <SourceProblem api={api} source={source} />}
      <div
        ref={active}
        className="source-body"
        role="region"
        aria-label={source.title + ' contents'}
        tabIndex={0}
      >
        {kind === 'brief' ? (
          source.rows.map(([line], n) => (
            <p data-anchor={n === source.anchor} key={n}>
              <span aria-label={'Line ' + (n + 1)}>{n + 1}</span>
              {n === source.anchor ? <mark>{line}</mark> : line}
            </p>
          ))
        ) : (
          <table>
            <caption className="sr-only">{source.title}</caption>
            <thead>
              <tr>
                {source.rows[0]?.map((value, i) => (
                  <th key={i} scope="col">
                    {value}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {source.rows.slice(1).map((row, n) => (
                <tr key={n} data-anchor={n + 1 === source.anchor}>
                  {row.map((value, i) => (
                    <td key={i}>{value}</td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
      {source.anchor >= 0 && (
        <p className="small">
          Highlighted {kind === 'brief' ? 'line' : 'row'} {source.anchor + 1} · Linked to §{' '}
          {space.question.section}
        </p>
      )}
      {space.project === 'methods' && (
        <>
          <hr />
          <button
            className="text-btn muted"
            aria-expanded={importing}
            onClick={() => setImporting(!importing)}
          >
            Link Box sources <ChevronDown className={importing ? 'up' : ''} />
          </button>
          {importing && (
            <>
              <p className="intro">
                Requires a configured Sprite and Box connector. Use this code with the importer on your own
                server to replace both references with approved copies. The original Box files stay unchanged.
              </p>
              <CodePanel api={api} kind="box" />
            </>
          )}
        </>
      )}
    </>
  );
}
