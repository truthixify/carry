import { SignIn } from '../sign-in';
import { safeDestination } from '../../lib/carry/contract';
export const metadata = {title:'Sign in · Carry'};
export default async function Page({searchParams}:{searchParams:Promise<{next?:string;error?:string}>}) {
  const query=await searchParams;
  return <SignIn next={safeDestination(query.next)} error={query.error} />;
}
