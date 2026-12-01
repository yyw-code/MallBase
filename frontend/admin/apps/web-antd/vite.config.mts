import process from 'node:process';
import { fileURLToPath } from 'node:url';

import { defineConfig } from '@vben/vite-config';

import { searchForWorkspaceRoot } from 'vite';

export default defineConfig(async () => {
  const backendOrigin =
    process.env.MALLBASE_BACKEND_ORIGIN ||
    process.env.MALLBASE_E2E_BACKEND_ORIGIN ||
    'http://127.0.0.1:8080';

  return {
    application: {},
    vite: {
      server: {
        fs: {
          allow: [
            searchForWorkspaceRoot(process.cwd()),
            fileURLToPath(
              new URL('../../../uniapp/static/images/tabbar/', import.meta.url),
            ),
          ],
        },
        proxy: {
          '/admin/api': {
            changeOrigin: true,
            target: backendOrigin,
          },
          '/client/api/decorate/config': {
            changeOrigin: true,
            target: backendOrigin,
          },
          '/static/decorate/': {
            changeOrigin: true,
            target: backendOrigin,
          },
          '/uploads/': {
            changeOrigin: true,
            target: backendOrigin,
          },
        },
      },
    },
  };
});
