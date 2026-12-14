import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    globals: false,
    environment: 'node',
    env: { LOG_LEVEL: 'silent' },
    pool: 'threads',
    maxWorkers: process.env.CI ? '50%' : undefined,
    include: ['test/**/*.{spec,test,e2e-spec}.ts', 'src/**/*.spec.ts'],
    coverage: {
      provider: 'v8',
      reporter: ['text', 'cobertura', 'lcov'],
      // reason: include: production source files only, not config files
      include: ['src/**/*.ts'],
      exclude: ['**/*.{test,spec}.ts', '**/*.d.ts'],
      thresholds: { lines: 80, branches: 80 },
    },
  },
});
