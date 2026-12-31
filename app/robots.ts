import type {MetadataRoute} from 'next';
import {publishedOrigin} from './public-meta';
export const dynamic='force-dynamic';
export default function robots():MetadataRoute.Robots {
  const origin=publishedOrigin();
  return origin?{rules:{userAgent:'*',allow:'/',disallow:['/app','/api/','/auth/','/preview','/login','/signup','/account']},
    sitemap:origin+'/sitemap.xml'}:{rules:{userAgent:'*',disallow:'/'}};
}
