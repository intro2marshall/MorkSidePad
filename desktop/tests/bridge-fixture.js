// Isolated test bridge injected by tests/webview.swift into a nonpersistent WKWebView.
// No development state or test hooks are imported by the packaged frontend.
(() => {
  // The native test panel stays offscreen. Represent a visible user-facing view.
  Object.defineProperty(document, 'hidden', { get: () => Boolean(window.fixture?.hidden) })
  const initial = {
    phase: 'ready', device: 'Android 平板', host: 'MacBook Air', busy: false, mirrored: false,
    wireless: false, enhanced: true, paced: true, touchReady: true, systemInput: false,
    nextInput: true, nextRecording: true, points: '1280 × 800', backing: '2560 × 1600',
    choices: [-1, -2, 100, 150, 200], rates: [60, 120], hz: 120,
    physical: '2560 × 1600', systemTouchSupported: true,
    edge: '左', scale: -1, brightness: 80, warmth: 0, fastWifi: true,
    wifiStep: 'idle', paired: true, waitingForUnlock: false, awaitingUSB: false, wifiComputerID: 'ABCDEF123456',
    fps: 115.2, presentedFps: 113.9, mbps: 37.8, drops: 1, sampleMs: 2010,
    touchMs: 1130, touchFps: 110.1, coastFps: 118.7, presentedDrops: 3, wakeStatus: 'notRegistered',
    mode: 'direct', delay: 560, scrollPercent: 100, momentum: true, holdHint: true,
    windowButtons: true, restorePointer: true, touchKeyboard: true, keyboardSource: 'mac',
    keyboardLayout: 'split', precision: true, feedback: true, fastScroll: true, pacing: 0,
    trialPhase: 'idle', trialNote: '首次验证请在两端完成蓝牙配对，按平板提示触摸目标。',
    canEnable: false, remembered: false, remembering: false, restoring: false,
    tunedReceiver: true, canScroll: false, upgrade: false, gesturesEnabled: true,
    style: 'Mac', up: 3, down: 3, spaces: 3, macPinch: true, macSpread: true,
    macSwitcher: true, macEditing: false, padEditing: true, padSwitch: true,
    padHome: true, padSwitcher: true, leaseState: '未调整系统手势', leaseEnabled: false,
    leaseSupported: true, gestureMask: 63, flickSide: '左', flickArmed: true,
    flickGranted: true, flickTesting: false, flickBusy: false, flickManual: true,
    flickConflict: false, flickRoute: true, flickEnabled: true, flickScope: 0,
    playing: false, soundStatus: '声音留在 Mac', soundEnabled: true, pairStep: 'idle',
  }
  const fixture = {
    state: { ...initial }, actions: [], errors: [], snapshots: 0,
    patch(fields) { Object.assign(this.state, fields); window.dispatchEvent(new Event('focus')) },
    reset() { this.state = { ...initial }; this.patch({}) },
    click(label) {
      const button = [...document.querySelectorAll('button:not([disabled])')].find(b =>
        (b.textContent === label || b.getAttribute('aria-label') === label) && b.getClientRects().length)
      if (!button) throw new Error('No enabled control: ' + label)
      button.click()
    },
    page(name) {
      const button = [...document.querySelectorAll('nav button')].find(b => b.textContent === name)
      if (!button) throw new Error('Missing page ' + name)
      button.click()
    },
    showHeading(name) {
      const heading = [...document.querySelectorAll('.section-heading h2')].find(el => el.textContent === name)
      if (!heading) throw new Error('Missing heading ' + name)
      heading.parentElement.scrollIntoView({block:'start'})
    },
    overflow() {
      return [...document.querySelectorAll('main, .panel, .row, .sidebar, .quick-main, button, .segments, .hero-content, .quick-row')]
        .filter(el => el.clientWidth && el.scrollWidth > el.clientWidth + 2)
        .map(el => el.className + ' +' + (el.scrollWidth - el.clientWidth))
    },
  }
  if (location.search.includes('quick')) Object.assign(fixture.state, {
    device: 'Xiaomi Pad 6 Pro', physical: '2880 × 1800', hz: 144, systemInput: true,
  })
  window.fixture = fixture
  window.addEventListener('unhandledrejection', e => fixture.errors.push(String(e.reason)))
  window.addEventListener('error', e => fixture.errors.push(e.message))
  window.__TAURI_INTERNALS__ = {
    transformCallback(callback) { fixture.callback = callback; return 11 },
    async invoke(cmd, args = {}) {
      if (cmd === 'plugin:event|listen') return 123
      if (cmd === 'snapshot') {
        fixture.snapshots++
        if (fixture.unavailable) throw new Error('fixture offline')
        return structuredClone(fixture.state)
      }
      if (cmd !== 'perform') throw new Error('Unexpected API: ' + cmd)
      const {action, value} = args
      fixture.actions.push([action, value])
      const state = fixture.state
      if (action === 'pairStart') Object.assign(state, {pairStep: 'searching', pairDevices: [{id: 'local', name: 'MorkSidePad · 测试设备'}]})
      else if (action === 'pairSelect') Object.assign(state, {pairStep: 'compare', pairName: '测试设备', pairCode: 'FEED BEEF ACED CAFE'})
      else if (action === 'pairConfirm') {
        if (value !== state.pairCode) throw new Error('校验码有变，请重新核对。')
        state.pairStep = 'waiting'
      } else if (action === 'pairCancel') state.pairStep = 'idle'
      else if (action === 'cancelWifi') Object.assign(state, {wifiStep: 'idle', busy: false})
      else if (action === 'forgetWifi') state.paired = false
      else if (action === 'flickTest') state.flickTesting = !state.flickTesting
      else if (action === 'flickEnd') state.flickTesting = false
      else if (action === 'trialStart') Object.assign(state, {trialPhase:'testing', trialNote:'请按平板提示验证。'})
      else if (action === 'trialEnable') Object.assign(state, {trialPhase:'live', systemInput:true})
      else if (action === 'trialStop') Object.assign(state, {trialPhase:'idle', systemInput:false})
      else if (action === 'dismiss') state.message = ''
      else if (action === 'wifi') Object.assign(state, {wireless:true, wifiStep:'live', phase:'ready'})
      else if (action === 'stop') Object.assign(state, {wireless:false, wifiStep:'idle', phase:'offline', awaitingUSB:false, busy:false})
      else if (action in state && typeof state[action] !== 'object') {
        state[action] = typeof state[action] === 'boolean' ? value === 'true'
          : typeof state[action] === 'number' ? Number(value) : value
      }
      return structuredClone(state)
    },
  }
})()
