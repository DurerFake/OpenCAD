# OpenCAD

为 iPhone 设计的离线 DWG / DXF 查看与二维编辑应用。GPL-3.0。当前是开发原型，尚未在 Xcode 或真机上验证，不能用于工程交付。

## 当前代码

- 从“文件”导入本地 DWG、DXF 和二进制 DXF，保存独立原图快照，在 SQLite 中索引项目。没有云端转换服务。
- LibreDWG 0.15 提取模型空间中的直线、圆、圆弧、轻量多段线与三维面边线。Metal 画布提供平移、缩放、旋转、全图和按层隐藏。
- 报告按图层和类型汇总被读取器跳过的顶层对象。库未识别的对象、布局和图块内部可能不在统计内。仅预览线框，不保证原始样式。
- 距离、角度、XY 投影面积使用图纸单位。点选线段顶点进行测量，重叠点可能存在深度歧义。面积适用于按顺序选取的简单多边形。
- 选中水平面直线，可填写 X/Y 位移或输入 `MOVE @120,0`。预览端点数值后确认，修改和撤销历史存入项目数据库。关闭后从“本地项目”重开，重新导入会另建项目。
- 在二维视图中添加手写、箭头、圈选和文字批注。观察三维模型时隐藏批注，点“全图”回到二维视图。每个项目的批注以独立 JSON 文件原子写入，不修改原始图纸。
- **应用未开放导出。** 复杂样图往返仍存在字段差异。测试用写入程序仅用于合成样图。详见 [引擎实测](Docs/Compatibility.md) 和 [开发进度](Docs/Roadmap.md)。

## 在 Mac 上准备工程

需要完整 Xcode、Git、CMake、Ninja 和 XcodeGen。当前工程采用 iOS 16 部署目标，产品验收基准为标准版 iPhone 13。部署版本不等同于对更早机型的硬件限制。

```sh
git submodule update --init Vendor/libredwg
brew install cmake ninja xcodegen
bash Scripts/prepare.sh
xcodebuild -project OpenCAD.xcodeproj -scheme OpenCAD -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
open OpenCAD.xcodeproj
```

在 Signing & Capabilities 中选择个人开发团队和唯一的 Bundle Identifier，选择测试机运行。重新生成工程前请保留本地签名设置。构建工具会下载开源依赖，运行时不需联网。工作流文件可在 macOS runner 上执行无签名编译，当前尚未执行。

## 验收用例

1. 把 `Fixtures/Studio.dwg` 和 `Fixtures/Studio.dxf` 放入 iPhone 本地文件，关闭网络，分别导入。两份合成样图都应显示走线、圆、弧和三维面边线。搜索 OpenCAD 应高亮 Symbols 层的文字。TEXT 和 MTEXT 使用系统字体近似绘制，复杂排版和旧版编码可能有差异。
2. 隐藏 Grid 层，旋转后恢复全图。Model 层三角形的两条直角边长度为 50、20，夹角为 90°。测量时选取实际端点。
3. 点“移动直线”，选 Walls 层直线，输入 `MOVE @120,0`。检查端点 X 增加 120、Y 不变，撤销和重做后从项目列表重开。
4. 分别绘制四类批注，缩放画布，检查标记是否仍跟随选定位置。移动外部原图，退出后重新打开工作副本，确认标记和线条仍在，源文件未修改。请只用可信测试图，当前原生解析器尚未通过完整异常文件测试。

## 依赖与许可

项目按 [GPL-3.0](LICENSE) 发布。Git 子模块 [LibreDWG](https://github.com/LibreDWG/libredwg/tree/a8f182c481137408f413fed77194ef3e1d40c193) 保留上游 GPL-3.0-or-later 声明。对照实验使用 MIT 许可的 [ACadSharp](https://github.com/DomCR/ACadSharp) 和 [ezdxf](https://github.com/mozman/ezdxf)，均不打包进 iPhone 应用。Studio 为本项目合成样图。
