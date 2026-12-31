export class CarryError extends Error {
  status: number;
  code: string;
  constructor(status: number, code: string, message: string) {
    super(message);
    this.status = status;
    this.code = code;
  }
}
export function requireSignIn(): never {
  throw new CarryError(401, 'signed_out', 'Sign in again to continue. Your local drafts stay with their original account.');
}
export function missing(): never {
  throw new CarryError(404, 'unavailable', 'This item is unavailable in this account.');
}
export function stale(): never {
  throw new CarryError(409, 'changed', 'The workspace changed. Refresh to review the latest version before continuing.');
}
