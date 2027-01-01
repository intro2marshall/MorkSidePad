export const pages = {
  overview: '设备总览', display: '显示', touch: '触控', gestures: '平板手势',
  flick: '四指移窗', audio: '声音', connection: '连接',
} as const
export type Page = keyof typeof pages
export const pageKeys = Object.keys(pages) as Page[]
export const isPage = (value: unknown): value is Page =>
  typeof value === 'string' && Object.hasOwn(pages, value)

export const positions = { 左: '左侧', 右: '右侧', 上: '上方', 下: '下方' } as const
export const scaleLabels = {
  [-1]: '与主屏一致', [-2]: '触控优先', 100: '100%', 150: '150%', 200: '200%',
} as const
export const touchLabels = { direct: '兼容触控', mouse: '鼠标拖动', off: '关闭触控' } as const
export const fingers = [0, 3, 4] as const
export type Finger = typeof fingers[number]
export type Scale = keyof typeof scaleLabels

export type Settings = {
  edge: keyof typeof positions
  scale: Scale
  hz: number
  brightness: number
  warmth: number
  fastWifi: boolean
  mode: keyof typeof touchLabels
  delay: 420 | 560 | 760
  scrollPercent: number
  momentum: boolean
  holdHint: boolean
  windowButtons: boolean
  restorePointer: boolean
  touchKeyboard: boolean
  keyboardSource: 'mac' | 'tablet'
  keyboardLayout: 'split' | 'full' | 'nine'
  precision: boolean
  feedback: boolean
  fastScroll: boolean
  pacing: 0 | 1 | 2
  gesturesEnabled: boolean
  style: 'Mac' | 'iPad'
  up: Finger
  down: Finger
  spaces: Finger
  macPinch: boolean
  macSpread: boolean
  macSwitcher: boolean
  macEditing: boolean
  padEditing: boolean
  padSwitch: boolean
  padHome: boolean
  padSwitcher: boolean
  leaseEnabled: boolean
  flickEnabled: boolean
  flickScope: 0 | 1
  soundEnabled: boolean
}

export type Snapshot = Settings & {
  phase: 'offline' | 'connecting' | 'ready' | 'stopping'
  device?: string
  host?: string
  busy: boolean
  mirrored: boolean
  wireless: boolean
  enhanced: boolean
  paced: boolean
  touchReady: boolean
  systemInput: boolean
  systemTouchSupported?: boolean
  nextInput: boolean
  nextRecording: boolean
  message?: string
  physical: string
  points: string
  backing: string
  choices: number[]
  rates?: number[]
  fps?: number
  mbps?: number
  drops?: number
  presentedFps?: number
  touchFps?: number
  presentedDrops?: number
  touchMs?: number
  sampleMs?: number
  coastFps?: number
  wifiStep: 'idle' | 'pairing' | 'authorizing' | 'starting' | 'live' | 'retrying' | 'returning'
  awaitingUSB?: boolean
  paired: boolean
  waitingForUnlock: boolean
  wifiQuality?: string
  wifiComputerID?: string
  airSummary?: string
  airLabel?: string
  airDetail?: string
  airRetry?: boolean
  wakeStatus?: 'notFound' | 'notRegistered' | 'enabled' | 'requiresApproval'
  wakeBusy?: boolean
  wakeFailed?: boolean
  trialPhase: 'idle' | 'starting' | 'testing' | 'verified' | 'activating' | 'live'
  trialNote?: string
  canEnable: boolean
  canRemember?: boolean
  remembered: boolean
  remembering: boolean
  restoring: boolean
  tunedReceiver: boolean
  canScroll: boolean
  upgrade: boolean
  leaseState?: string
  leaseSupported: boolean
  gestureMask: number
  flickSide?: '左' | '右' | ''
  flickArmed: boolean
  flickGranted: boolean
  flickTesting: boolean
  flickBusy: boolean
  flickManual: boolean
  flickConflict: boolean
  flickRoute: boolean
  flickFeedback?: string
  flickError?: string
  playing: boolean
  soundStatus?: string
  soundIssue?: string
  pairStep?: 'idle' | 'searching' | 'connecting' | 'compare' | 'waiting' | 'done' | 'failed'
  pairCode?: string
  pairDetail?: string
  pairName?: string
  pairDevices?: { id: string, name: string }[]
}

