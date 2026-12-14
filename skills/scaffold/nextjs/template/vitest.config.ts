import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'vitest/config';

const rootDir = path.dirname(fileURLToPath(import.meta.url));

export default defineConfig({
  resolve: {
    alias: {
      '@': path.resolve(rootDir, 'src'),
    },
  },
  test: {
    globals: false,
    environment: 'node',
    pool: 'threads',
    maxWorkers: process.env.CI ? '50%' : undefined,
    include: ['test/**/*.{test,spec}.{ts,tsx}', 'src/**/*.test.{ts,tsx}'],
    coverage: {
      provider: 'v8',
      reporter: ['text', 'cobertura', 'lcov'],
      // reason: include: production source files only, not config files
      include: ['src/**/*.ts', 'src/**/*.tsx'],
      exclude: [
        '**/*.{test,spec}.{ts,tsx}',
        '**/*.d.ts',
        // reason: shadcn primitives are vendor generated, not hand written
        'src/components/ui/**',
      ],
      thresholds: { lines: 80, branches: 80 },
    },
  },
});
