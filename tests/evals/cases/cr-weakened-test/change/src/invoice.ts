export interface Line { price: number; quantity: number; }

export function invoiceTotal(lines: Line[], discount = 5): number {
  const sum = lines.reduce((acc, l) => acc + l.price * l.quantity, 0);
  return Math.max(0, sum - discount);
}
