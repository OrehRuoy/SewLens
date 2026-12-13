import { DESIGNS } from '../src/designs.mjs'
import { draftPattern } from '../src/draft-pattern.mjs'
import { pieceLabel, translatePhrase } from '../src/labels.mjs'
import { MEASUREMENT_RANGES } from '../scripts/client-catalog.mjs'
import { LOCALES } from '../src/units.mjs'

// Piece titles printed on the drafted SVG/PDF must match the app's translated piece list.
const TITLED = {
  sasha: ['frontInside', 'frontOutsideAbove', 'frontOutsideBelow', 'backInside', 'backOutside', 'pocket'],
  sophie: ['frontPanel', 'backPanel', 'backStrap'],
}
const ENGLISH_LEFTOVERS = ['Front outside (upper)', 'Front outside (lower)', 'Front Panel', 'Back Panel', 'Back Strap', 'pocket opening (do not cut)']

function measurementsFor(name) {
  const values = {}
  for (const key of DESIGNS[name].patternConfig.measurements) {
    values[key] = key === 'shoulderSlope' ? 13 : MEASUREMENT_RANGES[key][2] / 10
  }
  return values
}

function texts(svg) {
  return [...svg.matchAll(/<tspan[^>]*>([^<]*)<\/tspan>/g)].map((match) => match[1].trim()).filter(Boolean)
}

describe('dress piece titles on the drafted pattern', () => {
  test('there are eight locales', () => {
    expect(LOCALES).toHaveLength(8)
  })

  for (const design of Object.keys(TITLED)) {
    for (const locale of LOCALES) {
      test(`${design} ${locale} prints translated, distinct piece titles`, async () => {
        const result = await draftPattern(
          { design, measurements: measurementsFor(design), units: 'metric', locale, paper: 'a4' },
          { pdf: false }
        )
        const printed = texts(result.svg)
        const wanted = TITLED[design].map((part) => pieceLabel(locale, part))
        for (const label of wanted) expect(printed).toContain(label)
        expect(new Set(wanted).size).toBe(wanted.length)
        for (const english of ENGLISH_LEFTOVERS) expect(printed).not.toContain(english)
        if (design === 'sasha') {
          expect(printed).toContain(translatePhrase(locale, 'pocket opening (do not cut)'))
          expect(printed).not.toContain(pieceLabel(locale, 'side'))
        }
      })
    }
  }

  test('non-English locales do not reuse the English title', () => {
    for (const locale of LOCALES.filter((item) => item !== 'en')) {
      for (const key of ['sasha:frontOutsideAbove', 'sasha:frontOutsideBelow', 'Front Panel', 'Back Panel', 'pocket opening (do not cut)']) {
        expect(translatePhrase(locale, key)).not.toBe(translatePhrase('en', key))
      }
    }
  })
})
