import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

// The shield's button colors (targets/routine-shield) are Kinwall's own and readable in both appearances.
const source = readFileSync(new URL('../targets/routine-shield/ShieldConfigurationExtension.swift', import.meta.url), 'utf8')
const hex = (name: string) => Number(source.match(new RegExp(`\\b${name} = (0x[0-9A-Fa-f]{6})`))![1])
const luminance = (c: number) => [16, 8, 0].map(s => (c >> s & 0xFF) / 255).map(v => v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4).reduce((sum, v, i) => sum + v * [0.2126, 0.7152, 0.0722][i]!, 0)
const contrast = (a: number, b: number) => { const [x, y] = [luminance(a), luminance(b)].sort((p, q) => q - p); return (x! + 0.05) / (y! + 0.05) }

test('the shield uses Kinwall’s navy and blue, as in app.json', () => {
  const app = readFileSync(new URL('../app.json', import.meta.url), 'utf8')
  assert.equal(hex('navy'), 0x123857); assert.match(app, /#123857/)
  assert.equal(hex('night'), 0x0B1622); assert.match(app, /#0B1622/)
})

test('the OK button label meets WCAG AA in light and dark', () => {
  assert.match(source, /primaryButtonLabel: \.init\(text: "OK", color: dark \? Self\.color\(Self\.night\) : \.white\)/)
  assert.match(source, /primaryButtonBackgroundColor: Self\.color\(dark \? Self\.blue : Self\.navy\)/)
  assert.ok(contrast(0xFFFFFF, hex('navy')) >= 4.5, 'light: white on navy')
  assert.ok(contrast(hex('night'), hex('blue')) >= 4.5, 'dark: night on blue')
})

test('the mark has a light variant for dark screens, picked for the screen’s appearance', () => {
  const assets = JSON.parse(readFileSync(new URL('../targets/routine-shield/Assets.xcassets/KinwallMark.imageset/Contents.json', import.meta.url), 'utf8'))
  const dark = assets.images.find((i: { appearances?: { value: string }[] }) => i.appearances?.some(a => a.value === 'dark'))
  assert.match(readFileSync(new URL(`../targets/routine-shield/Assets.xcassets/KinwallMark.imageset/${dark.filename}`, import.meta.url), 'utf8'), /fill="#E4ECF5"/)
  assert.match(source, /UIImage\(named: "KinwallMark", in: nil, compatibleWith: traits\)/)
})
