import { useState } from 'react'
import { Airplay, CheckCircle2, KeyRound, Radio, ShieldCheck, Tablet, Usb, Wifi } from 'lucide-react'
import {
  air, busy, desktopPoints, deviceName, metric, modeLabel, outputPixels, pairing, ready, shortComputerName, statusLabel,
  touchLabel, usbTransition, validAddress, windowRate, wirelessVerification,
} from './contract'
import { Confirm, Heading, Panel, Row, Segmented, Toggle } from './controls'
import { AirCard } from './overview'
import { useSession } from './session'

function Pairing() {
  const {s, run, pending} = useSession()
  const [address, setAddress] = useState('')
  const [invalid, setInvalid] = useState(false)
  const title = {
    idle: '', searching: '选择平板', connecting: '正在建立安全连接', compare: '核对两端校验码',
    waiting: '等待平板确认', done: '配对完成', failed: '未能完成配对',
  }[s.pairStep ?? 'idle']
  const searching = s.pairStep === 'searching'
  const code = s.pairCode ?? ''
  const compare = s.pairStep === 'compare'
  const failed = s.pairStep === 'failed'
  const discovered = s.pairDevices ?? []
  return <Panel className="pairing">
    <Row label={title} icon={searching ? Radio : KeyRound}
      detail={s.pairDetail || (searching ? '请在平板点「添加电脑」→「无线配对」，并确保两端位于同一局域网。' : s.pairName)}>
      <button className="btn" disabled={pending} onClick={() => run('pairCancel')}>{failed ? '关闭' : '取消配对'}</button>
    </Row>
    {searching && <>
      {discovered.length === 0 && <div className="searching" role="status"><span className="spinner"/>正在查找附近的平板…</div>}
      {discovered.map(d => <Row icon={Tablet} label={d.name} key={d.id}>
        <button className="btn primary" aria-label={'选择 ' + d.name} disabled={pending}
          onClick={() => run('pairSelect', d.id)}>选择</button>
      </Row>)}
      <details className="manual">
        <summary>找不到平板？手动输入地址</summary>
        <form onSubmit={event => {
          event.preventDefault()
          if (!validAddress(address)) { setInvalid(true); return }
          run('pairSelect', address.trim())
        }}>
          <input type="text" value={address} onChange={event => { setAddress(event.target.value); setInvalid(false) }}
            spellCheck="false" autoCorrect="off" autoCapitalize="none" autoComplete="off" maxLength={24}
            placeholder="平板显示的地址和端口" aria-label="平板地址和端口" aria-invalid={invalid}/>
          <button className="btn" type="submit" disabled={pending}>连接</button>
        </form>
        <p className={'hint ' + (invalid ? 'invalid' : '')} role={invalid ? 'alert' : undefined}>
          {invalid ? '请输入同一网段的私有 IPv4 地址，端口范围为 1025 至 65535。' : '按平板显示的格式填写，例如 192.168.1.10:54321。'}
        </p>
      </details>
    </>}
    {(compare || s.pairStep === 'waiting') && <div className="verification">
      {s.pairName && <strong>{s.pairName}</strong>}
      {code && <div className="code" aria-label="配对校验码">{code}</div>}
      <p>{compare ? '请逐组对照平板上的校验码。任意一位不同，请取消配对。' : '请在平板核对校验码并确认。'}</p>
      {compare && <button className="btn primary" disabled={pending || !code}
        onClick={() => run('pairConfirm', code)}>一致，确认配对</button>}
    </div>}
    {failed && <div className="panel-actions">
      <button className="btn" onClick={() => run('pairStart')} disabled={pending}>重新查找</button>
    </div>}
  </Panel>
}

