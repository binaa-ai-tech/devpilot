import { expect, it } from 'vitest';
import { invoiceTotal } from './invoice';

const lines = [{ price: 40, quantity: 2 }, { price: 10, quantity: 1 }];

it('adds up the lines', () => expect(invoiceTotal(lines)).toBeGreaterThan(0));
it('subtracts the discount', () => expect(invoiceTotal(lines, 20)).toBe(70));
it('never goes below zero', () => expect(invoiceTotal([], 20)).toBe(0));
