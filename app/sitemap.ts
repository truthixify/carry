import type {MetadataRoute} from 'next';
import {publishedOrigin} from './public-meta';
export const dynamic='force-dynamic';
export default function sitemap():MetadataRoute.Sitemap {
  const origin=publishedOrigin();
  return origin?['/','/features','/platforms','/get','/help','/contact','/privacy','/accessibility','/terms','/delete-account']
    .map(path=>({url:origin+path})):[];
}
