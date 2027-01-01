import {
  Airplay, ArrowLeft, ArrowRight, CheckCircle2, Hand, Monitor, Pointer, RotateCcw, Usb,
  Volume2, Wifi, type LucideIcon,
} from 'lucide-react'
import {
  air, availableRates, busy, canSwitch, deviceName, dimensions, editable, hostName, modeLabel, positionLabel, positions,
  desktopPoints, mirrorHint, outputPixels, padGestures, ready, scaleLabel, statusLabel, tempLabel, touchLabel,
  usbTransition, wirelessTouch, wirelessVerification, type Scale,
} from './contract'
import { Heading, LinkRow, Panel, Picker, Row, ScalePicker, Segmented, Slider } from './controls'
import { Laptop, Tablet } from './devices'
import { useSession } from './session'

export function AirCard() {
  const {s, run} = useSession()
  return <Panel>
    <Row icon={Airplay} label={s.airSummary} detail="切换连接方式前，请在 Mac 控制中心结束屏幕镜像。">
      <button className="btn" onClick={() => run('displaySettings')}>系统显示器设置…</button>
    </Row>
    <Row label={s.airLabel ?? '蓝牙直触'} detail={s.airDetail}>
      {s.airRetry && <button className="btn" onClick={() => run('airRetry')}>重新检测</button>}
    </Row>
  </Panel>
}

function SetupRow({title, detail, icon: Icon, page}: {
  title: string, detail: string, icon: LucideIcon, page?: 'display'
}) {
  const {go} = useSession()
  return <button className="setup-row" onClick={() => go(page ?? 'connection')}>
    <Icon size={21} aria-hidden="true" className="row-icon"/>
    <div><strong>{title}</strong><p className="hint">{detail}</p></div>
    <ArrowRight size={17}/>
  </button>
}

