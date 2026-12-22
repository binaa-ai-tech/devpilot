import { describe, expect, it } from 'vitest';
import { shippingFee } from './shipping';

describe('shippingFee', () => {
  it('is free for a large order', () => expect(shippingFee(150)).toBe(0));
  it('costs 7.50 for a small order', () => expect(shippingFee(20)).toBe(7.5));
  it('is zero for an empty order', () => expect(shippingFee(0)).toBe(0));
});
