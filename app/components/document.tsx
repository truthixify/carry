import {
  ArrowLeft,
  ArrowRight,
  Check,
  CloudOff,
  MessageSquareText,
  Pencil,
  PencilLine,
  RotateCcw,
} from 'lucide-react';
import { useState } from 'react';
import type { Section } from '../../lib/model';
import type { Editor } from '../use-draft';
import type { Workspace } from '../use-workspace';
import { Issue, Saved, time } from './common';

function EditForm({ api, editor, section }: { api: Workspace; editor: Editor; section: Section }) {
  const { draft, durable, send, inFlight, pending, changed, review, compare, input, write, close, discard } =
    editor;
  const [confirm, setConfirm] = useState(false);
  if (!draft) return null;
  return (
    <form
      className="editor"
      onSubmit={(event) => {
        event.preventDefault();
        void send();
      }}
    >
      {review && (
        <div className="comparison">
          <strong>Two versions of this passage</strong>
          <p>Your edit started from revision {draft.base}. Compare both versions before saving.</p>
          <h4>Workspace · Revision {section.revision}</h4>
          <p>{section.text}</p>
          <details>
            <summary>Original · Revision {draft.base}</summary>
            <p>{draft.original}</p>
          </details>
        </div>
      )}
      <label htmlFor="paragraph">
        {review ? 'Your version' : 'Edit paragraph'} · § {section.id}
      </label>
      <textarea
        id="paragraph"
        ref={input}
        value={draft.text}
        readOnly={pending}
        maxLength={5000}
        spellCheck
        onChange={(event) => {
          setConfirm(false);
          write(event.target.value);
        }}
        onKeyDown={(event) => {
          if (event.key === 'Escape') close();
          if ((event.metaKey || event.ctrlKey) && event.key === 'Enter') {
            event.preventDefault();
            void send();
          }
        }}
      />
      <div className="flex justify-between items-center gap-2 small" role="status">
        {inFlight ? (
          'Syncing…'
        ) : !durable ? (
          'Keep this page open'
        ) : pending ? (
          <span className="flex items-center gap-1">
            <CloudOff size={15} /> Saved here · Waiting to sync
          </span>
        ) : changed ? (
          <Saved />
        ) : (
          'Revision ' + draft.base
        )}
        <span>{draft.text.length} / 5000</span>
      </div>
      {!durable && (
        <Issue message="Browser storage unavailable. Save to the workspace before leaving this page." />
      )}
      {pending && !inFlight && <p className="small">We’ll retry this exact edit when connected.</p>}
      {!draft.text.trim() && (
        <p role="alert" className="small">
          Enter some text before saving.
        </p>
      )}
      {confirm ? (
        <div className="confirm">
          <p>Discard your local wording and keep the workspace version?</p>
          <div className="flex flex-wrap gap-2">
            <button type="button" className="btn" onClick={() => setConfirm(false)}>
              Keep editing
            </button>
            <button type="button" className="btn danger" onClick={discard}>
              Discard local edit
            </button>
          </div>
        </div>
      ) : (
        <div className="editor-actions">
          {!pending && changed && (
            <button type="button" className="text-btn muted" onClick={() => setConfirm(true)}>
              {review ? 'Use workspace version' : 'Discard'}
            </button>
          )}
          <div className="flex flex-wrap gap-2 ml-auto">
            <button type="button" className="btn" disabled={inFlight} onClick={close}>
              {changed ? 'Close' : 'Cancel'}
            </button>
            {review ? (
              <button
                key="compare"
                type="button"
                className="btn primary"
                onClick={(event) => {
                  event.preventDefault();
                  compare();
                }}
              >
                Keep editing my version
              </button>
            ) : (
              <button
                key="save"
                className="btn primary"
                type="submit"
                disabled={api.busy || inFlight || !changed || !draft.text.trim()}
              >
                {pending ? <RotateCcw /> : <Check />}
                {inFlight ? 'Saving…' : pending ? 'Retry save' : 'Save to workspace'}
              </button>
            )}
          </div>
        </div>
      )}
    </form>
  );
}

