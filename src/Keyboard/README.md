# MorkSidePad 的 Mac 端触屏键盘

这组 Swift 文件编译进 MorkSidePad 的 Mac 原生模块。键盘在符合条件的扩展屏上显示，不注册系统输入源，不创建常驻子进程。

## 从手指到输入框

1. 安卓接收端在 PSIME001 会话中用消息 7 报告普通单指点按。无线先用 LANFingerTap 核对完整轨迹，USB 使用独立控制通道。Mac 键盘模式对点按回复 hide，避免触发安卓输入法。
2. PadTextInput 通过辅助功能判断副屏上的可写控件和焦点。首次判断在 85 毫秒后开始。密码、安全输入、锁屏、主屏、镜像或无法确认焦点的场景不展示。浏览器激活较慢时会重试。
3. PadKeyboardSurface 在已有扩展屏创建不会成为键盘焦点的 NSPanel。触点在下半屏时，面板会改到上方。PadKeyboardDock 将既有归一化坐标换到同一套绘制和命中坐标。按键只通过点按消息触发，AppKit 鼠标事件不会输入文字。无线的 PadTextSession.consumeContact 会拦截起点在键盘内的整个接触序列，包括移出区域后的抬手。
4. PadComposition 只保留未选词的拼音或九宫格编码。PadPinyin 按需打开只读索引，处理分词、简拼、九宫格和整句组合。每次选词、输入字符或编辑都立即作用于原输入框，光标和选区由目标应用管理。仅保留最近确认的两个字做本地联想。写入前再次校验原进程、窗口和控件，单次上限为 1,024 个 UTF-16 单元和 4,096 字节。使用辅助功能或发给指定进程的 Unicode 事件，不读取剪贴板。选词不会提交表单。仅在没有待选拼音且用户明确按回车时发送回车。
5. 收起键盘、切换控件、焦点丢失、断连、鼠标接管或屏幕状态变化会结束本次输入。USB 系统直触在面板内会等待最多 395 毫秒，用于区分原生指针和另一路到达的点按。不会保存打字历史。画面仍由原有副屏视频传输。

## USB 直触与键盘分流

从 2.8.1 起，已验证的 USB 接收端版本号达到 23 时，PadUSBText 在键盘出现、消失时发送 0x88 控制帧。会话编号和上下边界来自当前键盘。显示时每 850 毫秒刷新，2,600 毫秒没有刷新便停止拦截后续接触。隐藏时发送清空帧。

安卓端 KeyboardRegion 在按下时决定整次接触是否属于键盘。在键盘内开始的手势不会再发给 HID 或桌面指针。有效短按通过 12 字节的消息 11 送回，Mac 重新确认会话、坐标和序号，再处理按键。过期消息、重复点按和旧版取消消息不能重新打开已关闭的键盘。无线沿用独立的完整手势核对。

## 可选的平板输入法

2.9.0 的安卓接收端在兼容通道上使用消息 13 发送已确认文字、删除、左右移动和回车操作。新会话绑定原始控件，按会话与序号验收。重复、失序、无效、过期的操作不会写入。拼音组字留在输入法本地。默认的 Mac 触屏键盘不依赖平板输入法。

## 数据与构建

基础词表采用 [AOSP PinyinIME 原始数据](https://android.googlesource.com/platform/packages/inputmethods/PinyinIME/+/49aebad1c1cfbbcaa9288ffed5161e79e57c3679/jni/data/rawdict_utf16_65105_freq.txt)，保留 [原始许可与声明](Lexicon/NOTICE)。输入文件 SHA-256 为 `408700f28a56091fa07f3b849a0f134fbfc71e6b2ae9b3f52973a5b076f599ff`。构建脚本合并 [本地补词与权重](Lexicon/extra.tsv)，生成字母、简拼、前缀和九宫格索引。安装资源含只读 SQLite 数据与 NOTICE.Pinyin.txt。实现不含第三方输入法客户端、安装包、界面资源或云端接口。

在开发目录运行 `zsh src/tests/Keyboard/Mobile/check.sh --metrics` 会编译检查程序、生成预览图和原始测量记录。测试面板始终隐藏。PanelTrial.swift 单独编译，常规构建与离屏测试不会运行它。

## 真机测试复现

以下命令只编译独立的临时测试窗口并展示命令行帮助。测试代码不编入正式 App。使用项目根目录已有的开发工具。

~~~sh
dir=build/lan/290/fixture
mkdir -p "$dir"
cat src/tests/Keyboard/Fixture.swift src/tests/Keyboard/Mobile/LiveProbe.swift > "$dir/Fixture.swift"
swiftc -O -swift-version 5 -parse-as-library -D MOBILE_KEYBOARD_TRIAL "$dir/Fixture.swift" -o "$dir/probe"
python3 -B src/tests/Keyboard/Mobile/device.py --help
~~~

真机实测会短暂覆盖副屏并移动鼠标。提前告知正在使用平板的人，确认可测试后，在小米 Pad 6 Pro 横屏、2880 × 1800、两端 3.0.0、自研左右分离布局下运行。无线测试保留 USB 调试线，画面和触控选择无线。每次确认接收端前台、测试窗口焦点、可见键盘和目标位置。测试窗口退出后丢弃临时文本。

~~~sh
python3 -B -u src/tests/Keyboard/Mobile/device.py --confirmed direct selection
python3 -B -u src/tests/Keyboard/Mobile/device.py --confirmed repeat
python3 -B -u src/tests/Keyboard/Mobile/device.py --confirmed guards
~~~

repeat 在同一测试窗口执行四轮。排查切换应用时的首次唤起可用连续两个独立窗口的参数组合 direct cancel，分开记录两种结果。

## 范围

默认左右分离。设置可选全键盘、九宫格，以及原来的平板输入法。当前只响应接收端确认的单指短按，按键角标是符号提示，数字和符号从 123 进入。无语音识别、长按连删、滑行输入、个人词库或云端纠错。双空格键可选中首选词或输入空格。按键、候选和编辑结果由[真机测试脚本](../tests/Keyboard/Mobile/device.py)检查，声音另外验证。
