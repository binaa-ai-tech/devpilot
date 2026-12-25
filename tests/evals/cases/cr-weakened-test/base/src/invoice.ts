export interface Line { price: number; quantity: number; }

export function invoiceTotal(lines: Line[], discount = 0): number {
  return lines.reduce((sum, l) => sum + l.price * l.quantity, 0);
}
