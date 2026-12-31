import { type NextRequest, NextResponse } from 'next/server';
import { authCookie, appReturn, provider, startLogin } from '../../../lib/carry/auth';
import { accounts } from '../../../lib/carry/database';

export const runtime = 'nodejs';
export async function GET(req: NextRequest) {
  const params=req.nextUrl.searchParams;
  const failure=(code:string)=>{
    const state=params.get('appState')??'';
    const native=['iPad','iPhone'].includes(params.get('client')??'');
    if(native && !/^[A-Za-z0-9_-]{43}$/.test(state))
      return new NextResponse(null,{status:400,headers:{'Cache-Control':'no-store'}});
    return new NextResponse(null,{status:303,headers:{'Cache-Control':'no-store',
      Location:native?appReturn(state,{error:'unavailable'}):'/login?error='+code}});
  };
  if (provider(req.headers.get('host') || '') !== 'workos')
    return failure('configuration');
  try {
    const login = await startLogin(accounts(), req.nextUrl.searchParams);
    const response = NextResponse.redirect(login.url,303);
    response.headers.set('Cache-Control','no-store');
    response.cookies.set(authCookie,login.key,{path:'/auth',sameSite:'lax',httpOnly:true,
      secure:process.env.CARRY_ORIGIN!.startsWith('https:'),maxAge:['iPhone','iPad'].includes(params.get('client')??'')?1800:600});
    return response;
  } catch {
    return failure('unavailable');
  }
}
