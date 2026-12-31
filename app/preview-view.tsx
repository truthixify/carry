'use client';

import { useEffect, useRef, useState } from 'react';
import {
  ArrowRight,
  BookOpen,
  ChevronRight,
  CloudCheck,
  CloudOff,
  Columns2,
  Menu,
  MonitorSmartphone,
  PanelLeft,
  PanelRight,
  Pause,
  RotateCcw,
  TriangleAlert,
} from 'lucide-react';
import type { SourceKind } from '../lib/model';
import { useWorkspace, deviceLabel, type Workspace } from './use-workspace';
import { useDraft } from './use-draft';
import { Context, SourceView } from './components/context';
import { Activity, Find, Sidebar, type Navigation, type Panel } from './components/navigator';
import { Devices } from './components/devices';
import { Issue, Logo, Modal, time } from './components/common';
import { Document } from './components/document';

export default function Page() {
  const api = useWorkspace();
  if (!api.data)
    return (
      <main className="loading">
        <Logo />
        {api.issue || api.expired ? (
          <div className="retry">
            <Issue message={api.issue || 'Please reconnect.'} />
            <button
              className="btn primary"
              disabled={api.busy}
              onClick={() =>
                api.run(api.expired ? { action: 'leave' } : { action: 'start', label: deviceLabel() })
              }
            >
              <RotateCcw />
              {api.expired ? 'Start a new sample' : 'Try again'}
            </button>
          </div>
        ) : (
          <div role="status">
            <div className="skeleton" />
            <p>Opening your workspace…</p>
          </div>
        )}
      </main>
    );
  return <WorkspaceView api={{ ...api, data: api.data }} key={api.data.device + api.data.space.id} />;
}

