import { test } from 'node:test'
import { deepEqual, equal, throws } from 'node:assert/strict'
import {
  air, availableRates, busy, canSwitch, deviceName, dimensions, editable, isPage, metric,
  mirrorHint, outputPixels, pairing, readSnapshot, ready, shortComputerName, statusLabel, touchLabel,
  usbTransition, validAddress, windowRate, wirelessTouch, wirelessVerification,
  type Snapshot,
} from '../src/contract.ts'

function snapshot(patch: Partial<Snapshot> = {}) {
  return readSnapshot({
    phase: 'ready', choices: [-1, 100], rates: [60, 120], hz: 120,
    wireless: false, busy: false, enhanced: true, touchReady: true, mode: 'direct',
    device: '示例平板', physical: '2560 × 1600', paired: false, wifiStep: 'idle', ...patch,
  })
}

test('only active wireless verification names the component, keeping wired video available', () => {
  const transition = snapshot({wifiStep:'authorizing'})
  equal(wirelessVerification(transition)?.detail.includes('MorkSidePad Wi-Fi'), true)
  equal(wirelessVerification(transition)?.detail.includes('USB'), true)
  equal(wirelessVerification({...transition, phase:'offline'})?.detail.includes('USB'), false)
  for (const patch of [{wifiStep:'idle' as const}, {airSummary:'AirPlay'}, {waitingForUnlock:true},
      {phase:'stopping' as const}, {awaitingUSB:true}]) {
    equal(wirelessVerification({...transition,...patch}), null)
  }
})

test('only known pages are navigable', () => {
  equal(isPage('overview'), true)
  equal(isPage('gestures'), true)
  for (const value of ['__proto__', 'constructor', 'quit', null, false, ['touch']]) {
    equal(isPage(value), false)
  }
})

test('a malformed native response never becomes a connected device', () => {
  for (const raw of [null, 'ready', true, {}, { phase: 'ready' },
    { ...snapshot(), choices: '120' }, { ...snapshot(), mode: 'system' },
    { ...snapshot(), wireless: 'yes' }, { ...snapshot(), phase: 'invalid' }]) {
    throws(() => readSnapshot(raw))
  }
})

test('connection state separates display mode, transport and permission', () => {
  const wired = snapshot()
  equal(statusLabel(wired), 'USB 已连接')
  equal(dimensions(wired), '2560 × 1600  ·  120 Hz')
  equal(statusLabel(snapshot({ wireless: true, wifiStep: 'live' })), 'Wi-Fi 已连接')
  equal(statusLabel(snapshot({ wifiStep: 'retrying' })), '正在重连')
  equal(statusLabel(snapshot({ waitingForUnlock: true })), '等待平板解锁')
  equal(touchLabel(snapshot({ touchReady: false })), '需授权')
  equal(touchLabel(snapshot({ mode: 'off', touchReady: false })), '关闭触控')
  equal(touchLabel(snapshot({ systemInput: true, touchReady: false })), '系统直触')
})

test('offline and AirPlay states cannot control an old USB display', () => {
  const offline = snapshot({ phase: 'offline' })
  equal(deviceName(offline), 'Android 平板')
  equal(ready(offline), false)
  equal(canSwitch(offline), false)
  const cast = snapshot({ airSummary: 'AirPlay' })
  equal(air(cast), true)
  equal(statusLabel(cast), 'AirPlay 投屏中')
  equal(ready(cast), false)
  equal(editable(cast), false)
  equal(canSwitch(cast), false)
})

test('modes respect actual device support, with no implicit 144 Hz choice', () => {
  deepEqual(availableRates(snapshot({ rates: [120, 0, 60, 60, -1, 90, Number.NaN] })), [60, 90, 120])
  deepEqual(availableRates(snapshot({ rates: [] })), [])
  equal(editable(snapshot({ mirrored: true })), false)
  equal(editable(snapshot({ busy: true })), false)
  equal(editable(snapshot()), true)
  equal(canSwitch(snapshot({ enhanced: false })), false)
  equal(canSwitch(snapshot({ wireless: true, enhanced: false })), true)
})

test('in-flight pairing and handoff prevent conflicting actions', () => {
  for (const pairStep of ['searching', 'connecting', 'compare', 'waiting'] as const) {
    const s = snapshot({ pairStep })
    equal(pairing(s), true)
    equal(canSwitch(s), false)
  }
  for (const pairStep of ['idle', 'done', 'failed'] as const) equal(pairing(snapshot({ pairStep })), false)
  for (const wifiStep of ['retrying', 'pairing', 'authorizing', 'starting', 'returning'] as const) {
    equal(busy(snapshot({ wifiStep })), true)
  }
})

