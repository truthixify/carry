import { NextRequest, NextResponse } from 'next/server';
import { command } from '../../../lib/requests.ts';
import { Problem, Store } from '../../../lib/server/store.ts';

export const runtime = 'nodejs';
let store: Store | undefined;
const cookie = 'carry_device';

export async function POST(req: NextRequest) {
  if (process.env.CARRY_ORIGIN || (process.env.NODE_ENV !== 'development' && process.env.CARRY_PREVIEW !== '1'))
    return new NextResponse(null, {status:404});
  const headers = { 'Cache-Control': 'private, no-store', Vary: 'Cookie' };
  const fail = (status: number, message: string) => NextResponse.json({ message }, { status, headers });
  try {
    if (
      req.headers.get('content-type') !== 'application/json' ||
      req.headers.get('x-carry') !== 'workspace' ||
      req.headers.get('sec-fetch-site') === 'cross-site'
    )
      return fail(403, 'Open Carry on this device to continue.');
    const origin = req.headers.get('origin');
    if (origin && new URL(origin).host !== req.headers.get('host'))
      return fail(403, 'Open Carry on this device to continue.');
    const raw = await req.text();
    if (raw.length > 32000) return fail(413, 'This paragraph is too long.');
    const parsed = command.safeParse(JSON.parse(raw));
    if (!parsed.success) return fail(400, 'Check the selected passage and try again.');
    store ??= new Store();
    const { token, reply } = store.execute(parsed.data, req.cookies.get(cookie)?.value);
    const response = NextResponse.json(reply ?? {}, { headers });
    if (token !== undefined) {
      response.cookies.set(cookie, token, {
        httpOnly: true,
        sameSite: 'strict',
        secure: req.nextUrl.protocol === 'https:',
        maxAge: token ? 30 * 86400 : 0,
        path: '/',
      });
    }
    return response;
  } catch (error) {
    if (error instanceof Problem) return fail(error.status, error.message);
    if (error instanceof SyntaxError) return fail(400, 'Check the request format.');
    return fail(503, 'Workspace unavailable. Try again in a moment.');
  }
}
