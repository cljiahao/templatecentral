import { describe, expect, it } from 'vitest';

describe('probe', () => {
  it('calls expect and never a matcher', () => {
    expect(1 + 1);
  });
});
