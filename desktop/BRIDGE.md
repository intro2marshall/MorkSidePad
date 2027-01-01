# MorkSidePad desktop bridge v1

The main webview and the menu view at `?panel=quick` use `invoke('snapshot')`
and `invoke('perform', { action: string, value: string })`. Both return the
same JSON object (not a JSON string). The native owner is authoritative.
Send a plain, localized error on rejection. Use JSON booleans and numbers in
snapshots, string values in actions (including "true" or "false", decimal
integers, or "" for commands without parameters). Empty optional text can be
omitted. Do not send private material, paths or raw diagnostics.

## Rust shell

- Main window 960 × 680 logical points, minimum 820 × 580. Native traffic lights, transparent overlay title bar, no title text. Let webview drag regions move the window.
- Quick panel 344 × 336 or 344 × 514 logical points, no decorations. A persistent preference in this panel remembers expansion. It sends `quickHeight` with 336 or 514 on mount and changes. Keep the top edge fixed.
- Handle `navigate` with one of overview, display, touch, gestures, flick, audio, connection. Show the main window and emit a Tauri event named `navigate` with the page string as payload. Other shell actions are `showQuick`, `hideQuick`, `quit`. When closing or hiding main, end any active flick test or unfinished touch trial.
- Poll only while visible. Never load development state in production.

## Snapshot

Type annotations below are for transport, independent of Swift type names. Read-only values are listed here. Writable fields in the next section are also part of every snapshot.

| Fields | Type and meaning |
| --- | --- |
| phase | offline / connecting / ready / stopping |
| device, host | strings, user-facing tablet name and Mac model. No device IDs. |
| busy, mirrored, wireless, enhanced, paced, systemInput | bool, as in LiveStatus and PanelState |
| touchReady, nextInput, nextRecording | bool, event posting for the current session, Accessibility permission and screen capture permission respectively |
| systemTouchSupported | bool, macOS 27 or newer. The tablet and display still require verification. |
| message | string, native warning if any |
| physical, points, backing | strings for negotiated output pixels, desktop points and Mac backing pixels. Output may be lower than the panel resolution. |
| choices, rates | arrays of available scale and Hz integer values |
| fps, mbps, drops | optional numbers for Mac sending rate, bitrate and dropped frames, averaged or counted over two seconds |
| presentedFps, sampleMs, touchMs | Android render callback rate and receiver window and contact durations in milliseconds. Omit unavailable values. |
| touchFps, coastFps, presentedDrops | Render callback rates during contact or no contact (minimum 250 ms) and estimate of unconfirmed frames |
| wifiStep | idle / pairing / authorizing / starting / live / retrying / returning |
| awaitingUSB | bool. The current USB request is waiting for a decision on the tablet. |
| paired, waitingForUnlock | bool |
| wifiQuality | optional quality label string |
| airSummary, airLabel, airDetail | strings from AirPlayStatus. No airSummary means no AirPlay display. |
| airRetry | bool, retry permitted |
| wakeStatus | notFound / notRegistered / enabled / requiresApproval; omit if unsupported |
| wakeBusy, wakeFailed | bool |
| trialPhase | idle / starting / testing / verified / activating / live |
| trialNote | string |
| canEnable, remembered, remembering, restoring, tunedReceiver, canScroll, upgrade | bool from NativeTrial |
| leaseState | string from GestureLease.state.rawValue |
| leaseSupported | bool, true only for the eligible tablet |
| gestureMask | integer GestureOptions.mask |
| flickSide | 左 / 右 / empty |
| flickArmed, flickGranted, flickTesting, flickBusy, flickManual, flickConflict, flickRoute | bool, busy includes changing, route means route != nil |
| flickFeedback, flickError | strings from feedback and sensorError |
| playing, soundStatus, soundIssue | bool, string, optional error message string |

## Editable fields

Each editable key is also the action with the same spelling. Validate every setting against permitted values and the current session.

