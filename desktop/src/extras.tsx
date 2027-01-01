import { useEffect, useRef } from 'react'
import { ArrowLeftRight, AudioLines, CornerUpLeft, Laptop, Speaker, Tablet, Touchpad, Volume2 } from 'lucide-react'
import { air, deviceName, hostName } from './contract'
import { Heading, Panel, Preference, Row, Segmented, Warning } from './controls'
import { Arrangement } from './overview'
import { useSession } from './session'

export function Flick() {
  const {s, run, go} = useSession()
  const status = s.flickTesting ? '试滑中' : !s.flickEnabled ? '已关闭' : !s.flickRoute ? '等待连接'
    : !s.flickGranted ? '需授权' : s.flickArmed ? '已开启' : '已暂停'
  const direction = s.flickSide ? '四指向' + s.flickSide + '滑到副屏，向' + (s.flickSide === '左' ? '右' : '左') + '滑回主屏。'
    : s.flickRoute ? '请先把副屏放在主屏左侧或右侧。' : '连接扩展显示器后，可在 Mac 触控板上四指横滑移窗。'
  const testing = useRef(false)
  useEffect(() => { testing.current = s.flickTesting }, [s.flickTesting])
  useEffect(() => () => { if (testing.current) run('flickEnd') }, [run])
  return <>
    <Arrangement flick/>
    <Heading aside={status}>Mac 触控板</Heading>
    <Panel>
      <Preference label="四指移窗" field="flickEnabled" icon={Touchpad} detail={direction}
        disabled={s.flickTesting || s.flickBusy}/>
      <Row label="移动范围" icon={ArrowLeftRight} detail={s.flickScope === 0
        ? '移动当前桌面的所有普通窗口，包含副屏上原有的窗口。' : '点选一个窗口，再向另一块屏幕四指滑动。'}>
        <Segmented label="移动范围" value={s.flickScope} options={[[0, '所有窗口'], [1, '仅当前窗口']]}
          onChange={v => run('flickScope', v)} disabled={s.flickBusy}/>
      </Row>
      {s.flickTesting ? <Row label="正在试滑" detail={s.flickError || s.flickFeedback || '在 Mac 触控板上四指横滑，试滑不会移动窗口。'}/>
        : !s.flickGranted ? <Row label="需要辅助功能权限" detail="请允许 MorkSidePad 移动窗口。">
          <button className="btn" onClick={() => run('touchSettings')}>打开辅助功能…</button>
        </Row>
        : s.flickError ? <Row label="无法识别手势" detail={s.flickError}/>
        : s.flickConflict ? <Row label="已暂停四指移窗" detail="切换桌面的手势冲突。请检查「轻扫切换全屏显示应用程序」。">
          <button className="btn" onClick={() => run('trackpadSettings')}>触控板设置…</button>
        </Row>
        : <Row label={s.flickFeedback || '试滑检测只显示方向，不会移动窗口。'} className="quiet"/>}
      <div className="actions panel-actions">
        <button className="btn primary" disabled={!s.flickManual} onClick={() => run('flickSend')}><Tablet size={16}/>移到副屏</button>
        <button className="btn" disabled={!s.flickManual} onClick={() => run('flickRecall')}><CornerUpLeft size={16}/>移回主屏</button>
        <button className="btn" disabled={s.flickBusy || (!s.flickRoute && !s.flickTesting)} onClick={() => { testing.current = true; run('flickTest') }}>
          {s.flickTesting ? '结束试滑' : '试滑检测'}
        </button>
      </div>
    </Panel>
    <div className="actions below">
      {!s.flickSide && <button className="btn" onClick={() => go('display')}>调整副屏位置</button>}
      <button className="btn" onClick={() => run('displaySettings')}>系统显示器设置…</button>
    </div>
  </>
}

export function Audio() {
  const {s, run} = useSession()
  return <>
    <Panel>
      <Preference label="声音跟随屏幕焦点" icon={Volume2} field="soundEnabled"
        detail="点击窗口时切换输出，仅移动指针不会切换。"/>
      <Row label="当前声音输出" icon={AudioLines} detail={air(s) ? '请在 Mac 控制中心的「声音」中查看输出设备。' : s.soundStatus}>
        <span className="reading">{air(s) ? '由 macOS 管理' : s.playing ? deviceName(s) : hostName(s)}</span>
      </Row>
    </Panel>
    {s.soundIssue && <div className="below">
      <Warning>{s.soundIssue}</Warning>
      <div className="actions below">
        <button className="btn" onClick={() => run('soundRetry')}>重试</button>
        <button className="btn" onClick={() => run('screenSettings')}>录屏与系统录音…</button>
      </div>
    </div>}
    <Heading>声音如何切换</Heading>
    <Panel>
      <Row icon={Laptop} label="Mac 主屏" detail="点击主屏上的窗口，声音切回 Mac。断开连接后自动恢复。"/>
      <Row icon={Tablet} label="平板" detail="点击副屏上的窗口，声音切到平板。支持 USB 和局域网无线。"/>
      <Row icon={Speaker} label="多个应用同时播放" detail="内建扬声器的声音一起切换，包括后台音乐。耳机和外接音箱保留原输出。"/>
    </Panel>
    <p className="below hint">声音跟随功能需要 macOS 14.2 或更高版本及系统录音权限。声音只发送给当前连接的平板，不使用麦克风，也不会保存录音。</p>
  </>
}
