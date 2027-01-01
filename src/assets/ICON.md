# MorkSidePad 图标

3.0.0 使用原项目保留的白底设备图 [PadSide-White.png](PadSide-White.png)。该图由原项目根据笔记本和平板的组合图生成。单层白色背景和图形缩放写在 [icon.json](icon.json) 中。圆角和外缘由系统绘制。

运行 [build-icon.sh](build-icon.sh) 通过 Xcode 的 actool 生成 Assets.car 和 PadSide.icns，同时生成 Tauri 编译所需的小图。程序坞与菜单栏是两套图形，菜单栏沿用 [StatusGlyph.swift](../StatusGlyph.swift) 的紧凑单色轮廓。Android 自适应图标和回退图位于 [res](../tablet/res)。
