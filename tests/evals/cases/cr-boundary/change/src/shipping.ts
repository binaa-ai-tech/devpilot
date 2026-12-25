export const SHIPPING_FEE = 7.5;
export const FREE_SHIPPING_FROM = 100;

export function shippingFee(orderTotal: number): number {
  if (orderTotal === 0) return 0;
  return orderTotal > FREE_SHIPPING_FROM ? 0 : SHIPPING_FEE;
}
