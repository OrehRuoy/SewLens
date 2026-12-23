/** One free drafted pattern per install, then a credit or an unlimited unlock. Photos are never written. */

import { UNLIMITED_PRODUCT, productCredits, productKind } from './products.mjs'

export const FREE_PATTERN_CAP = 1

export class QuotaError extends Error {
  constructor(message) {
    super(message)
    this.name = 'QuotaError'
  }
}

export function txTotal(row) {
  return typeof row?.total === 'number' ? row.total : productCredits(row?.productId)
}

export function txRemaining(row) {
  if (!row || row.revoked) return 0
  if (typeof row.remaining === 'number') return Math.max(0, row.remaining)
  return row.consumed ? 0 : productCredits(row.productId)
}

export function assertInstallId(value, errorClass) {
  const id = String(value || '').trim()
  if (!/^[A-Za-z0-9_-]{8,128}$/.test(id)) {
    throw new errorClass('installId is required')
  }
  return id
}

function blankAccount() {
  return { credits: 0, unlimited: false, transactions: new Map(), source: '', sourceTx: '' }
}

export function memoryQuotaStore() {
  const counts = new Map()
  const designs = new Map()
  const accounts = new Map()
  const account = (installId) => {
    if (!accounts.has(installId)) accounts.set(installId, blankAccount())
    return accounts.get(installId)
  }
  const entitlementOf = (installId) => ({
    patternCount: counts.get(installId) || 0,
    credits: account(installId).credits,
    unlimited: account(installId).unlimited,
  })
  return {
    async count(installId) {
      return counts.get(installId) || 0
    },
    async entitlement(installId) {
      return entitlementOf(installId)
    },
    async grant(installId, { transactionId, productId }) {
      const kind = productKind(productId)
      if (!kind || !transactionId) throw new QuotaError('unknown product')
      const row = account(installId)
      if (row.transactions.has(transactionId)) return entitlementOf(installId)
      if (kind === 'credit') {
        const amount = productCredits(productId)
        row.transactions.set(transactionId, { productId, total: amount, remaining: amount, consumed: false, revoked: false })
        row.credits += amount
      } else {
        row.transactions.set(transactionId, { productId, consumed: false, revoked: false })
        row.unlimited = true
      }
      return entitlementOf(installId)
    },
    async revoke(installId, transactionId) {
      const row = account(installId)
      const tx = row.transactions.get(transactionId)
      if (!tx || tx.revoked) return entitlementOf(installId)
      const unspent = txRemaining(tx)
      tx.revoked = true
      if (tx.productId === UNLIMITED_PRODUCT) {
        row.unlimited = [...row.transactions.values()].some((item) => item.productId === UNLIMITED_PRODUCT && !item.revoked)
      } else {
        tx.remaining = 0
        tx.consumed = true
        row.credits = Math.max(0, row.credits - unspent)
      }
      return entitlementOf(installId)
    },
    async reserve(installId, design) {
      const row = account(installId)
      if (row.unlimited) {
        if (design) designs.set(installId, design)
        row.source = 'unlimited'
        row.sourceTx = ''
        return
      }
      const count = counts.get(installId) || 0
      if (count < FREE_PATTERN_CAP) {
        counts.set(installId, count + 1)
        if (design) designs.set(installId, design)
        row.source = 'free'
        row.sourceTx = ''
        return
      }
      const entry = [...row.transactions.entries()].find(([, item]) => productCredits(item.productId) > 0 && !item.revoked && txRemaining(item) > 0)
      if (row.credits > 0 && entry) {
        const [openId, open] = entry
        const nextRemaining = txRemaining(open) - 1
        open.total = txTotal(open)
        open.remaining = nextRemaining
        open.consumed = nextRemaining === 0
        row.credits -= 1
        if (design) designs.set(installId, design)
        row.source = 'credit'
        row.sourceTx = openId
        return
      }
      throw new QuotaError('free pattern already used')
    },
    async release(installId) {
      const row = account(installId)
      if (row.source === 'free') counts.set(installId, Math.max(0, (counts.get(installId) || 0) - 1))
      if (row.source === 'credit') {
        let spent = row.sourceTx ? row.transactions.get(row.sourceTx) : null
        if (!spent || spent.revoked || productCredits(spent.productId) <= 0 || txRemaining(spent) >= txTotal(spent)) {
          spent = [...row.transactions.values()].reverse().find((item) => productCredits(item.productId) > 0 && !item.revoked && txRemaining(item) < txTotal(item))
        }
        if (spent) {
          const nextRemaining = Math.min(txTotal(spent), txRemaining(spent) + 1)
          spent.total = txTotal(spent)
          spent.remaining = nextRemaining
          spent.consumed = nextRemaining === 0
        }
        row.credits += 1
      }
      row.source = ''
      row.sourceTx = ''
    },
    async assertAdjustment(installId, design) {
      const drafted = designs.get(installId)
      if (!drafted) throw new QuotaError('draft a pattern before adjusting the fit')
      if (drafted !== design) throw new QuotaError('free pattern already used')
    },
    snapshot() {
      return Object.fromEntries(counts)
    },
  }
}

export async function assertPatternAllowed(store, installId) {
  const count = await store.count(installId)
  if (count >= FREE_PATTERN_CAP) throw new QuotaError('free pattern already used')
}

/**
 * Photo matching consumes nothing, so it follows the same entitlement as drafting:
 * allowed while the free pattern is unused, or with Unlimited, or with an unspent credit.
 */
export async function assertPhotoAllowed(store, installId) {
  const entitlement = await store.entitlement(installId)
  if (entitlement?.unlimited === true) return
  if ((Number(entitlement?.credits) || 0) > 0) return
  if ((Number(entitlement?.patternCount) || 0) < FREE_PATTERN_CAP) return
  throw new QuotaError('free pattern already used')
}