| Field | Values |
| --- | --- |
| edge | 左, 右, 上, 下 |
| scale | integers -1 match, -2 touch, 100, 150, 200; obey choices |
| hz | integer in rates, else read-only |
| brightness, warmth | integers 10 to 100, -100 to 100 |
| fastWifi | bool |
| mode | direct / mouse / off |
| delay, scrollPercent | 420 / 560 / 760, 50 to 175 step 5 |
| momentum, holdHint, windowButtons, restorePointer | bool |
| touchKeyboard, keyboardSource, keyboardLayout | bool, mac / tablet, split / full / nine |
| precision, feedback, fastScroll, pacing | bool, bool, bool, 0 / 1 / 2 (TouchLayout) |
| gesturesEnabled | bool, GestureOptions.enabled (not derived mask) |
| style, up, down, spaces | Mac / iPad, each finger count 0 / 3 / 4 |
| macPinch, macSpread, macSwitcher, macEditing, padEditing, padSwitch, padHome, padSwitcher | bool |
| leaseEnabled, flickEnabled, soundEnabled | bool |
| flickScope | 0 / 1 (all / current) |

## Swift commands

| Actions | Native meaning |
| --- | --- |
| connect, usb, stop, receiver | connect(), connect(usbOnly:true), stopConnection(), showReceiver(). The stop action also cancels a pending USB confirmation or disconnects during a Wi-Fi to USB switch. |
| wifi, returnUSB, forgetWifi, cancelWifi, cancelUnlock | connectWireless(), returnToUSB(), forgetWireless(), cancelWireless(), cancelUnlockWait() |
| dismiss, resetTone, compare | clear message, resetTone(), two-display comparison |
| displaySettings, screenSettings, touchSettings | Displays, Screen Recording, Accessibility |
| practice, resetTouch, testGestures | practice window, reset touch + keyboard, gesture tester |
| trialInspect, trialStart, trialManual, trialEnable, trialStop, trialRemember, trialForget, trialClosed | NativeTrial.inspect, start, start(manual:true), enable, stopByUser, remember, forget, settingsClosed |
| flickSend, flickRecall, flickTest, flickEnd, trackpadSettings | manualMove, test(), endTest(), trackpadSettings() |
| soundRetry, airRetry | sound.retry(), airTouch.retry() |
| wake, wakeSettings | boolean string to setEnabled, open login items |

## Wireless first pairing

- Snapshot fields `pairStep` (idle / searching / connecting / compare / waiting / done / failed), `pairCode` (grouped verification digits, not logged), `pairDetail`, `pairName`, `pairDevices` (array of { id: string, name: string }). No active pairing means idle.
- Commands `pairStart`, `pairSelect` (opaque device ID or same-subnet RFC1918 IPv4:port, port 1025…65535), `pairConfirm` (currently displayed verification string), `pairCancel`. Always compare on both devices before confirming. Successful pairing automatically connects.
- `wifiComputerID` is the optional public 12-hex computer identifier. Show only the first six digits for comparison with the name shown on the tablet.

## Regression checks

Run from `desktop/` with Node 22.14 or newer. Use `npm ci`, then `npm test` for the state, display and pairing rules. `npm run build` checks TypeScript and produces the local assets in `dist/`. On macOS with Swift installed, `npm run test:webview` builds these assets and renders them in a nonpersistent, offscreen WKWebView. The test injects a development fixture into the test webview only. No tablet, existing application process, external website, login or production pairing data is involved.

Inspect the generated images under `tests/.build/` for foreground layout regressions. The suite covers all seven desktop pages at 960 × 680 and 820 × 580, light and dark appearance, the 344 × 336 and 344 × 514 menu views, pairing steps, gestures, touch, media, keyboard navigation, presentation statistics and missing permissions. The screenshots have no native title bar. Fixture rates are synthetic and cannot be used for display performance claims. Verify actual operating-system permissions, physical inputs, streaming and cross-launch panel persistence separately in the native application.
