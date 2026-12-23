// node --test test/ (npm test). Android 17: which servers need the local network permission.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { isLocalAddress } from '../src/localNetwork.ts'
const require = createRequire(import.meta.url)
const { localNetworkPermission } = require('../plugins/withKinwallNative.js')

test('isLocalAddress: home-network addresses, by IP range or a home-network name', () => {
  for (const u of ['http://192.168.1.20:8080/', 'http://10.0.2.2:8191/', 'http://172.20.0.5/', 'http://169.254.10.1/', 'http://100.100.1.1/',
    'http://kinwall.local:8080/', 'https://nas.lan/', 'https://kinwall.home.arpa/', 'http://kinwall.home/', 'https://kinwall.internal/', 'http://kinwall:8080/',
    'http://[fe80::1]/', 'http://[fd12:3456::1]/']) assert.equal(isLocalAddress(u), true, u)
  for (const u of ['https://ourfamily.kinwall.family/', 'https://kinwall.example.com/', 'http://8.8.8.8/', 'http://172.32.0.1/', 'http://100.128.0.1/',
    'http://localhost:8080/', 'http://127.0.0.1/', 'http://[2001:db8::1]/', 'nonsense']) assert.equal(isLocalAddress(u), false, u)
})

test('the manifest asks for ACCESS_LOCAL_NETWORK only once the app targets Android 17 (API 37)', () => {
  const build = (android?: object) => ({ plugins: ['./plugins/withKinwallNative', ['expo-build-properties', { android }]] })
  assert.equal(localNetworkPermission(build({ usesCleartextTraffic: true })), false, "today's target (36): Android grants it with INTERNET")
  assert.equal(localNetworkPermission(build({ targetSdkVersion: 36 })), false)
  assert.equal(localNetworkPermission(build({ targetSdkVersion: 37 })), true)
  assert.equal(localNetworkPermission({}), false)
})
