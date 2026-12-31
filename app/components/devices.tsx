import { useState, useEffect } from 'react';
import { ArrowRight, Copy, Check, Laptop, Smartphone, Tablet, Unlink } from 'lucide-react';
import { deviceLabel, type Workspace } from '../use-workspace';
import type { Invite } from '../../lib/model';
import { CopyCode, time } from './common';

export function CodePanel({ api, kind }: { api: Workspace; kind: Invite['kind'] }) {
  const [invite, setInvite] = useState<Invite>();
  const [copied, setCopied] = useState(false);
  const {
    busy,
    run,
    data: { space, devices },
  } = api;
  const [count, setCount] = useState(devices.length);
  const linked = kind === 'pair' && count < devices.length;
  useEffect(() => {
    if (!invite) return;
    const expiry = setTimeout(() => setInvite(undefined), Math.max(0, invite.expires - Date.now()));
    return () => clearTimeout(expiry);
  }, [invite]);
  async function issue() {
    setCount(devices.length);
    setCopied(false);
    const result = await run({ action: 'code', kind, space: space.id });
    setInvite(result?.invite);
  }
  async function copy() {
    try {
      await navigator.clipboard.writeText(invite!.code);
      setCopied(true);
    } catch {
      api.setIssue('Select the code and copy it manually.');
    }
  }
  if (!invite || linked)
    return (
      <>
        {linked && (
          <p role="status" className="good">
            Device connected.
          </p>
        )}
        <button className="btn primary" onClick={issue} disabled={busy}>
          {kind === 'pair' ? 'Create pairing code' : 'Create import code'}
          <ArrowRight />
        </button>
      </>
    );
  return (
    <div className="codebox">
      <div className="flex items-center flex-wrap justify-between gap-2">
        <CopyCode value={invite.code} />
        <button className="icon" onClick={copy} aria-label={copied ? 'Code copied' : 'Copy code'}>
          {copied ? <Check /> : <Copy />}
        </button>
      </div>
      <div className="flex items-center justify-between flex-wrap gap-2">
        <span className="small">Single use · Expires at {time(invite.expires)}</span>
        <button
          className="text-btn"
          disabled={busy}
          onClick={async () => {
            if (await run({ action: 'cancel', space: space.id, kind })) setInvite(undefined);
          }}
        >
          Cancel code
        </button>
      </div>
    </div>
  );
}

export function Devices({ api, hasWork }: { api: Workspace; hasWork: boolean }) {
  const [join, setJoin] = useState(false);
  const [value, setValue] = useState('');
  const [removing, setRemoving] = useState('');
  const { data, busy, run } = api;
  return (
    <>
      <div className="switcher">
        <button
          aria-pressed={!join}
          onClick={() => {
            setJoin(false);
            api.setIssue('');
          }}
        >
          Link another device
        </button>
        <button
          aria-pressed={join}
          onClick={() => {
            setJoin(true);
            api.setIssue('');
          }}
        >
          Enter a code
        </button>
      </div>
      {join ? (
        hasWork ? (
          <p className="intro">
            This browser has saved work. Use a fresh browser profile to join another workspace.
          </p>
        ) : (
          <form
            onSubmit={(event) => {
              event.preventDefault();
              void run({ action: 'join', label: deviceLabel(), code: value });
            }}
          >
            <label htmlFor="code">Pairing code</label>
            <input
              id="code"
              value={value}
              autoComplete="one-time-code"
              type="text"
              maxLength={22}
              spellCheck={false}
              onChange={(e) => setValue(e.target.value.toUpperCase())}
              required
            />
            <p className="intro">
              Pairing replaces this fresh example with the other device’s workspace. Only use a code from your
              own device.
            </p>
            <button className="btn primary" disabled={busy || !value.trim()}>
              Connect this device <ArrowRight />
            </button>
          </form>
        )
      ) : (
        <>
          <p className="intro">
            Open Carry on the other device and choose Devices → Enter a code. Anyone with the code can read
            and edit all your spaces.
          </p>
          {['localhost', '127.0.0.1', '[::1]'].includes(location.hostname) && (
            <p className="small mb-4">
              This address works on this computer. To try a phone, use the same server’s local network address
              on both devices.
            </p>
          )}
          <CodePanel api={api} kind="pair" />
        </>
      )}
      <hr />
      <h3>Connected devices</h3>
      {data.devices.map((item) => {
        const Icon = item.label === 'Phone' ? Smartphone : item.label === 'Tablet' ? Tablet : Laptop;
        return (
          <div key={item.id} className="device">
            <Icon />
            <div className="flex-1">
              <strong>
                {item.label}
                {item.id === data.device ? ' · This device' : ''}
              </strong>
              <div className="small">
                Last connected {new Date(item.lastSeen).toLocaleDateString()} · {time(item.lastSeen)}
              </div>
            </div>
            {item.id !== data.device && (
              <button
                className="icon"
                aria-label={'Disconnect ' + item.label}
                onClick={() => setRemoving(item.id)}
              >
                <Unlink />
              </button>
            )}
          </div>
        );
      })}
      {removing && (
        <div className="confirm">
          <p>
            Disconnect this device? Its unsent work may become inaccessible. Local browser data will remain
            there.
          </p>
          <div className="flex gap-2">
            <button className="btn" onClick={() => setRemoving('')}>
              Cancel
            </button>
            <button
              className="btn danger"
              onClick={async () => {
                if (await run({ action: 'disconnect', space: data.space.id, device: removing }))
                  setRemoving('');
              }}
              disabled={busy}
            >
              Disconnect
            </button>
          </div>
        </div>
      )}
    </>
  );
}
