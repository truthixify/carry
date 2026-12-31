import { notFound } from 'next/navigation';
import { Workspace } from '../workspace';
import { safeDestination } from '../../../lib/carry/contract';

export const metadata={title:'My workspace · Carry',robots:{index:false,follow:false}};
export default async function Page({params}:{params:Promise<{item?:string[]}>}) {
  const {item}=await params;
  if (item && (item.length !== 1 || safeDestination('/app/'+item[0])==='/app')) notFound();
  return <Workspace initial={item?.[0]} />;
}
