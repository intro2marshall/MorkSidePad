import {
  useEffect, useId, useRef, useState, type CSSProperties, type ReactNode, type KeyboardEvent,
} from 'react'
import {
  ChevronRight, ChevronsUpDown, CircleAlert, CircleEllipsis, Power, X, type LucideIcon,
} from 'lucide-react'
import { editable, scaleLabels, type Page, type Scale, type Settings, type Value } from './contract'
import { useSession } from './session'

export function Panel({children, className = ''}: {children: ReactNode, className?: string}) {
  return <section className={'panel ' + className}>{children}</section>
}

export function Heading({children, aside}: {children: ReactNode, aside?: ReactNode}) {
  return <div className="section-heading"><h2>{children}</h2>{aside && <span>{aside}</span>}</div>
}

type RowProps = {
  label: ReactNode
  detail?: ReactNode
  icon?: LucideIcon
  children?: ReactNode
  className?: string
}

export function Row({label, detail, icon: Icon, children, className = ''}: RowProps) {
  return <div className={'row ' + className}>
    {Icon && <Icon size={20} aria-hidden="true" className="row-icon"/>}
    <div className="row-label">
      <div>{label}</div>
      {detail && <p className="hint">{detail}</p>}
    </div>
    {children}
  </div>
}

export function LinkRow({label, icon: Icon, children, go}: RowProps & {go: Page}) {
  const {go: navigate} = useSession()
  return <button className="link-row" onClick={() => navigate(go)}>
    {Icon && <Icon size={21} aria-hidden="true" className="row-icon"/>}
    <span>{label}</span><span className="link-value">{children}</span>
    <ChevronRight size={17} aria-hidden="true"/>
  </button>
}

export function Toggle({label, value, onChange, disabled = false}: {
  label: string, value: boolean, onChange: (value: boolean) => void, disabled?: boolean
}) {
  return <button role="switch" aria-label={label} aria-checked={!!value} className="toggle"
    disabled={disabled} onClick={() => onChange(!value)}><span/></button>
}

type BoolField = {[K in keyof Settings]: Settings[K] extends boolean ? K : never}[keyof Settings]
export function Preference({label, field, detail, icon, disabled}: {
  label: string, field: BoolField, detail?: ReactNode, icon?: LucideIcon, disabled?: boolean
}) {
  const {s, run} = useSession()
  return <Row label={label} detail={detail} icon={icon}>
    <Toggle label={label} value={s[field]} disabled={disabled} onChange={value => run(field, value)}/>
  </Row>
}

type Choice<T extends Value> = readonly [T, string, boolean?]
type Options<T extends Value> = {
  label: string
  value: T
  options: readonly Choice<T>[]
  onChange: (next: T) => void
  disabled?: boolean
  className?: string
}

export function Segmented<T extends Value>({value, options, onChange, label, disabled, className = ''}: Options<T>) {
  const group = useId()
  const current = options.findIndex(([v, , off]) => value === v && !off)
  const first = options.findIndex(([, , off]) => !off)
  function arrows(event: KeyboardEvent<HTMLButtonElement>, index: number) {
    const key = event.key
    if (!['ArrowLeft', 'ArrowRight', 'ArrowDown', 'ArrowUp', 'Home', 'End'].includes(key)) return
    event.preventDefault()
    const step = ['ArrowLeft', 'ArrowUp', 'End'].includes(key) ? -1 : 1
    let i = key === 'Home' ? -1 : key === 'End' ? options.length : index
    for (let n = 0; n < options.length; n++) {
      i = (i + step + options.length) % options.length
      const option = options[i]
      if (option && !option[2]) {
        document.getElementById(group + i)?.focus()
        if (value !== option[0]) onChange(option[0])
        break
      }
    }
  }
  return <div className={'segments ' + className} role="radiogroup" aria-label={label}>
    {options.map(([v, text, off], i) => <button id={group + i} key={String(v)}
      role="radio" aria-checked={value === v} tabIndex={(current >= 0 ? current : first) === i ? 0 : -1}
      disabled={disabled || off} onClick={() => { if (value !== v) onChange(v) }}
      onKeyDown={event => arrows(event, i)}>{text}</button>)}
  </div>
}

export function Picker<T extends Value>({label, value, options, onChange, className = '', disabled}: Options<T>) {
  return <div className={'picker ' + className}>
    <select aria-label={label} value={String(value)} disabled={disabled}
      onChange={event => {
        const match = options.find(([v]) => String(v) === event.currentTarget.value)
        if (match && !match[2]) onChange(match[0])
      }}>
      {options.map(([v, text, off]) => <option key={String(v)} value={String(v)} disabled={off}>{text}</option>)}
    </select>
    <ChevronsUpDown size={16} aria-hidden="true"/>
  </div>
}

export function ScalePicker() {
  const {s, run, pending} = useSession()
  const values: Scale[] = [-1, -2, 100, 150, 200]
  const options: Choice<number>[] = values.map(n => [n, scaleLabels[n], !s.choices.includes(n)])
  if (!values.includes(s.scale)) options.unshift([s.scale, '自定义', true])
  return <Picker label="界面大小" value={s.scale} options={options} className="scale-picker"
    disabled={!editable(s) || !s.choices.length || pending} onChange={v => run('scale', v)}/>
}

