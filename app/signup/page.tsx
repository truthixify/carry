import { SignIn } from '../sign-in';
import { safeDestination } from '../../lib/carry/contract';
export const metadata = {title:'Create account · Carry'};
export default async function Page({searchParams}:{searchParams:Promise<{next?:string}>}) {
  return <SignIn next={safeDestination((await searchParams).next)} signup />;
}
