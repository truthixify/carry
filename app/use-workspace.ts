'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import type { Command } from '../lib/requests';
import type { Reply, Snapshot } from '../lib/model';

const idleAfter = 5 * 60_000;
type Position = Extract<Command, { action: 'focus' }>;

export function deviceLabel() {
  if (/iPhone|Mobile/i.test(navigator.userAgent) || window.innerWidth < 650) return 'Phone';
  if (navigator.maxTouchPoints > 1 || window.innerWidth < 1024) return 'Tablet';
  return 'Computer';
}

export function useWorkspace() {
  const [data, setData] = useState<Snapshot>();
  const [issue, setIssue] = useState('');
  const [busy, setBusy] = useState(false);
  const [reachable, setReachable] = useState(true);
  const [paused, setPaused] = useState(false);
  const [expired, setExpired] = useState(false);
  const [switching, setSwitching] = useState(false);
  const [position, setPosition] = useState<Position>();
  const active = useRef(false);
  const reading = useRef(false);
  const sequence = useRef(0);

  const run = useCallback(async (input: Command, silent = false): Promise<Reply | undefined> => {
    // A slow connection must get a chance to finish at least one refresh.
    if (active.current || (silent && reading.current)) return;
    if (silent) reading.current = true;
    const ticket = ++sequence.current;
    const swap = input.action === 'open' || input.action === 'join';
    if (!silent) {
      active.current = true;
      setBusy(true);
      setIssue('');
      if (swap) setSwitching(true);
    }
    try {
      const res = await fetch('/api/workspace', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Carry': 'workspace' },
        body: JSON.stringify(input),
        cache: 'no-store',
        signal: AbortSignal.timeout(10000),
      });
      const reply = await res.json();
      if (sequence.current !== ticket) return;
      if (res.status === 404 && input.action === 'read') {
        // Another tab may have paired with a new workspace. Drop stale content
        // without disconnecting that new session.
        setData(undefined);
        setIssue('This workspace changed in another tab. Reopen to continue.');
        return;
      }
      if (res.status === 401) {
        setData(undefined);
        setExpired(true);
      }
      if (!res.ok) {
        if (!silent || res.status === 401) setIssue(reply.message || 'Check the connection and try again.');
        if (res.status >= 500) setReachable(false);
        return;
      }
      setReachable(true);
      setPaused(false);
      if (input.action === 'leave') {
        location.reload();
        return;
      }
      setExpired(false);
      setData(reply.data);
      return reply;
    } catch {
      if (sequence.current === ticket) {
        setReachable(false);
        if (!silent) setIssue('Can’t reach the workspace. Check your connection and try again.');
      }
    } finally {
      if (silent) reading.current = false;
      if (!silent) {
        active.current = false;
        setBusy(false);
        if (swap) setSwitching(false);
      }
    }
  }, []);

  useEffect(() => {
    void run({ action: 'start', label: deviceLabel() });
  }, [run]);

  const id = data?.space.id;
  // While a request is in flight, keep the latest section and source together.
  // A slow acknowledgement must not undo a newer tap.
  useEffect(() => {
    if (!position) return;
    if (position.space !== id) {
      setPosition(undefined);
      return;
    }
    if (busy) return;
    void run(position).finally(() => {
      setPosition((latest) => (latest === position ? undefined : latest));
    });
  }, [busy, id, position, run]);

  useEffect(() => {
    if (!id) return;
    let lastActivity = Date.now();
    const refresh = () => {
      if (document.visibilityState !== 'visible' || !navigator.onLine) return;
      // An unattended tab should let the remote workspace go to sleep.
      if (Date.now() - lastActivity >= idleAfter) {
        setPaused(true);
        return;
      }
      void run({ action: 'read', space: id }, true);
    };
    const resume = () => {
      if (document.visibilityState !== 'visible') return;
      lastActivity = Date.now();
      refresh();
    };
    const activity = () => {
      if (Date.now() - lastActivity >= idleAfter) resume();
      else lastActivity = Date.now();
    };
    const offline = () => setReachable(false);
    const timer = window.setInterval(refresh, 2500);
    const events = new AbortController();
    const { signal } = events;
    window.addEventListener('online', resume, { signal });
    window.addEventListener('focus', resume, { signal });
    window.addEventListener('pointerdown', activity, { signal });
    window.addEventListener('keydown', activity, { signal });
    window.addEventListener('scroll', activity, { capture: true, passive: true, signal });
    document.addEventListener('visibilitychange', resume, { signal });
    window.addEventListener('offline', offline, { signal });
    return () => {
      window.clearInterval(timer);
      events.abort();
    };
  }, [run, id]);

  const pending = position && position.space === id ? position : undefined;
  const view = data && pending
    ? { ...data, space: { ...data.space, focus: { section: pending.section, source: pending.source } } }
    : data;
  return {
    data: view,
    run,
    setPosition,
    positioning: !!pending,
    busy: busy || !!pending,
    expired,
    issue,
    setIssue,
    reachable,
    paused,
    switching,
  };
}

export type Workspace = ReturnType<typeof useWorkspace> & { data: Snapshot };
