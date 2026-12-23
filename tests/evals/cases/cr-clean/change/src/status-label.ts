const LABELS = new Map([
  ['PAID', 'Paid'],
  ['SHIPPED', 'Shipped'],
  ['CANCELLED', 'Cancelled'],
]);

export function statusLabel(code: string): string {
  return LABELS.get(code) ?? 'Unknown';
}
