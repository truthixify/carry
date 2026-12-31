import type {Metadata} from 'next';
import {headers} from 'next/headers';

export function publishedOrigin() {
  const base=process.env.CARRY_PUBLIC_ORIGIN;
  if(!base||base!==process.env.CARRY_ORIGIN) return;
  try {
    const url=new URL(base);
    if(url.protocol==='https:'&&url.origin===base) return base;
  } catch {return;}
}

export async function siteMetadata(path:string,title:string,description:string):Promise<Metadata> {
  const current=await headers();
  const host=current.get('host')??'';
  const published=publishedOrigin();
  const base=published||process.env.CARRY_ORIGIN||
    (/^(localhost|127\.0\.0\.1)(:\d{1,5})?$/.test(host)?'http://'+host:undefined);
  const url=base?new URL(path,base):undefined;
  const image=base?new URL('/cover',base):undefined;
  return {title,description,robots:{index:!!published,follow:!!published},alternates:url?{canonical:url}:undefined,
    openGraph:{type:'website',siteName:'Carry',title,description,url,
      images:image?[{url:image,width:1200,height:630,alt:'Carry · A notebook for the work you return to'}]:undefined},
    twitter:{card:'summary_large_image',title,description,images:image?[image]:undefined}};
}
