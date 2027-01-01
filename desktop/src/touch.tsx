import { useEffect } from 'react'
import { Bluetooth, Hand, Keyboard, Pointer, RotateCcw, Wifi } from 'lucide-react'
import { air, busy, editable, nativeTouch, padGestures, ready, touchLabels, type Snapshot } from './contract'
import { Confirm, Heading, LinkRow, Panel, Preference, Row, Segmented, Slider, Warning } from './controls'
import { AirCard } from './overview'
import { useSession } from './session'

const trialLabels = {
  idle: '待验证', starting: '准备验证', testing: '正在验证', verified: '验证通过', activating: '正在启用', live: '已启用',
}
const directions = {
  direct: '轻点选择，双击打开，单指滑动滚动。按住约 0.2 秒再移动可拖放，原地长按打开右键菜单。',
  mouse: '单指点按或直接拖动，双指滑动滚动。适合画笔、框选和精细调整。',
  off: '平板只显示画面。可通过 Mac 键鼠操作，随时在这里恢复触控。',
}
const paceNotes = [
  '触摸时优先响应，停手后恢复平稳显示。',
  '解码后立即显示，画面剧烈变化时可能跳帧。',
  '增加少量缓冲，优先保持画面连续。',
]
const modes = Object.entries(touchLabels).map(([v, label]) => [v, label] as const)

function NativeTouch() {
  const {s, run, pending} = useSession()
  if (s.systemTouchSupported === false) return <>
    <Heading>蓝牙系统直触</Heading>
    <Panel>
      <Row icon={Bluetooth} label="需要 macOS 27 或更高版本" detail="当前系统可使用兼容触控和鼠标拖动。"/>
    </Panel>
  </>
  const connected = ready(s) && s.enhanced
  const disabled = !editable(s) || !s.enhanced || s.upgrade || pending
  const running = s.trialPhase !== 'idle'
  const live = s.trialPhase === 'live'
  const label = !ready(s) ? '等待 USB 连接' : !s.enhanced || s.upgrade ? '需更新平板端'
    : s.restoring && !live ? '正在恢复直触' : trialLabels[s.trialPhase]
  const detail = !ready(s) ? '请用 USB 连接平板，横向扩展桌面，并在两端完成蓝牙配对。'
    : !s.enhanced ? '请在平板安装新版 MorkSidePad 后重新连接。'
    : s.trialNote || '请将平板横放，并在两端完成蓝牙配对。'
  return <>
    <Heading aside={label}>蓝牙系统直触</Heading>
    <Panel>
      <Row icon={Bluetooth} label={live ? '系统直触已验证' : 'USB 画面与蓝牙触控'} detail={detail}>
        <div className="actions">
          {running ? <>
            {s.trialPhase === 'verified' && <button className="btn primary" disabled={!s.canEnable}
              onClick={() => run('trialEnable')}>本次启用</button>}
            <button className="btn" onClick={() => run('trialStop')}>
              {live ? '停用' : s.restoring ? '取消恢复' : '结束验证'}
            </button>
          </> : <>
            {s.remembered && <button className="btn" disabled={disabled}
              onClick={() => run('trialManual')}>重新验证</button>}
            <button className="btn primary" disabled={disabled} onClick={() => run('trialStart')}>
              {s.remembered ? '恢复直触' : '开始验证'}
            </button>
          </>}
        </div>
      </Row>
      {s.remembered ? <Row label="重连后自动恢复直触" detail="仅在已验证的设备、触摸屏和显示模式匹配时生效。">
        <Confirm title="忘记直触验证？" message="不会移除蓝牙或无线配对。下次使用系统直触时，需要在平板上重新验证。"
          accept="忘记验证" trigger="忘记验证…" onAccept={() => run('trialForget')} destructive/>
      </Row> : null}
      {live && s.tunedReceiver && !s.restoring && (s.canRemember ?? !s.remembered) && <Row label="下次连接"
        detail={s.remembered ? '保留之前的验证，同时记住这次通过验证的显示模式。' : '记住已验证的平板，重连后自动恢复直触。'}>
        <button className="btn" disabled={s.remembering} onClick={() => run('trialRemember')}>
          {s.remembering ? '正在保存…' : s.remembered ? '记住此显示模式' : '记住这台平板'}
        </button>
      </Row>}
      {connected && s.tunedReceiver && (!running || live) && <>
        <Row label="画面响应" detail={paceNotes[s.pacing]}>
          <Segmented label="画面响应" value={s.pacing} options={[[0, '自动'], [1, '低延迟'], [2, '平稳']]}
            onChange={value => run('pacing', value)}/>
        </Row>
        {s.canScroll && live && <Preference field="fastScroll" label="单指高刷滚动" disabled={!s.touchReady}
          detail={!s.touchReady ? '请先允许兼容触控。' : '快速上下滑动通过 USB 滚动。按住再拖动可保留原生手势，绘图时建议关闭。'}/>}
        <Preference field="precision" label="菜单栏精确点按"
          detail={s.precision ? '按住查看放大图，左右微调后松手。向下滑出取消。' : undefined}/>
        <Preference field="feedback" label="轻点时显示触点"/>
      </>}
    </Panel>
  </>
}