export function Overview() {
  const {s, run, go, pending} = useSession()
  const live = ready(s)
  const connected = live || air(s)
  const usb = usbTransition(s)
  const changing = pending || busy(s)
  const button = s.wireless ? '切回 USB' : s.paired ? '切换到无线' : '配对并切换'
  const waiting = s.waitingForUnlock || changing
  const verifying = wirelessVerification(s)
  return <>
    <Panel className={'hero ' + (connected ? '' : 'empty')}>
      <div className="hero-picture"><Tablet/></div>
      <div className="hero-content">
        <h2 title={connected ? deviceName(s) : undefined}>
          {usb ? usb.title : verifying ? verifying.title : connected ? deviceName(s) : waiting ? statusLabel(s) : '连接 Android 平板'}
        </h2>
        {usb ? <>
          <p>{usb.detail}</p>
          <div className="actions">
            <button className="btn" disabled={pending} onClick={() => run('stop')}>{usb.cancel}</button>
          </div>
        </> : verifying ? <>
          <p role="status">{verifying.detail}</p>
          <div className="actions">
            <button className="btn" disabled={pending} onClick={() => run('cancelWifi')}>取消连接</button>
            <button className="btn" onClick={() => go('connection')}>连接详情</button>
          </div>
        </> : air(s) ? <>
          <p>{s.airSummary}</p>
          <strong>{s.airLabel}</strong>
          <div className="actions">
            <button className="btn primary" onClick={() => go('connection')}>连接详情</button>
            <button className="btn" onClick={() => run('displaySettings')}>显示器设置…</button>
          </div>
        </> : live ? <>
          <p>{modeLabel(s)}{!s.mirrored && '  ·  ' + positionLabel(s)}</p>
          <strong>{dimensions(s) || '正在读取显示模式…'}</strong>
          <div className="actions">
            {canSwitch(s)
              ? <button className="btn primary" disabled={pending}
                  title={s.wireless ? '请先用 USB 连接当前平板' : wirelessTouch(s)}
                  onClick={() => run(s.wireless ? 'returnUSB' : 'wifi')}>{button}</button>
              : <button className="btn primary" onClick={() => go('connection')}>连接详情</button>}
            <button className="btn" disabled={changing} onClick={() => run('stop')}>断开连接</button>
          </div>
        </> : <>
          <p>{s.waitingForUnlock ? '平板解锁后会尝试自动重连。'
            : s.paired ? '在同一局域网打开平板端，或接入 USB 数据线。'
            : '在 Android 12 或更高版本的平板上打开 MorkSidePad。'}</p>
          <div className="actions">
            {waiting ? <button className="btn primary" onClick={() => go('connection')}>查看连接进度</button> : <>
              <button className="btn primary" disabled={changing} onClick={() => {
                if (s.paired) run('wifi')
                else { go('connection'); run('pairStart') }
              }}>{s.paired ? '无线连接' : '无线配对'}</button>
              <button className="btn" disabled={changing} onClick={() => run('usb')}>使用 USB</button>
            </>}
          </div>
        </>}
      </div>
    </Panel>
    {live ? <>
      <Heading>当前设置</Heading>
      <Panel className="summary">
        <LinkRow label="界面大小" go="display" icon={Monitor}>{s.mirrored ? '复制主屏' : scaleLabel(s)}</LinkRow>
        <LinkRow label="触控方式" go="touch" icon={Pointer}>{touchLabel(s)}</LinkRow>
        <LinkRow label="平板手势" go="gestures" icon={Hand}>
          {padGestures(s) ? s.style + ' 手势' : '已关闭'}
        </LinkRow>
        <LinkRow label="声音输出" go="audio" icon={Volume2}>
          {s.playing ? deviceName(s) : s.soundIssue ? '需要检查' : hostName(s)}
        </LinkRow>
      </Panel>
    </> : air(s) ? <>
      <Heading>AirPlay 连接</Heading>
      <AirCard/>
    </> : <>
      <Heading>连接方式</Heading>
      <Panel className="setup">
        <SetupRow title="局域网无线" icon={Wifi}
          detail={s.paired ? '在平板上选择这台 Mac，连接时无需插线。' : '连接同一 Wi-Fi，在平板点「添加电脑」→「无线配对」。'}/>
        <SetupRow title="USB 数据线" icon={Usb} detail="在平板打开 MorkSidePad，开启「USB 调试」并允许这台 Mac 连接。"/>
        <SetupRow title="AirPlay" icon={Airplay} detail="平板打开「接收 AirPlay」，在 Mac 控制中心选择「屏幕镜像」。"/>
      </Panel>
      {(!s.nextRecording || !s.nextInput) && <button className="text-btn below" onClick={() => go('connection')}>
        <CheckCircle2 size={16}/>检查录屏和辅助功能权限
      </button>}
    </>}
  </>
}

export function Arrangement({flick = false}: {flick?: boolean}) {
  const {s} = useSession()
  const direction = flick ? s.flickSide || s.edge : s.edge
  const vertical = direction === '上' || direction === '下'
  const padFirst = direction === '左' || direction === '上'
  const pad = <div className="device-art pad-art">
    <Tablet selected={ready(s) && !flick}/>
    <span title={deviceName(s)}>{deviceName(s)}</span>
  </div>
  const mac = <div className="device-art mac-art">
    <Laptop/>
    <span title={hostName(s)}>{hostName(s)}  ·  主屏</span>
  </div>
  return <Panel className={'arrangement ' + (vertical ? 'vertical ' : '') + (ready(s) ? '' : 'empty')}>
    {padFirst ? pad : mac}
    {flick && !vertical && <div className="transfer" aria-hidden="true">
      {padFirst ? <ArrowLeft size={26}/> : <ArrowRight size={26}/>}
      {padFirst ? <ArrowRight size={20}/> : <ArrowLeft size={20}/>}
    </div>}
    {padFirst ? mac : pad}
  </Panel>
}

const edgeItems = Object.entries(positions).map(([v, label]) => [v, label] as const)
const scalePresets: readonly (readonly [Scale, string])[] = [[100, '原始大小'], [-1, '与主屏一致'], [-2, '触控优先']]