export function Slider({label, field, min, max, step = 1, disabled = false, format = n => n + '%'}: {
  label: string, field: 'brightness' | 'warmth' | 'scrollPercent', min: number, max: number,
  step?: number, disabled?: boolean, format?: (value: number) => string
}) {
  const {s, run} = useSession()
  const [drag, setDrag] = useState<number>()
  const timer = useRef<number | undefined>(undefined)
  const latest = useRef<number | undefined>(undefined)
  const lastChanged = useRef(0)
  const active = useRef(false)
  function flush() {
    clearTimeout(timer.current)
    timer.current = undefined
    if (latest.current == null) return
    run(field, latest.current)
    lastChanged.current = performance.now()
    latest.current = undefined
  }
  function commit(next: number) {
    setDrag(next)
    latest.current = next
    if (active.current && performance.now() - lastChanged.current < 75) {
      timer.current ??= window.setTimeout(flush, 75)
    } else flush()
  }
  function finish() {
    active.current = false
    flush()
    setDrag(undefined)
  }
  useEffect(() => () => clearTimeout(timer.current), [])
  useEffect(() => {
    if (!active.current) setDrag(undefined)
  }, [s[field]])
  const value = drag ?? s[field]
  return <div className={'slider ' + field}>
    <input type="range" aria-label={label} min={min} max={max} step={step}
      style={{'--progress': (value - min) / (max - min) * 100 + '%'} as CSSProperties}
      disabled={disabled} value={value} onPointerDown={event => {
        active.current = true
        event.currentTarget.setPointerCapture(event.pointerId)
      }} onChange={e => commit(Number(e.currentTarget.value))}
      onPointerUp={finish} onPointerCancel={finish} onBlur={finish} onKeyUp={finish}
      aria-valuetext={format(value)}/>
    <output>{format(value)}</output>
  </div>
}

export function Warning({children, dismiss}: {children: ReactNode, dismiss?: () => void}) {
  return <div role="alert" className="warning">
    <CircleAlert size={18} aria-hidden="true"/>
    <span>{children}</span>
    {dismiss && <button className="icon-btn" onClick={dismiss} aria-label="关闭提示"><X size={16}/></button>}
  </div>
}

export function Confirm({title, message, accept, trigger, onAccept, disabled, destructive = false, primary = false}: {
  title: string, message: string, accept: string, trigger?: string, onAccept: () => void,
  disabled?: boolean, destructive?: boolean, primary?: boolean
}) {
  const ref = useRef<HTMLDialogElement>(null)
  const id = useId()
  return <>
    <button className={'btn ' + (primary ? 'primary' : '')}
      disabled={disabled} onClick={() => ref.current?.showModal()}>{trigger ?? accept}</button>
    <dialog className="confirmation" ref={ref} aria-labelledby={id} aria-describedby={id + 'detail'}>
      <h2 id={id}>{title}</h2><p id={id + 'detail'}>{message}</p>
      <div className="actions">
        <button className="btn" onClick={() => ref.current?.close()}>取消</button>
        <button className={'btn ' + (destructive ? 'destructive' : 'primary')} disabled={disabled}
          onClick={() => { ref.current?.close(); onAccept() }}>{accept}</button>
      </div>
    </dialog>
  </>
}

export function MoreMenu({quick = false}: {quick?: boolean}) {
  const {run, go} = useSession()
  const [open, setOpen] = useState(false)
  const box = useRef<HTMLDivElement>(null)
  const trigger = useRef<HTMLButtonElement>(null)
  const id = useId()
  useEffect(() => {
    if (!open) return
    box.current?.querySelector<HTMLButtonElement>('.menu-sheet button')?.focus()
    function outside(event: Event) {
      if (!box.current?.contains(event.target as Node)) setOpen(false)
    }
    function escape(event: globalThis.KeyboardEvent) {
      if (event.key === 'Escape') {
        event.stopImmediatePropagation()
        setOpen(false)
        trigger.current?.focus()
      }
    }
    document.addEventListener('pointerdown', outside)
    document.addEventListener('focusin', outside)
    document.addEventListener('keydown', escape, true)
    return () => {
      document.removeEventListener('pointerdown', outside)
      document.removeEventListener('focusin', outside)
      document.removeEventListener('keydown', escape, true)
    }
  }, [open])

  return <div className="menu" ref={box}>
    <button className="icon-btn" aria-label="更多选项" ref={trigger} aria-expanded={open}
      aria-controls={open ? id : undefined} onClick={() => setOpen(old => !old)}>
      <CircleEllipsis size={18}/>
    </button>
    {open && <div role="group" className="menu-sheet" id={id} onClick={() => setOpen(false)}>
      <span>MorkSidePad 3.0.0</span>
      {quick ? <button onClick={() => go('display')}>显示与排列</button>
        : <button onClick={() => run('showQuick')}>打开菜单栏面板</button>}
      <button onClick={() => go('connection')}>连接与权限</button>
      <button onClick={() => run('displaySettings')}>系统显示器设置…</button>
      <hr/>
      <button onClick={() => run('quit')}><Power size={14}/>退出 MorkSidePad</button>
    </div>}
  </div>
}
