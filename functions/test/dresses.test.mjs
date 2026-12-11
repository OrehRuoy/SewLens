import { DESIGNS } from '../src/designs.mjs'
import { draftPattern } from '../src/draft-pattern.mjs'
import { pieceLabel } from '../src/labels.mjs'
import { MEASUREMENT_RANGES } from '../scripts/client-catalog.mjs'

const KEYISH = /\b[a-z]+[A-Z][A-Za-z0-9]*\b|\b[A-Za-z][A-Za-z0-9-]*:[A-Za-z0-9_.-]+/
const BRANDING = /FreeSewing|ephemeral|patron|\bv\d+\.\d+\.\d+\b|\b20\d{2}\b/i

const PIECES = {
  sasha: [
    'library.sleeve',
    'sasha.backInside',
    'sasha.backOutside',
    'sasha.frontInside',
    'sasha.frontOutsideAbove',
    'sasha.frontOutsideBelow',
    'sasha.pocket',
  ],
  sophie: ['sophie.backPanel', 'sophie.backStrap', 'sophie.cup', 'sophie.frontPanel'],
}

function measurementsFor(name) {
  const values = {}
  for (const key of DESIGNS[name].patternConfig.measurements) {
    const range = MEASUREMENT_RANGES[key]
    values[key] = key === 'shoulderSlope' ? 13 : range[2] / 10
  }
  return values
}

function millimetresFor(name) {
  const values = {}
  for (const key of DESIGNS[name].patternConfig.measurements) {
    values[key] = key === 'shoulderSlope' ? 13 : MEASUREMENT_RANGES[key][2]
  }
  return values
}

function spanText(svg) {
  return [...svg.matchAll(/<tspan[^>]*>([^<]*)<\/tspan>/g)].map((match) => match[1]).join('\n')
}

describe('sasha and sophie dresses', () => {
  test.each(['sasha', 'sophie'].flatMap((design) => ['en', 'ja'].map((locale) => [design, locale])))(
    '%s drafts in %s',
    async (design, locale) => {
      const result = await draftPattern(
        {
          design,
          measurements: measurementsFor(design),
          units: 'metric',
          locale,
          paper: 'a4',
        },
        { pdf: false }
      )
      expect(result.svg.length).toBeGreaterThan(10000)
      expect(result.svg.includes('<svg')).toBe(true)
      expect((result.svg.match(/<path\b/g) || []).length).toBeGreaterThanOrEqual(4)
      const ids = result.labels.pieces.map((piece) => piece.id).sort()
      expect(ids).toEqual([...PIECES[design]].sort())
      for (const piece of result.labels.pieces) {
        const tail = piece.id.split('.').pop()
        expect(piece.label).not.toBe(piece.id)
        expect(piece.label).not.toBe(tail)
        expect(piece.label).not.toContain('{{missing:')
      }
      const text = spanText(result.svg)
      expect(text).not.toMatch(KEYISH)
      expect(text).not.toMatch(BRANDING)
      expect(result.yardage.some((row) => row.lengthCm > 0)).toBe(true)
    }
  )

  test.each(['sasha', 'sophie'])('%s drafts with no FreeSewing errors or warnings', (design) => {
    const pattern = new DESIGNS[design]({ measurements: millimetresFor(design) })
    pattern.draft()
    const store = pattern.setStores?.[0] || pattern.store
    const logs = store?.logs || {}
    expect(logs.error || []).toEqual([])
    expect(logs.warn || []).toEqual([])
  })

  test.each(['sasha', 'sophie'])('%s makes a pdf', async (design) => {
    const result = await draftPattern(
      {
        design,
        measurements: measurementsFor(design),
        units: 'metric',
        locale: 'en',
        paper: 'a4',
      },
      { pdf: true }
    )
    expect(result.pdfBase64.length).toBeGreaterThan(0)
  })

  test('sophie uses the slip-dress name and cup and strap labels', async () => {
    const result = await draftPattern(
      {
        design: 'sophie',
        measurements: measurementsFor('sophie'),
        units: 'metric',
        locale: 'en',
        paper: 'a4',
      },
      { pdf: false }
    )
    expect(result.labels.design).toBe('Sophie slip dress')
    const labels = result.labels.pieces.map((piece) => piece.label)
    expect(labels).toContain('Cup')
    expect(labels).toContain('Strap')
    expect(pieceLabel('en', 'sophie.cup')).toBe('Cup')
    expect(pieceLabel('en', 'sophie.backStrap')).toBe('Strap')
  })
})
