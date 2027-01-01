import { useEffect, useState, type ReactNode } from 'react'
import {
  Activity, Airplay, Cable, ChevronDown, ChevronRight, ChevronUp, DoorOpen, Grid2X2, Monitor, PanelTopOpen,
  Pointer, Sun, Thermometer, Type, Wifi, type LucideIcon,
} from 'lucide-react'
import {
  air, busy, canSwitch, deviceName, dimensions, editable, metric, positions, ready, statusLabel,
  mirrorHint, tempLabel, touchLabel, transport, usbTransition, wirelessTouch, wirelessVerification,
} from './contract'
import { MoreMenu, ScalePicker, Slider, Toggle, Warning } from './controls'
import { Tablet } from './devices'
import { useSession } from './session'

const expansionKey = 'morksidepad.quick.expanded'
function initialExpansion() {
  try { return localStorage.getItem(expansionKey) === 'true' }
  catch { return false }
}

function QuickRow({icon: Icon, title, detail, onClick, disabled, arrow = true}: {
  icon: LucideIcon, title: string, detail?: ReactNode, onClick: () => void, disabled?: boolean, arrow?: boolean
}) {
  return <button className="quick-row" onClick={onClick} disabled={disabled}>
    <Icon size={19} aria-hidden="true"/><strong>{title}</strong>
    <span>{detail}</span>{arrow && <ChevronRight size={15} aria-hidden="true"/>}
  </button>
}

