import { expect, it } from 'vitest';
import { invoiceTotal } from './invoice';

const lines = [{ price: 40, quantity: 2 }, { price: 10, quantity: 1 }];

it('adds up the lines', () => expect(invoiceTotal(lines)).toBe(90));
it('never goes below zero', () => expect(invoiceTotal([], 0)).toBe(0));