test('manual pairing permits decimal private IPs and nonreserved ports only', () => {
  for (const address of ['10.0.0.1:1025', ' 172.16.1.10:2345 ', '172.31.255.254:65535', '192.168.1.2:65000']) {
    equal(validAddress(address), true, address)
  }
  for (const address of [
    '10.0.0.1', '10.0.0.1:0', '10.0.0.1:1024', '10.0.0.1:65536', '10.0.0.1:01234',
    '10.256.1.2:12345', '192.168.00.01:54321', '127.0.0.1:54321', 'localhost:54321',
    '172.15.9.1:54321', '172.32.9.1:54321', '192.167.1.1:54321', '192.169.1.1:54321',
    '0.0.0.0:12345', '127.1:2345', 'http://10.0.0.1:54321', '10.0.0.1:9876/path', '::1',
  ]) equal(validAddress(address), false, address)
})

test('only the public abbreviated host label is displayed for an existing pairing', () => {
  equal(shortComputerName(snapshot({ wifiComputerID: 'a1b2c3d4e5f6' })), '')
  equal(shortComputerName(snapshot({ paired: true, wifiComputerID: 'a1b2c3d4e5f6' })), 'Mac · A1B2C3')
  equal(shortComputerName(snapshot({ paired: true, wifiComputerID: 'invalid' })), '')
})

test('zero samples remain distinct from unavailable measurements', () => {
  equal(metric(0, 'fps'), '0.0 fps')
  equal(metric(0, '帧', 0), '0 帧')
  equal(metric(119.94, 'fps'), '119.9 fps')
  for (const value of [undefined, -1, Number.NaN, Infinity]) equal(metric(value, 'fps'), '等待采样')
})

test('a disconnected, mirrored or AirPlay session never displays previous USB mode data', () => {
  for (const s of [snapshot({phase: 'offline'}), snapshot({phase: 'connecting'}), snapshot({airSummary: 'AirPlay'})]) {
    equal(dimensions(s), '')
    equal(outputPixels(s), '')
    deepEqual(availableRates(s), [])
  }
  const mirror = snapshot({mirrored: true, wireless: true, points: '1440 × 900'})
  equal(dimensions(mirror), '1440 × 900 点')
  equal(outputPixels(mirror), '')
  deepEqual(availableRates(mirror), [])
  equal(deviceName(snapshot({airSummary: 'AirPlay'})), 'AirPlay 显示器')
  deepEqual(availableRates(snapshot({rates: [20, 30, 60, 90, 120, 144, 165]})), [30, 60, 90, 120, 144])
})

test('contact and non-contact frame rates apply the receiver threshold independently', () => {
  const s = snapshot({sampleMs: 2000, touchMs: 249, touchFps: 90, coastFps: 123})
  equal(windowRate(s, true), '接触不足 250 毫秒')
  equal(windowRate(s, false), '123.0 fps')
  equal(windowRate({...s, touchMs: 250}, true), '90.0 fps')
  equal(windowRate({...s, touchMs: 1750}, false), '123.0 fps')
  equal(windowRate({...s, touchMs: 1751}, false), '离屏不足 250 毫秒')
  equal(windowRate({...s, touchMs: 2001}, false), '等待采样')
  equal(windowRate(snapshot(), true), '等待采样')
})

test('Wi-Fi hints honor disabled and mouse modes, and cannot claim a USB touch session', () => {
  equal(wirelessTouch(snapshot({mode: 'off'})), '触控将保持关闭')
  equal(wirelessTouch(snapshot({mode: 'mouse'})), '将使用鼠标拖动')
  equal(touchLabel(snapshot({wireless: true, systemInput: true})), '兼容触控')
  equal(mirrorHint(snapshot({mode: 'off'})).includes('请先打开'), true)
})

test('USB waiting and return remain cancellable while preventing additional commands', () => {
  const pending = snapshot({phase: 'connecting', awaitingUSB: true, busy: true})
  equal(statusLabel(pending), '等待平板确认')
  equal(usbTransition(pending)?.cancel, '取消连接')
  equal(canSwitch(pending), false)
  equal(editable(pending), false)
  const returning = snapshot({wifiStep: 'returning', wireless: true, busy: true})
  equal(statusLabel(returning), '正在切回 USB')
  equal(usbTransition(returning)?.cancel, '取消并断开')
  equal(usbTransition({...returning, awaitingUSB: true})?.cancel, '取消并断开')
  equal(usbTransition({...pending, phase: 'stopping'}), null)
  equal(usbTransition({...pending, airSummary:'AirPlay'}), null)
  equal(usbTransition(snapshot()), null)
})
