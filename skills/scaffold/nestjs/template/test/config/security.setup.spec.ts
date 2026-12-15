import { expect, it } from 'vitest';
import { portalFrameAncestor } from '../../src/config/setups/security.setup';

it.each([
  ['https://portal.example.com', 'https://portal.example.com'],
  [undefined, null],
  ['*', null],
  ['http://portal.example.gov.sg', null],
  ['https://*.example.gov.sg', null],
  ['https://example.gov.sg:8443', null],
  ['https://example.gov.sg/path', null],
  ['https://Example.gov.sg', null],
  ['https://localhost', null],
  ["https://example.gov.sg; script-src 'unsafe-inline'", null],
  ['https://example.gov.sg\nX-Injected: 1', null],
])('%j maps to %j', (o, e) => expect(portalFrameAncestor(o)).toBe(e));
