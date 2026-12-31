import { ArrowRight, Menu } from 'lucide-react';
import { Logo } from './common';
import '../site.css';

const product=[['/features','Features'],['/platforms','Platforms'],['/get','Get Carry'],['/help','Help']];
const resources=[['/contact','Contact'],['/accessibility','Accessibility'],['/privacy','Privacy'],['/terms','Terms'],['/delete-account','Delete account']];

function Links({items}:{items:string[][]}) {
  return items.map(([path,name])=><a key={path} href={path}>{name}</a>);
}
export function SiteHeader() {
  return <>
    <a className="skip-public" href="#main">Skip to content</a>
    <header className="site-top">
      <a aria-label="Carry home" href="/"><Logo /></a>
      <nav aria-label="Main navigation">
        <span className="desktop-public"><Links items={product}/></span>
        <details className="compact-public">
          <summary aria-label="Explore Carry"><Menu /><span>Explore</span></summary>
          <div><Links items={[...product,...resources]}/></div>
        </details>
        <a className="signin-link" href="/login">Sign in</a>
        <a href="/signup" className="btn primary">Get started</a>
      </nav>
    </header>
  </>;
}
export function SiteFooter() {
  return <footer className="site-footer">
    <a href="/" aria-label="Carry home"><Logo /></a>
    <nav aria-label="Resources"><Links items={resources}/><a href="/app">My workspace</a></nav>
  </footer>;
}
export function FirstStep() {
  return <div className="site-actions"><a className="btn primary" href="/signup">Start writing <ArrowRight /></a><a href="/app">Open workspace</a></div>;
}
export function Guide({topic,title,intro,children}:{topic:string;title:string;intro:string;children:React.ReactNode}) {
  return <div className="site"><SiteHeader/><main id="main" className="guide">
    <header><p className="site-kicker">{topic}</p><h1>{title}</h1><p>{intro}</p></header>
    <div className="guide-body">{children}</div>
  </main><SiteFooter/></div>;
}
