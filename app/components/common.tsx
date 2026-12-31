import * as Dialog from '@radix-ui/react-dialog';
import { AlertCircle, Check, X } from 'lucide-react';
import type { ReactNode } from 'react';

export function Logo() {
  return (
    <span className="brand">
      <svg aria-hidden="true" viewBox="0 0 34 34" fill="none">
        <path fill="currentColor" d="M1 10 17 2l16 8-16 8Z" />
        <path
          stroke="currentColor"
          strokeWidth="3.2"
          strokeLinejoin="round"
          strokeLinecap="round"
          d="m3 17 14 7 14-7M3 24l14 7 14-7"
        />
      </svg>
      Carry
    </span>
  );
}

export function Modal({
  title,
  description,
  close,
  children,
  className = '',
  issue,
  opener,
}: {
  title: string;
  description?: string;
  close: () => void;
  children: ReactNode;
  className?: string;
  issue?: string;
  opener?: HTMLElement | null;
}) {
  return (
    <Dialog.Root
      open
      onOpenChange={(v) => {
        if (!v) close();
      }}
    >
      <Dialog.Portal>
        <Dialog.Overlay className="overlay" />
        <Dialog.Content
          className={'modal ' + className}
          aria-describedby={description ? 'dialog-info' : undefined}
          onCloseAutoFocus={(event) => {
            if (opener?.isConnected) {
              event.preventDefault();
              opener.focus();
            }
          }}
        >
          <div className="flex items-center justify-between gap-4">
            <Dialog.Title>{title}</Dialog.Title>
            <Dialog.Close aria-label="Close" className="icon">
              <X />
            </Dialog.Close>
          </div>
          {description && (
            <Dialog.Description id="dialog-info" className="intro">
              {description}
            </Dialog.Description>
          )}
          {issue && <Issue message={issue} />}
          {children}
        </Dialog.Content>
      </Dialog.Portal>
    </Dialog.Root>
  );
}

export function Issue({ message, clear }: { message: string; clear?: () => void }) {
  return (
    <div role="alert" className="issue flex items-center gap-2">
      <AlertCircle className="shrink-0" /> <span className="flex-1">{message}</span>
      {clear && (
        <button className="icon" onClick={clear} aria-label="Dismiss message">
          <X />
        </button>
      )}
    </div>
  );
}

export function time(at: number) {
  return new Date(at).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit', second: '2-digit' });
}

export function CopyCode({ value }: { value: string }) {
  return (
    <output className="code" aria-label="One-time code">
      {value}
    </output>
  );
}

export function Saved() {
  return (
    <span className="flex items-center gap-1">
      <Check size={15} /> Saved here
    </span>
  );
}
