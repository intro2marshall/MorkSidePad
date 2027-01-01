import { useEffect, useRef, useState, type ComponentType } from 'react'
import { createRoot } from 'react-dom/client'
import {
  ArrowLeftRight, Cable, Grid2X2, Hand, Monitor, PanelLeft, Pointer, RectangleHorizontal, Volume2, type LucideIcon,
} from 'lucide-react'
import { air, busy, deviceName, pageKeys, pages, ready, statusLabel, type Page } from './contract'
import { SessionProvider, quick, useSession } from './session'
import { Mark } from './devices'
import { MoreMenu, Warning } from './controls'
import { Display, Overview } from './overview'
import { Gestures, Touch } from './touch'
import { Audio, Flick } from './extras'
import { Connection } from './connection'
import { QuickPanel } from './quick'
import './styles.css'
import './quick.css'

const sections: Record<Page, [LucideIcon, ComponentType]> = {
  overview: [Grid2X2, Overview], display: [Monitor, Display], touch: [Pointer, Touch],
  gestures: [Hand, Gestures], flick: [ArrowLeftRight, Flick], audio: [Volume2, Audio],
  connection: [Cable, Connection],
}

function Sidebar({folded, toggle}: {folded: boolean, toggle: () => void}) {
  const {s, page, go} = useSession()
  return <aside className="sidebar" data-tauri-drag-region>
    <div className="window-head" data-tauri-drag-region>
      <button className="icon-btn" onClick={toggle} aria-label={folded ? '展开侧栏' : '收起侧栏'}
        aria-expanded={!folded} title={folded ? '展开侧栏' : '收起侧栏'}><PanelLeft size={18}/></button>
    </div>
    <div className="brand" data-tauri-drag-region><Mark/><span>MorkSidePad</span></div>
    <nav aria-label="设置">
      {pageKeys.map((id, i) => {
        const [Icon] = sections[id]
        return <button key={id} aria-label={pages[id]} aria-current={page === id ? 'page' : undefined}
          title={pages[id] + '  ⌘' + (i+1)} onClick={() => go(id)}>
          <Icon size={20} aria-hidden="true"/><span>{pages[id]}</span>
        </button>
      })}
    </nav>
    <footer className="side-foot">
      <button onClick={() => go('connection')} title={deviceName(s)} aria-label={'管理连接 · ' + deviceName(s)}>
        <RectangleHorizontal size={21}/><span>{deviceName(s)}</span>
      </button>
      <MoreMenu/>
    </footer>
  </aside>
}

function Desktop() {
  const {s, page, go, run, error, dismiss} = useSession()
  const [folded, setFolded] = useState(false)
  const scroll = useRef<HTMLElement>(null)
  const Content = sections[page][1]
  useEffect(() => { if (scroll.current) scroll.current.scrollTop = 0 }, [page])
  useEffect(() => {
    function onKey(event: KeyboardEvent) {
      if (!event.metaKey || event.ctrlKey || event.altKey || document.querySelector('dialog[open]')) return
      const target = pageKeys[Number(event.key) - 1]
      if (target) { event.preventDefault(); go(target) }
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [go])

  return <div className={'shell' + (folded ? ' folded' : '')}>
    <Sidebar folded={folded} toggle={() => setFolded(v => !v)}/>
    <div className="content">
      <header data-tauri-drag-region>
        <h1 data-tauri-drag-region>{pages[page]}</h1>
        <button className="status" onClick={() => go('connection')} title="查看连接详情">
          <i className={'dot ' + (busy(s) || s.waitingForUnlock ? 'working' : ready(s) || air(s) ? 'connected' : '')}/>
          <span aria-live="polite">{statusLabel(s)}</span>
        </button>
      </header>
      <main ref={scroll} tabIndex={-1} aria-label={pages[page]}>
        <div className="page">
          {(error || s.message) && <div className="alerts">
            {error && <Warning dismiss={dismiss}>{error}</Warning>}
            {s.message && <Warning dismiss={() => run('dismiss')}>{s.message}</Warning>}
          </div>}
          {air(s) && ['gestures', 'audio', 'flick'].includes(page) &&
            <p className="hint air-note">以下偏好在使用 MorkSidePad 的 USB 或局域网无线连接时生效。</p>}
          <Content/>
        </div>
      </main>
    </div>
  </div>
}

document.documentElement.classList.toggle('quick-view', quick)
createRoot(document.getElementById('root')!).render(
  <SessionProvider>{quick ? <QuickPanel/> : <Desktop/>}</SessionProvider>,
)