export function Display() {
  const {s, run, go, pending} = useSession()
  const disabled = pending || !editable(s)
  const rates = availableRates(s)
  const currentRate = s.hz > 0 ? s.hz + ' Hz' : '等待检测'
  const fallback = !rates.includes(s.hz)
  const rateOptions = rates.map(r => [r, r + ' Hz'] as const)
  const advanced = !scalePresets.some(([v]) => v === s.scale)
  const scaleItems = scalePresets.map(([v, label]) => [v, label, !s.choices.includes(v)] as const)
  if (air(s)) return <AirCard/>
  if (ready(s) && s.mirrored) return <>
    <Panel>
      <Row icon={Monitor} label="正在复制主屏" detail={mirrorHint(s)}/>
      <Row label="主屏桌面空间" detail={desktopPoints(s) || '等待读取'}>
        <button className="btn" onClick={() => run('displaySettings')}>系统显示器设置…</button>
      </Row>
    </Panel>
  </>
  return <>
    <Arrangement/>
    <Heading aside={ready(s) ? modeLabel(s) : '连接后可调整'}>{deviceName(s)}</Heading>
    <Panel className="display-settings">
      <Row label="副屏位置">
        <Segmented className="edge" label="副屏位置" value={s.edge} options={edgeItems} disabled={disabled}
          onChange={v => run('edge', v)}/>
      </Row>
      <Row label="输出分辨率" detail={ready(s) ? '根据平板尺寸和解码能力自动选择。' : undefined}>
        <span className="reading">{outputPixels(s) || (ready(s) ? '等待检测' : '连接后自动检测')}</span>
      </Row>
      <Row label="界面大小">
        {advanced
          ? <ScalePicker/>
          : <Segmented label="界面大小" className="scale" value={s.scale} options={scaleItems} disabled={disabled}
              onChange={v => run('scale', v)}/>}
      </Row>
      <Row label="副屏刷新率" detail={rates.length > 1 ? '切换会重连，平板设置和解码能力可能限制刷新率。' : undefined}>
        {rates.length > 1
          ? rates.length <= 3 && !fallback
            ? <Segmented label="副屏刷新率" className="rate" value={s.hz}
                options={rateOptions} disabled={disabled} onChange={v => run('hz', v)}/>
            : <Picker label="副屏刷新率" value={s.hz}
                options={fallback ? [[s.hz, currentRate + '（当前）', true], ...rateOptions] : rateOptions}
                disabled={disabled} onChange={v => run('hz', v)}/>
          : <span className="reading">{ready(s) ? currentRate : '连接后自动检测'}</span>}
      </Row>
    </Panel>
    {ready(s) && s.wireless && <p className="below hint">
      断开无线后，可在<button className="inline-link" onClick={() => go('connection')}>连接</button>中选择标准或高刷模式。
    </p>}
    <Heading>文字与图标</Heading>
    <Panel>
      <Row label="全部缩放选项" detail={desktopPoints(s)}><ScalePicker/></Row>
      <Row label="两屏对比" detail="在两块屏幕上显示相同的文字和图标，7 秒后隐藏。">
        <button className="btn" disabled={disabled} onClick={() => run('compare')}>开始对比</button>
      </Row>
    </Panel>
    <p className="below hint">「与主屏一致」按两块屏幕的实际尺寸换算。平板上报的密度不准确时，文字大小可能略有差异。</p>
    <Heading aside={<button className="text-btn" disabled={disabled || (s.brightness === 100 && s.warmth === 0)}
      onClick={() => run('resetTone')}><RotateCcw size={14}/>还原</button>}>副屏画面</Heading>
    <Panel>
      <Row label="软件亮度"><Slider label="软件亮度" field="brightness" min={10} max={100} disabled={disabled}/></Row>
      <Row label="色温"><Slider label="色温" field="warmth" min={-100} max={100} disabled={disabled} format={tempLabel}/></Row>
    </Panel>
    <div className="actions below">
      <button className="btn" onClick={() => run('displaySettings')}>系统显示器设置…</button>
      {!ready(s) && <button className="btn primary" onClick={() => go('connection')}>连接平板</button>}
    </div>
  </>
}
