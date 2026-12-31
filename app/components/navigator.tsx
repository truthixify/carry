import { useState } from 'react';
import {
  ArrowUpRight,
  BookOpen,
  Check,
  ChevronDown,
  ChevronRight,
  FilePenLine,
  History,
  Leaf,
  MonitorSmartphone,
  Search,
  SquareLibrary,
} from 'lucide-react';
import type { SourceKind } from '../../lib/model';
import type { Workspace } from '../use-workspace';
import { Logo, time } from './common';
import { SourceIcon } from './context';

export type Panel = 'devices' | 'search' | 'activity' | 'source' | 'menu' | 'context' | 'sync' | 'about';
export type Navigation = {
  open: (panel: Panel) => void;
  show: (kind: SourceKind) => void;
  go: (id: string) => void;
  switchSpace: (id: string) => void;
};

export function Sidebar({ api, nav }: { api: Workspace; nav: Navigation }) {
  const { spaces, space } = api.data;
  return (
    <nav aria-label="Workspace" className="sidebar-inner">
      <Logo />
      <div className="nav-group">
        <button onClick={() => nav.open('search')}>
          <Search />
          Search<kbd aria-hidden="true">⌘ K</kbd>
        </button>
        <button onClick={() => nav.open('activity')}>
          <History />
          Activity
        </button>
        <button onClick={() => nav.open('devices')}>
          <MonitorSmartphone />
          Devices
        </button>
      </div>
      <div className="nav-group spaces">
        <div className="eyebrow">Spaces</div>
        {spaces.map((item) => {
          const current = item.id === space.id;
          return (
            <div key={item.id}>
              <button
                className="space-choice"
                aria-current={current ? 'true' : undefined}
                disabled={api.busy}
                onClick={() => (current ? nav.go(space.focus.section) : nav.switchSpace(item.id))}
              >
                {item.project === 'methods' ? (
                  <BookOpen className="book-icon" />
                ) : (
                  <Leaf className="leaf-icon" />
                )}
                {item.title}
                {current ? <ChevronDown className="ml-auto" /> : <ChevronRight className="ml-auto" />}
              </button>
              {current && (
                <div className="files">
                  <button aria-current="page" onClick={() => nav.go(space.focus.section)}>
                    <FilePenLine />
                    {space.document}
                  </button>
                  {Object.values(space.sources).map((source) => (
                    <button key={source.kind} onClick={() => nav.show(source.kind)}>
                      <SourceIcon kind={source.kind} />
                      {source.title}
                    </button>
                  ))}
                </div>
              )}
            </div>
          );
        })}
      </div>
      <button className="profile" onClick={() => nav.open('about')}>
        <span className="avatar">A</span>
        <span className="text-left">
          <strong>Ada’s workspace</strong>
          <span className="small block">
            {space.sources.brief.origin === 'box' ? 'Box references' : 'Sample project'}
          </span>
        </span>
        <ChevronRight className="ml-auto" />
      </button>
    </nav>
  );
}

export function Find({ api, nav }: { api: Workspace; nav: Navigation }) {
  const { space } = api.data;
  const [query, setQuery] = useState('');
  const text = query.toLocaleLowerCase().trim();
  const results = [
    ...space.sections.map((s) => ({
      title: s.id + ' ' + s.title,
      content: s.text,
      action: () => nav.go(s.id),
    })),
    ...Object.values(space.sources).map((s) => ({
      title: s.title,
      content: s.rows.flat().join(' '),
      action: () => nav.show(s.kind),
    })),
    {
      title: space.question.by + ' · ' + space.question.section,
      content: space.question.text,
      action: () => nav.go(space.question.section),
    },
  ].filter((result) => (result.title + ' ' + result.content).toLocaleLowerCase().includes(text));
  return (
    <>
      <label htmlFor="query">Search within {space.title}</label>
      <input
        type="search"
        id="query"
        autoFocus
        autoComplete="off"
        value={query}
        onChange={(event) => setQuery(event.target.value)}
        onKeyDown={(event) => {
          if (event.key === 'Enter') results[0]?.action();
        }}
      />
      <div className="search-results">
        {results.map((result) => (
          <button key={result.title} onClick={result.action}>
            <span className="min-w-0 flex-1 text-left">
              <strong>{result.title}</strong>
              <span className="block truncate small">{result.content}</span>
            </span>
            <ArrowUpRight />
          </button>
        ))}
        {!results.length && (
          <p role="status" className="intro">
            Nothing found in this space. Try another word or check the active project.
          </p>
        )}
      </div>
    </>
  );
}

export function Activity({ api, nav }: { api: Workspace; nav: Navigation }) {
  const { space } = api.data;
  return (
    <div className="activity">
      {!space.activity.length && (
        <p className="intro">No saved changes in {space.title} yet. Edit a passage to start its history.</p>
      )}
      {space.activity.map((item) => (
        <div className="history-row" key={item.id}>
          <Check />
          <div className="min-w-0">
            <strong>{item.label}</strong>
            <div className="small">
              {item.device} · {new Date(item.at).toLocaleDateString()} · {time(item.at)}
            </div>
            {item.citation && (
              <p className="small">
                At save · {item.citation.title} · {item.citation.origin === 'sample' ? 'Sample' : 'Box'} · Rev{' '}
                {item.citation.revision}, line {item.citation.line}
              </p>
            )}
            {item.before && (
              <details>
                <summary>Compare versions</summary>
                <h4>Before</h4>
                <p>{item.before}</p>
                <h4>After</h4>
                <p>{item.after}</p>
              </details>
            )}
            <button className="text-btn" onClick={() => nav.go(item.section)}>
              Go to § {item.section}
              <ArrowUpRight />
            </button>
          </div>
        </div>
      ))}
      <div className="history-row">
        <SquareLibrary />
        <div>
          <strong>{space.title}</strong>
          <p className="small">Started with an example draft.</p>
        </div>
      </div>
    </div>
  );
}