export type Command =
  | 'connect' | 'usb' | 'stop' | 'receiver'
  | 'wifi' | 'returnUSB' | 'forgetWifi' | 'cancelWifi' | 'cancelUnlock'
  | 'dismiss' | 'resetTone' | 'compare'
  | 'displaySettings' | 'screenSettings' | 'touchSettings'
  | 'practice' | 'resetTouch' | 'testGestures'
  | 'trialInspect' | 'trialStart' | 'trialManual' | 'trialEnable' | 'trialStop'
  | 'trialRemember' | 'trialForget' | 'trialClosed'
  | 'flickSend' | 'flickRecall' | 'flickTest' | 'flickEnd' | 'trackpadSettings'
  | 'soundRetry' | 'airRetry' | 'wake' | 'wakeSettings'
  | 'pairStart' | 'pairSelect' | 'pairConfirm' | 'pairCancel'
  | 'navigate' | 'showQuick' | 'hideQuick' | 'quickHeight' | 'quit'
export type Action = Command | keyof Settings
export type Value = string | boolean | number

export function readSnapshot(input: unknown): Snapshot {
  if (!input || typeof input !== 'object'
    || !('phase' in input) || !['offline', 'connecting', 'ready', 'stopping'].includes(String(input.phase))
    || !('choices' in input) || !Array.isArray(input.choices)
    || !('wireless' in input) || typeof input.wireless !== 'boolean'
    || !('mode' in input) || typeof input.mode !== 'string' || !Object.hasOwn(touchLabels, input.mode)) {
    throw new Error('设备状态格式不兼容，请重新打开 MorkSidePad。')
  }
  return input as Snapshot
}

export const deviceName = (s: Snapshot) =>
  air(s) ? 'AirPlay 显示器' : (ready(s) && s.device?.trim()) || 'Android 平板'
export const hostName = (s: Snapshot) => s.host?.trim() || 'Mac'
export const air = (s: Snapshot) => Boolean(s.airSummary)
export const ready = (s: Snapshot) => s.phase === 'ready' && !air(s)
export const pairing = (s: Snapshot) => !!s.pairStep && !['idle', 'done', 'failed'].includes(s.pairStep)
export const transport = (s: Snapshot) => air(s) ? 'AirPlay' : s.wireless ? 'Wi-Fi' : 'USB'
export const busy = (s: Snapshot) => !!(s.busy || s.awaitingUSB || pairing(s) || ['connecting', 'stopping'].includes(s.phase)
  || (s.wifiStep && !['idle', 'live'].includes(s.wifiStep)))
export const editable = (s: Snapshot) => ready(s) && !busy(s) && !s.mirrored
export const positionLabel = (s: Snapshot) => positions[s.edge] ? '主屏' + positions[s.edge] : '等待排列'
export const scaleLabel = (s: Snapshot) => scaleLabels[s.scale] ?? '自定义'
export const nativeTouch = (s: Snapshot) => s.systemInput && !s.wireless && ready(s) && s.systemTouchSupported !== false
export const touchLabel = (s: Snapshot) => nativeTouch(s) ? '系统直触'
  : s.mode !== 'off' && ready(s) && !s.touchReady ? '需授权' : touchLabels[s.mode]
export const wirelessTouch = (s: Snapshot) => s.mode === 'off' ? '触控将保持关闭'
  : s.mode === 'mouse' ? '将使用鼠标拖动' : '将使用兼容触控'
export const padGestures = (s: Snapshot) => s.gesturesEnabled && s.mode !== 'off' && s.gestureMask !== 0
export const mirrorHint = (s: Snapshot) => padGestures(s)
  ? '在平板上五指上滑可切回扩展显示。'
  : '请先打开触控和平板手势，再用五指上滑切回扩展。'
export const modeLabel = (s: Snapshot) => s.mirrored ? '复制主屏' : '扩展显示器'
export const tempLabel = (value: number) =>
  value === 0 ? '标准' : (value > 0 ? '暖 ' : '冷 ') + Math.abs(value) + '%'