function KeyboardSettings() {
  const {s, run} = useSession()
  return <>
    <Heading aside={!s.nextInput ? '需要辅助功能权限' : undefined}>屏幕键盘</Heading>
    <Panel>
      <Preference icon={Keyboard} label="手指点输入框时显示键盘" field="touchKeyboard"/>
      {s.touchKeyboard && <>
        <Row label="输入方式" detail={s.keyboardSource === 'tablet' ? '在平板输入法选词后，写入当前 Mac 输入框。' : '移动鼠标或触控板可收起键盘。'}>
          <Segmented label="输入方式" value={s.keyboardSource}
            options={[['mac', 'MorkSidePad'], ['tablet', '平板输入法']]} onChange={v => run('keyboardSource', v)}/>
        </Row>
        {s.keyboardSource === 'mac' && <Row label="默认布局">
          <Segmented label="默认布局" value={s.keyboardLayout}
            options={[['split', '左右分离'], ['full', '全键盘'], ['nine', '九宫格']]} onChange={v => run('keyboardLayout', v)}/>
        </Row>}
      </>}
    </Panel>
  </>
}

export function Touch() {
  const {s, run} = useSession()
  const inspect = ready(s) && s.systemTouchSupported !== false && s.enhanced && !s.wireless && s.mode === 'direct'
  const direct = nativeTouch(s)
  const canPost = s.touchReady || (!ready(s) && s.nextInput)
  useEffect(() => {
    if (!inspect) return
    run('trialInspect')
    return () => run('trialClosed')
  }, [inspect, run])

  if (air(s)) return <>
    <AirCard/>
    {s.systemTouchSupported !== false && <p className="below hint">平板允许重连并保持蓝牙在线时，同一台 Mac 默认可在 3 分钟内恢复直触。离开接收页或锁屏会断开。</p>}
  </>
  return <>
    <Panel>
      {direct
        ? <Row icon={Pointer} label="系统直触" detail="点按和长按交给 macOS 处理，已启用的平板手势仍由 MorkSidePad 识别。停用后可切回兼容触控。"/>
        : <>
          <Row icon={Pointer} label="触控方式">
            <Segmented label="触控方式" options={modes} value={s.mode}
              disabled={busy(s)} onChange={v => run('mode', v)}/>
          </Row>
          <p className="panel-note">{directions[s.mode]}</p>
        </>}
      {!direct && s.mode !== 'off' && !canPost &&
        <Row label="兼容触控需要辅助功能权限">
          <button className="btn" onClick={() => run('touchSettings')}>打开辅助功能…</button>
        </Row>}
      {s.wireless && s.mode !== 'off' && <Row icon={Wifi} label="局域网无线不支持蓝牙系统直触"
        detail={s.systemTouchSupported === false ? '蓝牙系统直触需要 macOS 27 或更高版本。'
          : '切回 USB，选择「兼容触控」后，可在支持的平板上验证蓝牙系统直触。'}/>}
    </Panel>
    {!s.wireless && s.mode === 'direct' && <NativeTouch/>}
    {!direct && s.mode !== 'off' && <>
      <Heading>点按与滚动</Heading>
      <Panel>
        <Row label="长按时间">
          <span className="reading">{s.delay} 毫秒</span>
          <Segmented label="长按时间" value={s.delay} options={[[420, '短'], [560, '标准'], [760, '长']]}
            onChange={v => run('delay', v)}/>
        </Row>
        <Row label="滚动速度"><Slider label="滚动速度" field="scrollPercent" min={50} max={175} step={5}/></Row>
        {s.mode === 'direct' && <>
          <Preference field="momentum" label="惯性滚动"/>
          <Preference field="holdHint" label="长按时显示进度环"/>
          <Preference field="windowButtons" label="放大窗口按钮并显示分屏选项"/>
        </>}
        <Preference field="restorePointer" label="触摸结束后将鼠标放回原位"/>
        <Row label="触控练习" detail="在独立窗口练习点按、滚动和拖放。">
          <button className="btn" disabled={!editable(s) || !s.touchReady} onClick={() => run('practice')}>在副屏练习…</button>
        </Row>
      </Panel>
    </>}
    {s.mode !== 'off' && <KeyboardSettings/>}
    <Heading>更多设置</Heading>
    <Panel>
      <LinkRow go="gestures" label="平板手势" icon={Hand}>三指、四指与五指</LinkRow>
      <Row icon={RotateCcw} label="恢复触控默认值">
        <Confirm title="恢复默认触控设置？" message="点按、滚动、手势和屏幕键盘设置将恢复为默认值。"
          trigger="恢复默认值…" accept="恢复默认值" onAccept={() => run('resetTouch')} destructive/>
      </Row>
    </Panel>
  </>
}

