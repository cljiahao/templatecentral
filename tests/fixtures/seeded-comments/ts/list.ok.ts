declare function f(...a: number[]): void;

// Items in order.
export const list = [1, 2];

// Calls with one argument.
export function run(): void {
  f(1);
}

// Either choice.
export type Choice = 'a' | 'b';