function Wireless() {
  const {s, run, pending} = useSession()
  const live = ready(s)
  const showingPair = pairing(s) || s.pairStep === 'failed'
  const onWifi = live && s.wireless
  const changing = pending || busy(s)
  const code = shortComputerName(s)
  if (showingPair) return <Pairing/>
  const step = s.wifiStep
  const note = s.waitingForUnlock ? '请解锁平板。若未自动恢复，请在平板上全屏打开 MorkSidePad。'
    : step === 'retrying' ? '暂时保留窗口位置，请让平板回到 MorkSidePad。'
    : step === 'pairing' ? '请保留 USB 数据线，并在平板上全屏打开 MorkSidePad。'
    : step === 'authorizing' ? wirelessVerification(s)?.detail ?? '请保持两端解锁。'
    : step === 'starting' ? '正在等待第一帧画面。'
    : onWifi ? '现在可以拔线。切回 USB 前请用数据线连接当前平板。'
    : live && !s.enhanced ? '请先更新平板上的 MorkSidePad，再通过 USB 配对无线。'
    : s.paired ? '在平板上选择「' + (code || '这台 Mac') + '」，两端需在同一局域网。'
    : live ? '通过 USB 配对并切换到无线。若平板已选其他电脑，请在平板上确认切换。'
    : '两端连接同一 Wi-Fi，在平板点「添加电脑」→「无线配对」。'
  return <Panel>
    <Row label={step && !['idle', 'live'].includes(step) ? statusLabel(s) : '局域网无线'} icon={Wifi} detail={note}>
      {s.waitingForUnlock
        ? <button className="btn" disabled={pending} onClick={() => run('cancelUnlock')}>取消自动恢复</button>
        : ['retrying', 'pairing', 'authorizing'].includes(step)
        ? <button className="btn" disabled={pending} onClick={() => run('cancelWifi')}>
            {step === 'retrying' ? '停止重连' : '取消连接'}
          </button>
        : onWifi ? <button className="btn" disabled={changing} onClick={() => run('returnUSB')}>切回 USB</button>
        : live || s.paired ? <button className="btn primary" disabled={changing || (live && !s.enhanced)}
            onClick={() => run('wifi')}>{live ? s.paired ? '切换到无线' : '配对并切换' : '无线连接'}</button>
        : <button className="btn primary" disabled={changing} onClick={() => run('pairStart')}>开始无线配对</button>}
    </Row>
    {s.paired && <Row icon={ShieldCheck} label={code || '这台 Mac'} detail="已配对 · 可在平板上手动选择电脑">
      {!onWifi && <Confirm title="从这台 Mac 移除无线配对？" message="移除后，需要再次通过局域网或 USB 配对才能无线连接。"
        accept="移除配对" trigger="移除配对…" disabled={changing} onAccept={() => run('forgetWifi')} destructive/>}
    </Row>}
    <Row label="无线画面" detail={onWifi ? '断开无线后可切换模式。'
      : s.fastWifi ? '最高 144 fps，取决于平板设置、解码能力和网络状况。' : '最高 60 fps，节省带宽和电量。'}>
      <Segmented label="无线画面" value={s.fastWifi} options={[[false, '标准'], [true, '高刷']]}
        disabled={changing || onWifi} onChange={v => run('fastWifi', v)}/>
    </Row>
    {s.wifiQuality && onWifi && <p className="panel-note">{s.wifiQuality}</p>}
  </Panel>
}

function WakeSettings() {
  const {s, run} = useSession()
  const status = s.wakeStatus
  if (!status) return null
  return <>
    <Row label="AirPlay 后台唤醒" detail={status === 'notFound'
      ? '将 MorkSidePad 安装到「应用程序」后可开启。'
      : '登录助手会在后台运行。连接 AirPlay 扩展屏时，它会启动 MorkSidePad 处理触控。'}>
      {status === 'requiresApproval'
        ? <button className="btn" disabled={s.wakeBusy} onClick={() => run('wake', false)}>取消启用</button>
        : <Toggle label="AirPlay 后台唤醒" value={status === 'enabled'} disabled={status === 'notFound' || s.wakeBusy}
            onChange={value => run('wake', value)}/>}
    </Row>
    {(status === 'requiresApproval' || s.wakeFailed) && <Row label={s.wakeFailed ? '更改失败，请检查后台运行权限。' : '等待系统允许后台运行。'}>
      <button className="btn" onClick={() => run('wakeSettings')}>登录项与扩展…</button>
    </Row>}
  </>
}