function Stroke({field, label}: {field: 'up' | 'down' | 'spaces', label: string}) {
  const {s, run} = useSession()
  return <Row label={label}>
    <Segmented label={label} value={s[field]} options={[[0, '关闭'], [3, '三指'], [4, '四指']]} onChange={v => run(field, v)}/>
  </Row>
}

function Xiaomi({s}: {s: Snapshot}) {
  if (!s.leaseSupported && !s.leaseEnabled && !s.leaseState?.includes('恢复')) return null
  const eligible = editable(s) && !s.wireless && s.enhanced && s.leaseSupported && padGestures(s)
  const status = s.leaseState?.includes('恢复') ? s.leaseState : s.wireless ? '无线连接不改系统设置'
    : !ready(s) ? '等待 USB 连接' : !padGestures(s) ? '请先开启平板手势' : s.leaseState
  return <>
    <Heading aside={status}>小米系统手势</Heading>
    <Panel>
      <Preference field="leaseEnabled" label="USB 连接时暂停小米多指手势"
        disabled={!eligible && !s.leaseEnabled}
        detail="仅在已验证的平板全屏显示副屏时，临时暂停三指截屏、分屏并切换导航方式。切走、锁屏或断开后恢复。"/>
    </Panel>
  </>
}

export function Gestures() {
  const {s, run, go} = useSession()
  const enabled = s.mode !== 'off' && s.gesturesEnabled
  return <>
    {s.mode === 'off' && <Warning>请先在<button className="inline-link" onClick={() => go('touch')}>触控</button>中打开触控。</Warning>}
    <Panel>
      <Preference label="使用平板多指手势" icon={Hand} field="gesturesEnabled" disabled={s.mode === 'off'}/>
      {enabled && <Row label="操作习惯">
        <Segmented label="操作习惯" value={s.style} options={[['Mac', 'Mac 手势'], ['iPad', 'iPad 手势']]}
          onChange={v => run('style', v)}/>
      </Row>}
    </Panel>
    {enabled && <>
      <Heading aside={<button className="text-btn" disabled={!editable(s) || !s.gestureMask || (!s.wireless && !s.enhanced)} onClick={() => run('testGestures')}>
        在平板检测手势…
      </button>}>三指与四指</Heading>
      <Panel>
        <Stroke field="up" label="上滑 · 调度中心"/>
        <Stroke field="down" label="下滑 · 当前 App 窗口"/>
        {s.style === 'Mac' ? <>
          <Stroke field="spaces" label="左右滑 · 切换桌面空间"/>
          <Preference field="macPinch" label="四指捏合 · 应用列表"/>
          <Preference field="macSpread" label="四指张开 · 显示桌面"/>
          <Preference field="macSwitcher" label="四指捏合并停顿 · 切换器"/>
          <Preference field="macEditing" label="三指捏合、张开 · 拷贝、粘贴"/>
        </> : <>
          <Preference field="padEditing" label="三指编辑手势"
            detail="左滑或轻点两次撤销，右滑重做。捏合拷贝，张开粘贴。"/>
          <Preference field="padSwitch" label="四指左右滑 · 切换应用"/>
          <Preference field="padHome" label="四指捏合 · 显示桌面"/>
          <Preference field="padSwitcher" label="四指捏合并停顿 · 切换器"/>
        </>}
      </Panel>
      {s.gestureMask === 0 && <p className="below hint">打开至少一项操作后，才能检测手势。</p>}
      {(s.style === 'Mac' ? s.macEditing : s.padEditing) &&
        <p className="below hint">编辑手势只作用于副屏上已获得焦点、支持该命令的窗口。</p>}
    </>}
    <Xiaomi s={s}/>
    {enabled && s.gestureMask !== 0 && <>
      <Heading aside="仅局域网无线">五指手势</Heading>
      <Panel>
        <Row label="左滑、右滑 · 移动全部窗口" detail="左滑移到平板，右滑移回 Mac。需要辅助功能权限。"/>
        <Row label="上滑 · 切换复制与扩展" detail="复制时会在平板上显示 Mac 内建主屏。"/>
      </Panel>
    </>}
    <p className="hint below">启用手势后，若系统拦截多指操作，可在平板上用返回键或返回手势打开快捷操作。Mac 触控板的四指移窗请前往
      <button className="inline-link" onClick={() => go('flick')}>四指移窗</button>设置。</p>
  </>
}
