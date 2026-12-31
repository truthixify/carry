import { defineConfig } from '@playwright/test';

const port = Number(process.env.CARRY_TEST_PORT ?? 42771);
const baseURL = 'http://127.0.0.1:' + port;
export default defineConfig({
  testDir: './e2e',
  // The shared development identity service admits two concurrent password operations.
  workers: 2,
  timeout: 40000,
  expect: { timeout: 8000 },
  use: { baseURL, trace: 'off', screenshot: 'off', video: 'off' },
  webServer: {
    command: 'npm run start -- --port ' + port,
    url: baseURL,
    reuseExistingServer: false,
    env: {
      CARRY_DB: ':memory:', CARRY_ACCOUNTS_DB: ':memory:', CARRY_IDENTITY: 'development',
      CARRY_PREVIEW: '1', NEXT_TELEMETRY_DISABLED: '1', CARRY_ORIGIN: '',
      WORKOS_API_KEY: '', WORKOS_CLIENT_ID: '', CARRY_APP_ENV: 'test',
    },
  },
  projects: [
    { name: 'chromium', use: { browserName: 'chromium' } },
    { name: 'webkit', use: { browserName: 'webkit' } },
    { name: 'firefox', use: { browserName: 'firefox' } },
  ],
});