function WorkspaceView({ api }: { api: Workspace }) {
  const { data, run, busy, issue, setIssue, reachable } = api;
  const { space, checkedAt } = data;
  const editor = useDraft(api);
  const [panel, setPanel] = useState<Panel>();
  const [source, setSource] = useState<SourceKind>(space.focus.source);
  const [narrow, setNarrow] = useState(false);
  const [hideContext, setHideContext] = useState(false);
  const opener = useRef<HTMLElement | null>(null);
  const scroll = useRef<HTMLDivElement>(null);
  const context = useRef<HTMLDivElement>(null);
  const restore = () => {
    setPanel(undefined);
    setIssue('');
  };
  const open = (which: Panel) => {
    setIssue('');
    setPanel(which);
  };

  function jump(id: string, editorOpen = false) {
    requestAnimationFrame(() =>
      requestAnimationFrame(() => {
        const target = document.getElementById('section-' + id);
        if (!target) return;
        const box = target.getBoundingClientRect();
        if (editorOpen || box.top < 70 || box.bottom > window.innerHeight - 20) {
          target.scrollIntoView({ block: editorOpen ? 'start' : 'center' });
        }
      }),
    );
  }

  function choose(section: string, kind = space.focus.source) {
    if (api.switching || (section === space.focus.section && kind === space.focus.source)) return;
    api.setPosition({ action: 'focus', space: space.id, section, source: kind });
  }
  function go(id: string) {
    restore();
    if (editor.editing && editor.draft?.section !== id) editor.close();
    choose(id);
    jump(id);
  }
  function begin(id: string) {
    restore();
    const target = editor.changed && editor.draft ? editor.draft.section : id;
    if (target !== id) setIssue('Finish or discard your local edit before editing a different section.');
    editor.begin(space.sections.find((section) => section.id === target)!);
    choose(target);
    jump(target, true);
  }
  function show(kind: SourceKind) {
    open('source');
    setSource(kind);
    choose(space.focus.section, kind);
  }
  function switchSpace(id: string) {
    if (editor.changed && !editor.durable) {
      setIssue('Save your edit before switching. Local storage is unavailable.');
      return;
    }
    void run({ action: 'open', space: id });
  }
  function openContext() {
    if (matchMedia('(max-width: 999px)').matches) open('context');
    else {
      setHideContext(false);
      requestAnimationFrame(() => {
        context.current?.scrollTo({ top: 0 });
        context.current?.focus();
      });
    }
  }

  useEffect(() => {
    const keyboard = (event: KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k' && !panel) {
        event.preventDefault();
        opener.current = document.activeElement as HTMLElement;
        open('search');
      }
    };
    window.addEventListener('keydown', keyboard);
    return () => window.removeEventListener('keydown', keyboard);
  }, [panel]);

  useEffect(() => {
    if (!editor.editing && scroll.current && scroll.current.scrollTop === 0 && window.innerWidth > 700) {
      const el = document.getElementById('section-' + space.focus.section);
      if (el && el.getBoundingClientRect().top > window.innerHeight - 80) jump(space.focus.section);
    }
  }, [space.focus.section, editor.editing]);

  const nav: Navigation = { open, show, go, switchSpace };
  const status = editor.review
    ? 'Review needed'
    : editor.inFlight
      ? 'Syncing…'
      : editor.changed || editor.others.length
        ? editor.durable
          ? 'Saved here'
          : 'Not saved'
        : !reachable
          ? 'Offline'
          : api.positioning
            ? 'Syncing…'
            : api.paused
              ? 'Paused'
              : 'Synced';
  const titles = {
    search: 'Search',
    context: 'Context',
    devices: 'Devices',
    menu: 'Workspace',
    source: space.sources[source].title,
    sync: status,
    activity: 'Activity',
    about: 'Ada’s workspace',
  };
  const reference = (
    <Context
      api={api}
      begin={begin}
      show={show}
      select={(kind) => choose(space.focus.section, kind)}
      disableResolve={editor.changed && editor.draft?.section === space.question.section}
    />
  );
  return (
    <div
      className={'shell' + (narrow ? ' narrow' : '') + (hideContext ? ' hide-context' : '')}
      aria-busy={api.switching}
      onClickCapture={(event) => {
        // WebKit does not focus every button on pointer activation.
        if (!panel && event.target instanceof Element) opener.current = event.target.closest('button');
      }}
    >
      <a className="skip" href="#draft">
        Skip to draft
      </a>
      <aside className="sidebar">
        <Sidebar api={api} nav={nav} />
      </aside>
      <header className="topbar">
        <button className="icon menu" aria-label="Open workspace menu" onClick={() => open('menu')}>
          <Menu />
        </button>
        <button
          className="icon sidebar-toggle"
          aria-label={narrow ? 'Show sidebar' : 'Hide sidebar'}
          onClick={() => setNarrow(!narrow)}
        >
          <PanelLeft />
        </button>
        <div className="crumbs">
          <BookOpen />
          <span>{space.title}</span>
          <ChevronRight />
          <strong>{space.document}</strong>
        </div>
        <div className="top-actions">
          <button
            className={'sync ' + (editor.changed || editor.others.length > 0 || !reachable ? 'warn' : '')}
            onClick={() => open('sync')}
          >
            {editor.review ? (
              <TriangleAlert />
            ) : editor.changed || editor.others.length > 0 || !reachable ? (
              <CloudOff />
            ) : api.paused ? (
              <Pause />
            ) : (
              <CloudCheck />
            )}
            <span aria-live="polite">{status}</span>
          </button>
          <button className="btn devices-btn" aria-label="Connect device" onClick={() => open('devices')}>
            <MonitorSmartphone />
            <span>Connect device</span>
          </button>
          <button
            className="icon context-toggle"
            aria-label={hideContext ? 'Show context' : 'Hide context'}
            onClick={() => setHideContext(!hideContext)}
          >
            <PanelRight />
          </button>
        </div>
      </header>
      <main className="draft-scroll" id="draft" ref={scroll} tabIndex={-1}>
        {issue && !panel && <Issue message={issue} clear={() => setIssue('')} />}
        <Document api={api} editor={editor} begin={begin} focus={go} openContext={openContext} />
        <div className="compact-context">{reference}</div>
      </main>
      <aside className="rail" ref={context} aria-label="Passage context" tabIndex={-1}>
        {!hideContext && reference}
      </aside>
      <button aria-label="Open context" className="context-fab" onClick={openContext}>
        <Columns2 /> Context
      </button>
      {panel && (
        <Modal
          key={panel}
          title={titles[panel]}
          className={'panel-' + panel}
          opener={opener.current}
          issue={issue}
          close={restore}
        >
          {panel === 'devices' && <Devices api={api} hasWork={editor.hasLocalWork()} />}
          {panel === 'menu' && <Sidebar api={api} nav={nav} />}
          {panel === 'source' && <SourceView kind={source} api={api} />}
          {panel === 'search' && <Find api={api} nav={nav} />}
          {panel === 'activity' && <Activity api={api} nav={nav} />}
          {panel === 'context' && reference}
          {panel === 'sync' && (
            <>
              <p className="intro">
                {editor.review
                  ? 'The same paragraph changed on another device. Compare the versions before saving.'
                  : editor.changed || editor.others.length
                    ? editor.pending
                      ? 'Waiting for confirmation. Carry will retry when connected.'
                      : editor.durable
                        ? 'Only this browser has your changes. Save to the workspace to share them with your devices.'
                        : 'Keep the editor open until you can save.'
                    : !reachable
                      ? 'You can keep editing here. Reconnect to save to the workspace.'
                      : api.positioning
                        ? 'Saving your reading position and selected source.'
                        : api.paused
                          ? 'Checking for changes since you left.'
                          : 'The service has your latest saved text. Checks pause after five idle minutes and resume when you return.'}
              </p>
              <p className="small">Last checked {time(checkedAt)}</p>
              {editor.draft && (
                <button className="text-btn" onClick={() => begin(editor.draft!.section)}>
                  Open local edit <ArrowRight />
                </button>
              )}
              <hr />
              {editor.others.map((copy) => (
                <div className="mb-3" key={copy.operation}>
                  <p className="truncate small">
                    § {copy.section} · {copy.text}
                  </p>
                  <button
                    className="text-btn"
                    disabled={editor.inFlight || !editor.durable}
                    onClick={() => {
                      editor.resume(copy);
                      restore();
                      jump(copy.section, true);
                    }}
                  >
                    Open other local edit <ArrowRight />
                  </button>
                </div>
              ))}
              <button
                className="btn"
                disabled={busy}
                onClick={() => run({ action: 'read', space: space.id })}
              >
                <RotateCcw />
                Check again
              </button>
              <button className="text-btn ml-4" onClick={() => open('devices')}>
                View devices <ArrowRight />
              </button>
            </>
          )}
          {panel === 'about' && (
            <>
              <p className="intro">
                Ada and the original coursework are fictional. Your changes are stored in this browser and on
                the Carry server when saved. Use invented material for this preview.
              </p>
              <p className="intro">
                This workspace uses a browser cookie. Clearing it or losing your last connected device can cut
                off access. A paired device can read and edit every space.
              </p>
              <button className="btn primary" onClick={() => open('devices')}>
                Manage devices
                <ArrowRight />
              </button>
            </>
          )}
        </Modal>
      )}
    </div>
  );
}
