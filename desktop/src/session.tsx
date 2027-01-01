import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from 'react'
import { invoke } from '@tauri-apps/api/core'
import { listen } from '@tauri-apps/api/event'
import { AlertCircle, RefreshCcw } from 'lucide-react'
import { busy, isPage, readSnapshot, type Action, type Page, type Snapshot, type Value } from './contract'

export const quick = new URLSearchParams(location.search).get('panel') === 'quick'
type Request = { action: Action, value: string }
type Session = {
  s: Snapshot
  run: (action: Action, value?: Value) => void
  pending: boolean
  page: Page
  go: (target: Page) => void
  error: string
  dismiss: () => void
}
const context = createContext<Session | null>(null)
export function useSession() {
  const session = useContext(context)
  if (!session) throw new Error('找不到当前连接。')
  return session
}

const shell = new Set<Action>(['navigate', 'showQuick', 'quickHeight', 'hideQuick', 'quit'])
const sliders = new Set<Action>(['brightness', 'warmth', 'scrollPercent'])
const changeConnection = new Set<Action>([
  'connect', 'usb', 'wifi', 'returnUSB', 'stop', 'pairStart', 'pairSelect',
  'pairConfirm', 'pairCancel', 'forgetWifi', 'cancelWifi', 'cancelUnlock', 'hz',
])

function messageFor(error: unknown) {
  const message = error instanceof Error ? error.message : String(error)
  return /[\u4e00-\u9fff]/.test(message) && message.length <= 240 ? message
    : '无法完成操作，请检查 MorkSidePad 的连接状态。'
}

export function SessionProvider({children}: {children: ReactNode}) {
  const [s, setSnapshot] = useState<Snapshot>()
  const [error, setError] = useState('')
  const [offline, setOffline] = useState(false)
  const [page, setPage] = useState<Page>('overview')
  const [pending, setPending] = useState(false)
  const revision = useRef(0)
  const polling = useRef(false)
  const mutating = useRef(false)
  const connectionPending = useRef(false)
  const queue = useRef<Request[]>([])

  const refresh = useCallback(async () => {
    if (polling.current || mutating.current) return
    const ticket = revision.current
    polling.current = true
    try {
      const next = readSnapshot(await invoke<unknown>('snapshot'))
      if (ticket === revision.current) {
        setSnapshot(next)
        setOffline(false)
      }
    } catch {
      if (ticket === revision.current) setOffline(true)
    } finally {
      polling.current = false
    }
  }, [])

  const flush = useCallback(async () => {
    if (mutating.current) return
    mutating.current = true
    revision.current++
    try {
      while (queue.current.length) {
        const request = queue.current.shift()!
        try {
          const next = await invoke<unknown>('perform', request)
          if (!shell.has(request.action)) {
            setSnapshot(readSnapshot(next))
            setOffline(false)
          }
        } catch (err) {
          setError(messageFor(err))
        } finally {
          if (changeConnection.has(request.action)) {
            connectionPending.current = false
            setPending(false)
          }
        }
      }
    } finally {
      mutating.current = false
    }
  }, [])

  const run = useCallback((action: Action, value: Value = '') => {
    if (changeConnection.has(action)) {
      if (connectionPending.current) return
      setPending(true)
      connectionPending.current = true
    }
    const request = {action, value: String(value)}
    // Collapse pending slider positions, but never reorder transport or approval requests.
    const tail = queue.current.at(-1)
    if (tail?.action === action && sliders.has(action)) tail.value = request.value
    else queue.current.push(request)
    void flush()
  }, [flush])

  const go = useCallback((target: Page) => {
    if (quick) run('navigate', target)
    else setPage(target)
  }, [run])

  const cadence = s && (busy(s) || (s.trialPhase !== 'idle' && s.trialPhase !== 'live')
    || s.flickTesting || s.wakeBusy) ? 450 : s?.phase === 'ready' ? 1200 : 1800
  useEffect(() => {
    let timer = 0
    function switchPolling() {
      clearInterval(timer)
      if (document.hidden) return
      void refresh()
      timer = window.setInterval(refresh, cadence)
    }
    switchPolling()
    document.addEventListener('visibilitychange', switchPolling)
    window.addEventListener('focus', switchPolling)
    return () => {
      clearInterval(timer)
      document.removeEventListener('visibilitychange', switchPolling)
      window.removeEventListener('focus', switchPolling)
    }
  }, [cadence, refresh])

  useEffect(() => {
    if (quick) return
    const stop = listen<unknown>('navigate', e => {
      if (isPage(e.payload)) setPage(e.payload)
      void refresh()
    })
    stop.catch(() => setError('菜单栏暂时无法切换页面，请从侧栏打开设置。'))
    return () => { void stop.then(unlisten => unlisten()).catch(() => {}) }
  }, [refresh])

  if (offline || !s) return (
    <section className="startup" role="status" data-tauri-drag-region>
      {offline ? <>
        <AlertCircle size={28} />
        <strong>暂时无法读取设备状态</strong>
        <p>请检查 MorkSidePad 是否正常运行。</p>
        <button className="btn primary" onClick={() => void refresh()}><RefreshCcw size={15}/>重新连接</button>
      </> : <><span className="spinner"/><strong>正在读取设备状态…</strong></>}
    </section>
  )
  return <context.Provider value={{s, run, pending, page, go, error, dismiss: () => setError('')}}>
    {children}
  </context.Provider>
}
