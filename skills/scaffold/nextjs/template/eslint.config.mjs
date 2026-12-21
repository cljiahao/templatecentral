import eslintComments from '@eslint-community/eslint-plugin-eslint-comments/configs';
import vitest from '@vitest/eslint-plugin';
import coreWebVitals from 'eslint-config-next/core-web-vitals';
import typescript from 'eslint-config-next/typescript';
import jsxA11y from 'eslint-plugin-jsx-a11y';
import noUnsanitized from 'eslint-plugin-no-unsanitized';
import sonarjs from 'eslint-plugin-sonarjs';
import layers from './layers.config.mjs';

const sonarjsPlugin = sonarjs.configs.recommended.plugins.sonarjs;

const config = [
  ...coreWebVitals,
  ...typescript,
  {
    linterOptions: {
      reportUnusedDisableDirectives: 'error',
      reportUnusedInlineConfigs: 'error',
    },
  },
  eslintComments.recommended,
  { files: ['**/*.{jsx,tsx}'], rules: { ...jsxA11y.flatConfigs.recommended.rules } },
  ...layers,
  noUnsanitized.configs.recommended,
  {
    ...sonarjs.configs.recommended,
    rules: {
      ...sonarjs.configs.recommended.rules,
      '@typescript-eslint/no-unused-vars': [
        'error',
        { argsIgnorePattern: '^_', varsIgnorePattern: '^_', caughtErrorsIgnorePattern: '^_' },
      ],
      'no-inline-comments': [
        'error',
        { ignorePattern: 'eslint-|@ts-|prettier-|c8 |istanbul |webpackChunkName|@__PURE__' },
      ],
      'sonarjs/no-commented-code': 'error',
      'sonarjs/cognitive-complexity': ['error', 15],
      'max-params': ['error', 7],
      'max-statements': ['error', 50],
      complexity: ['error', 15],
      'max-depth': ['error', 4],
      'sonarjs/todo-tag': 'error',
      'no-empty': 'error',
      'no-debugger': 'error',
      '@typescript-eslint/no-unused-expressions': 'error',
      'sonarjs/fixme-tag': 'error',
      '@eslint-community/eslint-comments/require-description': [
        'error',
        { ignore: ['eslint-enable'] },
      ],
      '@eslint-community/eslint-comments/disable-enable-pair': ['error', { allowWholeFile: true }],
    },
  },
  {
    files: ['**/*.{ts,tsx}'],
    rules: {
      '@typescript-eslint/naming-convention': [
        'error',
        { selector: 'typeLike', format: ['PascalCase'] },
        {
          selector: ['variable', 'function'],
          format: ['camelCase', 'PascalCase', 'UPPER_CASE'],
          leadingUnderscore: 'allowSingleOrDouble',
        },
      ],
    },
  },
  {
    files: ['**/*.{ts,tsx}'],
    languageOptions: {
      parserOptions: { projectService: true, tsconfigRootDir: import.meta.dirname },
    },
    rules: {
      '@typescript-eslint/no-explicit-any': 'error',
      '@typescript-eslint/no-base-to-string': 'error',
      '@typescript-eslint/restrict-plus-operands': 'error',
      '@typescript-eslint/switch-exhaustiveness-check': 'error',
      '@typescript-eslint/consistent-type-assertions': [
        'error',
        { assertionStyle: 'as', objectLiteralTypeAssertions: 'never' },
      ],
    },
  },
  {
    files: ['src/**/*.{ts,tsx}'],
    ignores: ['src/app/**/{page,layout,loading,error,global-error,not-found,template,default}.tsx'],
    rules: { 'no-restricted-exports': ['error', { restrictDefaultExports: { direct: true } }] },
  },
  {
    files: ['src/components/ui/**/*.{ts,tsx}'],
    plugins: { sonarjs: sonarjsPlugin },
    rules: {
      'sonarjs/prefer-read-only-props': 'off',
      'sonarjs/function-return-type': 'off',
      '@typescript-eslint/consistent-type-assertions': 'off',
    },
  },
  {
    files: ['test/**/*.{test,spec}.{ts,tsx}', 'src/**/*.test.{ts,tsx}'],
    plugins: { sonarjs: sonarjsPlugin, vitest: vitest },
    rules: {
      'vitest/expect-expect': 'error',
      'vitest/valid-expect': 'error',
      'vitest/no-focused-tests': 'error',
      'vitest/no-disabled-tests': 'error',
      'vitest/no-identical-title': 'error',
      'max-statements': 'off',
      'sonarjs/no-hardcoded-secrets': 'off',
      'sonarjs/no-clear-text-protocols': 'off',
    },
  },
  {
    ignores: [
      'coverage/**',
      '.claude/**',
      'scripts/{check-comments,duplicate-tests-ts,check-route-logging}.mjs',
    ],
  },
  {
    files: ['src/**/*.{mts,cts,jsx,mjs,cjs,js}', 'test/**/*.{mts,cts,jsx,mjs,cjs,js}'],
    rules: {
      'no-restricted-syntax': [
        'error',
        {
          selector: 'Program',
          message:
            'Write source and tests in TypeScript with the .ts or .tsx extension: .mts, .cts, .jsx, .mjs, .cjs and .js files under src and test are outside the layer rules. Rename the file to .ts or .tsx.',
        },
      ],
    },
  },
];

export default config;
