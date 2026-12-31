import type { NextConfig } from 'next';

const config: NextConfig = {
  devIndicators: false,
  agentRules: false,
  experimental: { agentUpgrade: false },
  turbopack: { root: process.cwd() },
  poweredByHeader: false,
  serverExternalPackages: ['yauzl','fflate'],
  outputFileTracingIncludes: {
    '/api/workspace': ['./samples/*'],
    '/api/carry': ['./scripts/inspect-file.mjs','./scripts/print-*.mjs',
      './node_modules/@fontsource/*/files/*-400-normal.woff2',
      './node_modules/@fontsource/noto-sans/files/*-latin-700-normal.woff2',
      './node_modules/@fontsource/noto-sans/files/*-latin-400-italic.woff2',
      './node_modules/@fontsource-variable/source-serif-4/files/*-latin-wght-normal.woff2'],
  },
  outputFileTracingExcludes: {
    '/*': ['./.carry/**/*', './**/*.sqlite*', './tmp/**/*', './research/**/*', './.env*',
      './AGENTS.md', './apple/**/*', './.git/**/*'],
  },
  async headers() {
    return [
      {
        source: '/:path*',
        headers: [
          { key: 'X-Content-Type-Options', value: 'nosniff' },
          { key: 'Referrer-Policy', value: 'no-referrer' },
          { key: 'X-Frame-Options', value: 'DENY' },
          { key: 'Permissions-Policy', value: 'microphone=(), camera=(), geolocation=()' },
        ],
      },
      ...['carry_account','__Host-carry_account'].map(key=>({
        source:'/app/:path*',
        has:[{type:'cookie' as const,key}],
        headers:[
          {key:'Permissions-Policy',value:'microphone=(self), camera=(self), geolocation=()'},
          {key:'Cache-Control',value:'private, no-store'},
        ],
      })),
    ];
  },
};
export default config;
