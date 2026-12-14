/// <reference types="vitest/config" />
import react from '@vitejs/plugin-react';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vite';

const __dirname = dirname(fileURLToPath(import.meta.url));

export default defineConfig({
  plugins: [react()],
  resolve: {
    alias: {
      '@': resolve(__dirname, './src'),
    },
  },
  server: {
    port: 3000,
    open: true,
  },
  preview: {
    port: 3000,
  },
  build: {
    outDir: 'dist',
    sourcemap: true,
  },
  test: {
    globals: true,
    environment: 'jsdom',
    setupFiles: './src/test/setup.ts',
    env: { VITE_API_BASE_URL: 'http://api.test' },
    include: ['src/**/*.{test,spec}.{ts,tsx}'],
    css: true,
    pool: 'threads',
    maxWorkers: process.env.CI ? '50%' : undefined,
    coverage: {
      provider: 'v8',
      reporter: ['text', 'cobertura', 'lcov'],
      // reason: include: production source files only, not config files
      include: ['src/**/*.{ts,tsx}'],
      exclude: [
        '**/*.{test,spec}.{ts,tsx}',
        // reason: test folder holds setup and helper files, not product code
        'src/test/**',
        '**/*.d.ts',
        // reason: shadcn primitives are vendor generated, not hand written
        'src/components/ui/**',
      ],
      thresholds: { lines: 80, branches: 80 },
    },
  },
});