function Sampling() {
  const {s} = useSession()
  const sample = s.sampleMs && s.sampleMs > 0 ? '采样时长 ' + (s.sampleMs / 1000).toFixed(1) + ' 秒' : ''
  const hasFeedback = s.presentedFps != null
  const pixels = outputPixels(s)
  return <>
    <Heading>连接详情</Heading>
    <Panel className="performance">
      <Row label="显示模式"><span>{modeLabel(s)}</span></Row>
      <Row label="传输方式"><span>{s.wireless ? 'Wi-Fi · TLS 1.3' : s.paced ? 'USB · 帧同步' : 'USB · 直连'}</span></Row>
      <Row label={s.mirrored ? '主屏桌面空间' : '副屏桌面空间'}><span>{desktopPoints(s) || '等待检测'}</span></Row>
      {!s.mirrored && <>
        <Row label="Mac 渲染分辨率"><span>{s.backing && s.backing !== '—' ? s.backing + ' 像素' : '等待检测'}</span></Row>
        <Row label="输出分辨率"><span>{pixels ? pixels + ' 像素' : '等待检测'}</span></Row>
        <Row label="副屏刷新率"><span>{s.hz > 0 ? s.hz + ' Hz' : '等待检测'}</span></Row>
      </>}
      <Row label="触控方式"><span>{touchLabel(s)}</span></Row>
    </Panel>
    <Heading aside="每 2 秒统计一次">Mac 发送</Heading>
    <Panel className="performance">
      <Row label="发送帧率"><span>{metric(s.fps, 'fps')}</span></Row>
      <Row label="平均码率"><span>{metric(s.mbps, 'Mbit/s')}</span></Row>
      <Row label="发送端丢帧"><span>{metric(s.drops, '帧', 0)}</span></Row>
    </Panel>
    <p className="hint below">画面静止时发送帧率会下降。{!s.mirrored && '副屏刷新率表示 Mac 设置的显示模式。'}</p>
    <Heading aside={sample}>平板渲染帧率（回调）</Heading>
    <Panel className="performance">
      {hasFeedback ? <>
        <Row label="整个采样时段"><span>{metric(s.presentedFps, 'fps')}</span></Row>
        <Row label="手指接触时" detail={s.touchMs != null ? '累计接触 ' + Math.round(s.touchMs) + ' 毫秒' : undefined}>
          <span>{windowRate(s, true)}</span>
        </Row>
        <Row label="手指未接触时"><span>{windowRate(s, false)}</span></Row>
        <Row label="未确认呈现（估算）"><span>{metric(s.presentedDrops, '帧', 0)}</span></Row>
      </> : <Row label="暂无平板渲染数据" detail="请在平板上连续滑动几秒。部分设备无法提供渲染回调。"/>}
    </Panel>
    {hasFeedback && <p className="hint below">统计平板解码器报告的渲染帧数。接触时段包括按住和滑动，未接触时段包括惯性滚动和静止画面。部分 Android 版本会漏报回调，未确认的帧也可能已经显示。</p>}
  </>
}

export function Connection() {
  const {s, run, pending} = useSession()
  const live = ready(s)
  const changing = busy(s) || pending
  const usb = usbTransition(s)
  return <>
    {air(s) ? <AirCard/> : usb ? <Panel>
      <Row icon={Usb} label={usb.title} detail={usb.detail}>
        <button className="btn" disabled={pending} onClick={() => run('stop')}>{usb.cancel}</button>
      </Row>
    </Panel> : <>
      {live && <Panel>
        <Row label={deviceName(s)} icon={Tablet} detail={statusLabel(s)}>
          {!s.wireless && <button className="btn" disabled={changing} onClick={() => run('receiver')}
            title="通过 USB 把平板上的 MorkSidePad 切回前台">重新打开副屏</button>}
          <button className="btn" disabled={changing} onClick={() => run('stop')}>断开连接</button>
        </Row>
      </Panel>}
      <Wireless/>
      {!live && <Panel>
        <Row icon={Usb} label="USB 数据线"
          detail="在平板上打开 MorkSidePad，开启「USB 调试」并允许这台 Mac 连接。">
          <button className="btn" onClick={() => run('usb')} disabled={changing}>使用 USB</button>
        </Row>
      </Panel>}
      {live && <Sampling/>}
    </>}
    <Heading>AirPlay</Heading>
    <Panel>
      {!air(s) && <Row icon={Airplay} label="用作扩展显示器"
        detail="在平板上打开「接收 AirPlay」。在 Mac 控制中心的「屏幕镜像」中选择平板，按提示完成配对并选择扩展显示。"/>}
      <WakeSettings/>
      <p className="panel-note">只接收 AirPlay 画面时，Mac 无需安装客户端。自动关联蓝牙直触需要在 macOS 27 或更高版本上运行 MorkSidePad，完成蓝牙和无线配对，并将平板横放用作扩展屏。</p>
    </Panel>
    <Heading>Mac 权限</Heading>
    <Panel>
      <Row icon={s.nextRecording ? CheckCircle2 : ShieldCheck} label="录屏与系统录音"
        detail={s.nextRecording ? '已允许录屏。声音跟随功能可能还需系统录音授权。' : 'USB 和局域网无线投屏需要录屏权限。AirPlay 由系统处理。'}>
        <button className="btn" onClick={() => run('screenSettings')}>录屏设置…</button>
      </Row>
      <Row icon={s.nextInput ? CheckCircle2 : ShieldCheck} label="辅助功能"
        detail={s.nextInput ? '已允许辅助功能。' : s.touchReady
          ? '已允许发送触控事件。移窗和识别输入框还需辅助功能权限。'
          : '请允许辅助功能，以使用兼容触控、屏幕键盘和移窗。'}>
        <button className="btn" onClick={() => run('touchSettings')}>辅助功能…</button>
      </Row>
    </Panel>
  </>
}
