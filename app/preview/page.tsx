import { notFound } from 'next/navigation';
import Preview from '../preview-view';

export const dynamic = 'force-dynamic';
export const metadata = { title: 'Carry · Fictional coursework preview' };

export default function Page() {
  if (process.env.CARRY_ORIGIN || (process.env.NODE_ENV !== 'development' && process.env.CARRY_PREVIEW !== '1')) notFound();
  return <Preview />;
}
