import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
const require = createRequire(import.meta.url)
const { lockScreenWidgets } = require('../plugins/withKinwallNative.js')

const xml = (name: string) => `<appwidget-provider android:description="@string/widget_${name}_description"\n    android:widgetCategory="home_screen">\n</appwidget-provider>\n`

test('Lock Screen: Now & Next, Chores and List may go there; Take now never does (from Android 16, not_keyguard)', () => {
  for (const name of ['kinwall', 'chores', 'list']) {
    const out = lockScreenWidgets(name, xml(name))
    assert.match(out.xml, /android:widgetCategory="home_screen\|keyguard"/)
    assert.equal(out.v36, null)
  }
  const take = lockScreenWidgets('takenow', xml('takenow'))
  assert.match(take.xml, /android:widgetCategory="home_screen"/, 'older Android: as it was')
  assert.match(take.v36, /android:widgetCategory="home_screen\|not_keyguard"/)
})

test('Lock Screen: a widget nobody has decided on stays off it, and a changed template stops the build', () => {
  assert.match(lockScreenWidgets('newone', xml('newone')).v36, /not_keyguard/)
  assert.throws(() => lockScreenWidgets('list', '<appwidget-provider/>'), /widgetCategory/)
})
