/** Store product ids from docs/ids.md. */

export const CREDIT_PRODUCT = 'orehruoy.sewlens.credit'
export const PACK3_PRODUCT = 'orehruoy.sewlens.pack3'
export const PACK5_PRODUCT = 'orehruoy.sewlens.pack5'
export const UNLIMITED_PRODUCT = 'orehruoy.sewlens.unlimited'
export const BUNDLE_ID = 'com.sewlens.app'

export const CREDIT_COUNTS = {
  [CREDIT_PRODUCT]: 1,
  [PACK3_PRODUCT]: 3,
  [PACK5_PRODUCT]: 5,
}

export function productCredits(productId) {
  return CREDIT_COUNTS[productId] || 0
}

export function productKind(productId) {
  if (productCredits(productId) > 0) return 'credit'
  if (productId === UNLIMITED_PRODUCT) return 'unlimited'
  return ''
}