export function Document({
  api,
  editor,
  begin,
  focus,
  openContext,
}: {
  api: Workspace;
  editor: Editor;
  begin: (id: string) => void;
  focus: (id: string) => void;
  openContext: () => void;
}) {
  const { space } = api.data;
  const { question, sections } = space;
  const { draft, changed, editing } = editor;
  const current = editing && draft ? draft.section : space.focus.section;
  const latest = space.activity.find((item) => item.after);
  const index = sections.findIndex((s) => s.id === current);
  const words = sections.reduce((sum, part) => sum + part.text.trim().split(/\s+/).length, 0);
  return (
    <article aria-label={space.document} className="paper">
      <div aria-hidden="true" className={'landscape ' + space.project} />
      <div className="document-head">
        <div className="eyebrow">{space.project === 'methods' ? 'Chapter 03' : 'Observation 01'}</div>
        <h1>{space.document}</h1>
        <div className="doc-info">
          Sample draft <i /> {words} words <i /> Revision{' '}
          {1 + sections.reduce((sum, s) => sum + s.revision - 1, 0)}
        </div>
        {latest && (
          <button className="recent-change text-btn" onClick={() => focus(latest.section)}>
            {latest.device} edited § {latest.section} · {time(latest.at)} <ArrowRight />
          </button>
        )}
      </div>
      <div className="mobile-pager">
        <button
          className="icon"
          aria-label="Previous section"
          disabled={!index || editing || api.busy}
          onClick={() => focus(sections[index - 1].id)}
        >
          <ArrowLeft />
        </button>
        <strong>
          Section {index + 1} of {sections.length}
        </strong>
        <button
          className="icon"
          aria-label="Next section"
          disabled={index === sections.length - 1 || editing || api.busy}
          onClick={() => focus(sections[index + 1].id)}
        >
          <ArrowRight />
        </button>
      </div>
      {sections.map((section) => {
        const annotated = section.id === question.section && !question.resolved;
        const active = current === section.id;
        const local = draft?.section === section.id;
        const text = section.text;
        const start = text.lastIndexOf('. ', text.length - 2) + 2;
        return (
          <section
            id={'section-' + section.id}
            key={section.id}
            className={'passage' + (active ? ' current' : '')}
          >
            <div className="section-head">
              <h2>
                <button
                  onClick={() => focus(section.id)}
                  aria-current={active ? 'location' : undefined}
                  title="Set reading position"
                >
                  <span>{section.id}</span> {section.title}
                </button>
              </h2>
              {!(local && editing) && (
                <button
                  className="icon edit-icon"
                  aria-label={'Edit ' + section.title}
                  title="Edit passage"
                  onClick={() => begin(section.id)}
                >
                  <Pencil size={16} />
                </button>
              )}
            </div>
            {local && editing ? (
              <EditForm api={api} editor={editor} section={section} />
            ) : (
              <>
                <p className="prose-text">
                  {!annotated ? (
                    text
                  ) : (
                    <>
                      {start > 1 ? text.slice(0, start) : ''}
                      <mark>{start > 1 ? text.slice(start) : text}</mark>
                      <button className="annotation" aria-label="Show open question" onClick={openContext}>
                        <MessageSquareText size={16} />
                      </button>
                    </>
                  )}
                </p>
                {local && changed && (
                  <button className="text-btn" onClick={() => begin(section.id)}>
                    <PencilLine />
                    Resume local edit
                  </button>
                )}
                {active && !(local && changed) && (
                  <button className="btn primary phone-edit" onClick={() => begin(section.id)}>
                    <PencilLine /> Edit passage
                  </button>
                )}
              </>
            )}
          </section>
        );
      })}
    </article>
  );
}
