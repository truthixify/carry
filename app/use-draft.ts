import { useEffect, useRef, useState } from 'react';
import type { Draft, Section } from '../lib/model';
import type { Workspace } from './use-workspace';

function operationId() {
  // randomUUID is unavailable on a phone using a development LAN over HTTP.
  if (crypto.randomUUID) return crypto.randomUUID();
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  const hex = Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');
  return [hex.slice(0, 8), hex.slice(8, 12), hex.slice(12, 16), hex.slice(16, 20), hex.slice(20)].join('-');
}

export function useDraft(api: Workspace) {
  const {
    data: { account, device, space },
    run,
    busy,
    reachable,
  } = api;
  const prefix = ['carry', account, device, ''].join('.');
  const key = prefix + space.id + '.';
  const [copies, setCopies] = useState<Draft[]>([]);
  const previous = useRef<Draft | undefined>(undefined);
  const [draft, setDraft] = useState<Draft>();
  const [editing, setEditing] = useState(false);
  const [durable, setDurable] = useState(true);
  const [inFlight, setInFlight] = useState(false);
  const input = useRef<HTMLTextAreaElement>(null);
  const original = space.sections.find((s) => s.id === draft?.section);
  const changed = !!draft && draft.original !== draft.text;
  const pending = draft?.state === 'pending';
  const review = !!draft && !pending && !!original && draft.base !== original.revision;

  function localCopies() {
    return Object.keys(localStorage)
      .filter((name) => name.startsWith(key))
      .map((name) => JSON.parse(localStorage.getItem(name)!) as Draft)
      .filter((item) => item && space.sections.some((s) => s.id === item.section))
      .sort((a, b) => Number(b.state === 'pending') - Number(a.state === 'pending'));
  }

  function resume(copy: Draft) {
    previous.current = copy;
    setDraft(copy);
    setEditing(true);
  }

  useEffect(() => {
    function update() {
      try {
        setCopies(localCopies());
      } catch {
        setDurable(false);
      }
    }
    try {
      const saved = localCopies();
      if (saved.length) resume(saved[0]);
      setCopies(saved);
    } catch {
      setDurable(false);
    }
    window.addEventListener('storage', update);
    return () => window.removeEventListener('storage', update);
  }, [key]);

  // Two tabs can start from the same stored text. Fork a copy on divergence
  // and never remove another tab's newer wording when a save finishes.
  function store(value?: Draft) {
    const prior = previous.current;
    try {
      const saved = prior && localStorage.getItem(key + prior.operation);
      const diverged = !!saved && saved !== JSON.stringify(prior);
      if (value && (value.text !== value.original || value.state !== 'writing')) {
        if (diverged && value.operation === prior?.operation && prior.state !== 'pending') {
          value = { ...value, operation: operationId() };
        }
        localStorage.setItem(key + value.operation, JSON.stringify(value));
      }
      if (
        prior &&
        !diverged &&
        (prior.operation !== value?.operation ||
          (value?.state === 'writing' && value.text === value.original))
      ) {
        localStorage.removeItem(key + prior.operation);
      }
      setCopies(localCopies());
      setDurable(true);
    } catch {
      setDurable(false);
    }
    previous.current = value;
    setDraft(value);
    return value;
  }

  function hasLocalWork() {
    try {
      return changed || Object.keys(localStorage).some((k) => k.startsWith(prefix));
    } catch {
      return true;
    }
  }

  function begin(section: Section) {
    if (!draft || (!changed && draft.section !== section.id)) {
      store({
        operation: operationId(),
        section: section.id,
        base: section.revision,
        original: section.text,
        source: space.focus.source,
        text: section.text,
        state: 'writing',
      });
    }
    setEditing(true);
    setTimeout(() => {
      const el = input.current;
      if (el && !el.readOnly) {
        el.focus({ preventScroll: true });
        el.setSelectionRange(el.value.length, el.value.length);
      }
    }, 60);
  }

  function discard() {
    store();
    setEditing(false);
  }

  async function send() {
    if (busy || !draft || inFlight || !changed || !draft.text.trim() || review) return;
    const outgoing = store({ ...draft, state: 'pending' })!;
    setInFlight(true);
    const { operation, section, base, text, source } = outgoing;
    const result = await run({ action: 'edit', space: space.id, operation, section, base, text, source });
    setInFlight(false);
    if (!result) return;
    if (result.conflict) {
      store({ ...outgoing, state: 'review' });
      setEditing(true);
    } else discard();
  }

  useEffect(() => {
    if (!pending || busy || !reachable || inFlight) return;
    const retry = setTimeout(send, 700);
    return () => clearTimeout(retry);
  }, [pending, busy, reachable, inFlight, draft?.operation]);

  useEffect(() => {
    if (durable || !changed) return;
    const warn = (event: BeforeUnloadEvent) => {
      event.preventDefault();
      event.returnValue = true;
    };
    window.addEventListener('beforeunload', warn);
    return () => window.removeEventListener('beforeunload', warn);
  }, [durable, changed]);

  function compare() {
    if (!draft || !original) return;
    store({
      ...draft,
      original: original.text,
      base: original.revision,
      state: 'writing',
      operation: operationId(),
    });
    input.current?.focus();
  }

  return {
    draft,
    editing,
    durable,
    changed,
    pending,
    review,
    inFlight,
    input,
    begin,
    discard,
    send,
    compare,
    others: copies.filter((item) => item.operation !== draft?.operation),
    resume,
    hasLocalWork,
    close: () => (changed ? setEditing(false) : discard()),
    write: (text: string) => draft && store({ ...draft, text }),
  };
}

export type Editor = ReturnType<typeof useDraft>;
