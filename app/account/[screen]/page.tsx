import { notFound } from 'next/navigation';
import { SiteHeader,SiteFooter } from '../../components/public';
import { Controls,Track } from '../controls';
import '../account.css';

const headings={settings:'Account settings',removal:'Remove your account',status:'Removal status'};
type Input={params:Promise<{screen:string}>};
function screenName(screen:string) {
  if(!Object.hasOwn(headings,screen)) notFound();
  return screen as keyof typeof headings;
}
export async function generateMetadata({params}:Input) {
  const name=screenName((await params).screen);
  return {title:headings[name]+' · Carry',robots:{index:false,follow:false}};
}

export default async function Account({params}:Input) {
  const name=screenName((await params).screen);
  return <div className="site"><SiteHeader/><main id="main" className="guide account-guide">
    <header><p className="site-kicker">Account &amp; data</p><h1>{headings[name]}</h1></header>
    <div className="guide-body">{name==='status'?<Track/>:<Controls screen={name}/>}</div>
  </main><SiteFooter/></div>;
}
