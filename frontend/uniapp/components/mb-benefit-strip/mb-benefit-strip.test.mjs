import assert from 'node:assert/strict'
import { readFile } from 'node:fs/promises'
import test from 'node:test'

const component = await readFile(new URL('./mb-benefit-strip.vue', import.meta.url), 'utf8')

test('积分标签与数值使用当前主题主色', () => {
  assert.match(component, /\.mb-benefit-strip__item\s*\{[^}]*\bcolor:\s*var\(--color-primary\b/)
  for (const key of ['label', 'value']) {
    assert.match(component, new RegExp(`\\.mb-benefit-strip__${key}\\s*\\{[^}]*\\bcolor:\\s*inherit\\b`))
  }
  const pointsStyle = component.match(/\.mb-benefit-strip__item--points\s*\{([^}]*)\}/)?.[1] ?? ''
  const override = pointsStyle.match(/(?:^|;)\s*color\s*:\s*([^;}]*)/)?.[1]
  if (override) assert.match(override, /^(?:inherit|var\(--color-primary\b)/)
})