export function QuickPanel() {
  const {s, run, pending, go, error, dismiss} = useSession()
  const [expanded, setExpanded] = useState(initialExpansion)
  const live = ready(s)
  const casting = air(s)
  const usb = usbTransition(s)
  const verifying = wirelessVerification(s)
  const changing = pending || busy(s)
  const disabled = pending || !editable(s)
  const info = live && !changing ? [transport(s), dimensions(s)].filter(Boolean).join('  ·  ') : statusLabel(s)
  useEffect(() => {
    run('quickHeight', expanded ? 514 : 336)
    try { localStorage.setItem(expansionKey, String(expanded)) } catch { /* Window state remains usable without storage. */ }
  }, [expanded, run])
  useEffect(() => {
    function key(e: KeyboardEvent) { if (e.key === 'Escape') run('hideQuick') }
    window.addEventListener('keydown', key)
    return () => window.removeEventListener('keydown', key)
  }, [run])

  function toggle() {
    if (live) run('stop')
    else if (s.paired) run('connect')
    else go('connection')
  }
  return <section className={'quick-panel' + (expanded ? ' expanded' : '')} aria-label="MorkSidePad 常用操作">
    <div className="quick-device">
      <button className="quick-device-name" onClick={() => go('overview')}>
        <span className="mini"><Tablet/><i className={'dot ' + (changing ? 'working' : live || casting ? 'connected' : '')}/></span>
        <span><strong title={deviceName(s)}>{deviceName(s)}</strong><small title={info}>{info}</small></span>
      </button>
      {casting ? <Airplay size={21}/> : <Toggle label="连接副屏" value={live} disabled={changing} onChange={toggle}/>}
    </div>
    <div className="quick-main">
      {error || s.message ? <div className="quick-warning"><Warning dismiss={error ? dismiss : () => run('dismiss')}>
        {error || s.message}
      </Warning></div> : null}
      {usb ? <div className="quick-offline">
        <p>{usb.detail}</p>
        <QuickRow icon={Cable} title={usb.cancel} disabled={pending} onClick={() => run('stop')} arrow={false}/>
        <QuickRow icon={Activity} title="连接与权限" onClick={() => go('connection')}/>
      </div> : verifying ? <div className="quick-offline">
        <p role="status">{verifying.detail}</p>
        <QuickRow icon={Wifi} title="取消连接" disabled={pending} onClick={() => run('cancelWifi')} arrow={false}/>
        <QuickRow icon={Activity} title="连接与权限" onClick={() => go('connection')}/>
      </div> : live && !s.mirrored ? <>
        <div className="quick-basic">
          <div className="quick-row"><Sun size={19}/><strong>亮度</strong>
            <Slider field="brightness" label="亮度" min={10} max={100} disabled={disabled}/></div>
          <div className="quick-row"><Type size={19}/><strong>界面大小</strong><ScalePicker/></div>
        </div>
        <div className="quick-shortcuts">
          <QuickRow icon={Pointer} title="触控方式" detail={touchLabel(s)} onClick={() => go('touch')}/>
          {canSwitch(s)
            ? <QuickRow icon={s.wireless ? Cable : Wifi} title={s.wireless ? '切回 USB' : s.paired ? '切换到无线' : '配对并切换'}
                detail={s.wireless ? '请接好当前平板' : wirelessTouch(s)} disabled={pending}
                onClick={() => run(s.wireless ? 'returnUSB' : 'wifi')}/>
            : <QuickRow icon={Wifi} title="连接与权限" detail={statusLabel(s)} onClick={() => go('connection')}/>}
        </div>
      </> : <div className="quick-offline">
        <p>{casting ? s.airLabel : live ? '正在复制主屏。' + mirrorHint(s)
          : s.waitingForUnlock ? '等待平板解锁后恢复连接。' : s.paired ? '请在同一局域网的平板上选择这台 Mac。'
          : '在平板打开 MorkSidePad，选择无线配对或连接 USB 数据线。'}</p>
        {casting || live ? <>
          <QuickRow icon={Monitor} title="显示器设置" onClick={() => run('displaySettings')}/>
          <QuickRow icon={Pointer} title="触控方式" onClick={() => go('touch')}/>
        </> : <>
          <QuickRow icon={Wifi} title={s.paired ? '无线连接' : '无线配对'} onClick={() => s.paired ? run('wifi') : go('connection')} disabled={changing}/>
          <QuickRow icon={Cable} title="使用 USB" onClick={() => run('usb')} disabled={changing}/>
        </>}
        <QuickRow icon={Activity} title="连接与权限" onClick={() => go('connection')}/>
      </div>}
      {expanded && <div className="quick-extra">
        {live && !s.mirrored && !usb ? <>
          <div className="quick-row"><Thermometer size={19}/><strong>色温</strong>
            <Slider field="warmth" label="色温" min={-100} max={100} disabled={disabled} format={tempLabel}/></div>
          <label className="quick-row quick-position">
            <PanelTopOpen size={19}/><strong>副屏位置</strong>
            <select aria-label="副屏位置" value={s.edge} disabled={disabled} onChange={e => run('edge', e.currentTarget.value)}>
              {Object.entries(positions).map(([k, label]) => <option key={k} value={k}>{'主屏' + label}</option>)}
            </select>
            <ChevronDown size={15}/>
          </label>
          {!s.wireless
            ? <QuickRow icon={DoorOpen} title="在平板上重新打开副屏" disabled={disabled} onClick={() => run('receiver')} arrow={false}/>
            : <QuickRow icon={Wifi} title="无线画面" detail={s.fastWifi ? '高刷' : '标准'} onClick={() => go('connection')}/>}
          <QuickRow icon={Activity} title="连接详情" detail={s.fps != null ? 'Mac 发送 ' + metric(s.fps, 'fps') : '帧率与码率'}
            onClick={() => go('connection')}/>
        </> : <>
          <QuickRow icon={Monitor} title="显示" onClick={() => go('display')}/>
          <QuickRow icon={Pointer} title="平板手势" onClick={() => go('gestures')}/>
          <QuickRow icon={PanelTopOpen} title="四指移窗" onClick={() => go('flick')}/>
          <QuickRow icon={Activity} title="声音" onClick={() => go('audio')}/>
        </>}
      </div>}
    </div>
    <footer className="quick-footer">
      <button className="quick-overview" onClick={() => go('overview')}><Grid2X2 size={18}/>设备总览</button>
      <button className="text-btn" aria-expanded={expanded} onClick={() => setExpanded(v => !v)}>
        {expanded ? '收起' : '更多控制'}{expanded ? <ChevronUp size={15}/> : <ChevronDown size={15}/>}
      </button>
      <MoreMenu quick/>
    </footer>
  </section>
}
