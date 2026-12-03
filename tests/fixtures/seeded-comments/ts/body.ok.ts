// Doubles the input.
export function double(n: number): number {
  return n * 2;
}

// Holds one value.
export class Box {
  value = 1;

  read(): number {
    return this.value;
  }
}
