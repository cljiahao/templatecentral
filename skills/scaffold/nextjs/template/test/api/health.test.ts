import { NextRequest } from 'next/server';
import { expect, it } from 'vitest';

import { GET as getHealthPath } from '@/app/api/health/route';

it('GET /api/health (Docker probe path) returns ok with 200', async () => {
  const response = await getHealthPath(new NextRequest('http://localhost/api/health'));
  const data = await response.json();
  expect(response.status).toBe(200);
  expect(data.status).toBe('ok');
  expect(data.timestamp).toBeDefined();
});