export const outputPixels = (s: Snapshot) =>
  ready(s) && !s.mirrored && s.physical && s.physical !== '—' ? s.physical : ''
export const desktopPoints = (s: Snapshot) =>
  ready(s) && s.points && s.points !== '—' ? s.points + ' 点' : ''
export const dimensions = (s: Snapshot) => !ready(s) ? '' : s.mirrored ? desktopPoints(s)
  : [outputPixels(s), s.hz > 0 ? s.hz + ' Hz' : ''].filter(Boolean).join('  ·  ')
export const shortComputerName = (s: Snapshot) =>
  s.paired && s.wifiComputerID && /^[\da-f]{12}$/i.test(s.wifiComputerID)
    ? 'Mac · ' + s.wifiComputerID.slice(0, 6).toUpperCase() : ''

export function usbTransition(s: Snapshot) {
  if (air(s) || s.phase === 'stopping') return null
  const returning = s.wifiStep === 'returning'
  if (!s.awaitingUSB && !returning) return null
  return {
    title: s.awaitingUSB ? '等待平板确认' : '正在切回 USB',
    detail: s.awaitingUSB ? '请核对数据线连接的电脑。确认是这台 Mac 后，在平板上同意切换到 USB。'
      : '请保留数据线，并解锁当前平板。取消会断开副屏。',
    cancel: returning ? '取消并断开' : '取消连接',
  }
}

export function wirelessVerification(s: Snapshot) {
  if (s.wifiStep !== 'authorizing' || air(s) || s.waitingForUnlock || s.phase === 'stopping' || usbTransition(s)) return null
  return {
    title: '正在验证无线连接',
    detail: '如有钥匙串提示，请核对请求方「MorkSidePad Wi-Fi」。' +
      (ready(s) && !s.wireless ? '请暂时保留 USB 数据线。' : '请保持两端解锁。'),
  }
}

export function statusLabel(s: Snapshot) {
  if (air(s)) return 'AirPlay 投屏中'
  if (s.phase === 'stopping') return '正在断开'
  const usb = usbTransition(s)
  if (usb) return usb.title
  if (s.waitingForUnlock) return '等待平板解锁'
  if (pairing(s)) return '正在配对'
  const phase = {
    offline: '未连接', connecting: '正在连接', ready: transport(s) + ' 已连接', stopping: '正在断开',
  }
  const wifi = {
    idle: '', pairing: '正在通过 USB 配对', authorizing: '正在验证无线连接',
    starting: '正在连接无线副屏', live: '', retrying: '正在重连', returning: '正在切回 USB',
  }
  return wifi[s.wifiStep] || phase[s.phase]
}

export function validAddress(input: string) {
  const parts = input.trim().match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3}):(\d{1,5})$/)
  if (!parts || parts.slice(1).some(v => v.length > 1 && v.startsWith('0'))) return false
  const nums = parts.slice(1, 5).map(Number)
  const port = Number(parts[5])
  return nums.every(v => v < 256) && port >= 1025 && port <= 65535
    && (nums[0] === 10 || (nums[0] === 172 && nums[1]! >= 16 && nums[1]! <= 31)
      || (nums[0] === 192 && nums[1] === 168))
}

export function availableRates(s: Snapshot) {
  if (!ready(s) || s.wireless || s.mirrored) return []
  const rates = new Set((s.rates ?? []).filter(rate => Number.isInteger(rate) && rate >= 30 && rate <= 144))
  return [...rates].sort((a, b) => a - b)
}

export function canSwitch(s: Snapshot) {
  return ready(s) && !busy(s) && (s.wireless || s.enhanced)
}

export function metric(value: number | undefined, unit: string, digits = 1) {
  return value == null || !Number.isFinite(value) || value < 0
    ? '等待采样' : value.toFixed(digits) + ' ' + unit
}

export function windowRate(s: Snapshot, contact: boolean) {
  if (s.sampleMs == null || s.touchMs == null || s.touchMs < 0 || s.touchMs > s.sampleMs) return '等待采样'
  const duration = contact ? s.touchMs : s.sampleMs - s.touchMs
  if (duration < 250) return contact ? '接触不足 250 毫秒' : '离屏不足 250 毫秒'
  return metric(contact ? s.touchFps : s.coastFps, 'fps')
}
