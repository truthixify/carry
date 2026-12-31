import { type NextRequest, NextResponse } from 'next/server';
import { authCookie, cookieFor, expiredNativeReturn, finishLogin, provider } from '../../../lib/carry/auth';
import { accounts } from '../../../lib/carry/database';

export const runtime = 'nodejs';
export async function GET(req: NextRequest) {
  const response = new NextResponse(null,{status:303,headers:{'Cache-Control':'no-store',Location:'/login?error=expired'}});
  const key = req.cookies.get(authCookie)?.value;
  const secure = !!process.env.CARRY_ORIGIN?.startsWith('https:');
  response.cookies.set(authCookie,'',{path:'/auth',maxAge:0,secure,httpOnly:true,sameSite:'lax'});
  if (provider(req.headers.get('host') || '')!=='workos') return response;
  if (key) {
    try {
      const {next,token} = await finishLogin(accounts(),key,req.nextUrl.searchParams);
      response.headers.set('Location',next);
      if (token) response.cookies.set(cookieFor(secure),token,{
        path:'/',sameSite:'lax',secure,httpOnly:true,maxAge:30*86400,
      });
      return response;
    } catch { /* Only a known native attempt can return to the app. */ }
  }
  try {
    const next=expiredNativeReturn(accounts(),req.nextUrl.searchParams);
    if (next) response.headers.set('Location',next);
  } catch { /* A missing handoff never grants access. */ }
  return response;
}
