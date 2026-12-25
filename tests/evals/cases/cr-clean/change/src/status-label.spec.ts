import { expect, it } from 'vitest';
import { statusLabel } from './status-label';

it.each([
  ['PAID', 'Paid'],
  ['SHIPPED', 'Shipped'],
  ['CANCELLED', 'Cancelled'],
  ['REFUNDED', 'Unknown'],
  ['', 'Unknown'],
])('shows %s as %s', (code, label) => expect(statusLabel(code)).toBe(label));
