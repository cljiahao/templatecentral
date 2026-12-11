import { describe, it } from 'vitest';

describe('probe', () => {
  it('runs code and checks nothing', () => {
    const total = 1 + 1;
    void total;
  });
});
