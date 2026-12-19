# OpenCAD

为 iPhone 设计的离线 DWG / DXF 查看与二维编辑应用。GPL-3.0。当前是开发原型，已配置 Xcode 构建和模拟器测试，尚未在实体 iPhone 上验证，不能用于工程交付。

## 当前代码

- 从“文件”导入本地 DWG、DXF 和二进制 DXF，保存独立原图快照，在 SQLite 中索引项目。没有云端转换服务。
- 首页内置四份离线示例。选择“平面图与三维面”试用 DWG，或在 DXF 示例上检查中文文字、嵌套图块和网格。
- LibreDWG 0.15 提取模型空间中的直线、圆弧、圆、平面椭圆、常规与轻量多段线、平面 SOLID、嵌套图块和三维面。Metal 画布支持深度测试、三角与四边网格、平移、缩放、旋转、全图和按层隐藏。
- 报告按图层和类型汇总跳过的对象。库未识别的对象、布局和外部引用可能不在统计内。实体建模数据、细分曲面和原始样式仍有限制。
- 距离、角度、XY 投影面积使用图纸单位。点选线段顶点进行测量，重叠点可能存在深度歧义。面积适用于按顺序选取的简单多边形。
- 在“绘制”面板用坐标或命令绘制直线、矩形和圆。选中水平面直线，可移动、复制、删除、旋转、缩放、偏移或镜像。旋转和缩放以起点为基准。预览数值后确认，修改和撤销历史存入项目数据库。关闭后从“本地项目”重开，重新导入会另建项目。
- 在二维视图中添加手写、箭头、圈选和文字批注。观察三维模型时隐藏批注，点“全图”回到二维视图。每个项目的批注以独立 JSON 文件原子写入，不修改原始图纸。
- **有限的副本导出。** 无几何修改时可以原样复制 DWG 或 DXF。文本 DXF 的直线移动、旋转、缩放只替换对应坐标字段。部分标准直线支持复制、偏移、镜像和普通阵列导出，分配新编号并重读核对后才交付。修改后的 DWG、跨格式转换和其他未通过验证的写入会被阻止。详见 [引擎实测](Docs/Compatibility.md) 和 [开发进度](Docs/Roadmap.md)。

### 直线阵列

在“编辑 → 创建或修改阵列”点选一条二维直线。矩形阵列设置行列数和间距，环形阵列设置圆心和有符号总角度，路径阵列输入相对源起点的折线顶点（例如 `100,0 100,50`）。总数含源直线，限制为 2 至 4096。沿路径等距排列时，旋转角度取当前路径段相对首段的方向变化。

关联模式下，点选成员可重新设置参数，修改源直线会同步更新副本。关闭关联并确认后，各副本可以独立编辑。每条源直线当前只支持一组关联阵列。关联阵列仅保存到项目，尚不能编辑图纸自带的原生关联阵列。普通阵列允许导出至原格式文本 DXF，限模型空间标准直线、ASCII 图层名及无扩展属性的简单记录。

## 在 Mac 上准备工程

需要完整 Xcode、Git、CMake、Ninja 和 XcodeGen。当前工程采用 iOS 16 部署目标，产品验收基准为标准版 iPhone 13。部署版本不等同于对更早机型的硬件限制。

```sh
git submodule update --init Vendor/libredwg
brew install cmake ninja xcodegen
bash Scripts/prepare.sh
bash Scripts/check-build.sh 'generic/platform=iOS Simulator'
bash Scripts/check-build.sh test
open OpenCAD.xcodeproj
```

在 Signing & Capabilities 中选择个人开发团队和唯一的 Bundle Identifier，选择测试机运行。重新生成工程前请保留本地签名设置。构建工具会下载开源依赖，运行时不需联网。[GitHub Actions](https://github.com/DurerFake/OpenCAD/actions/workflows/check.yml) 在 macOS 上执行无签名编译和模拟器测试。

## 验收用例

1. 把 `Fixtures/Studio.dwg` 和 `Fixtures/Studio.dxf` 放入 iPhone 本地文件，关闭网络，分别导入。两份合成样图都应显示走线、圆、弧和三维面边线。搜索 OpenCAD 应高亮 Symbols 层的文字。TEXT 和 MTEXT 使用系统字体近似绘制，复杂排版和旧版编码可能有差异。
2. 隐藏 Grid 层，旋转后恢复全图。Model 层三角形的两条直角边长度为 50、20，夹角为 90°。测量时选取实际端点。
3. 点“编辑”再选“单条直线”，选 Walls 层直线，输入 `MOVE @120,0`。检查端点 X 增加 120、Y 不变，撤销和重做后从项目列表重开。双线模式依次选择两条直线，指定要移动的端点，预览修剪、延伸、等距倒角或圆角。双线修改目前仅保存在项目中。
4. 分别绘制四类批注，缩放画布，检查标记是否仍跟随选定位置。移动外部原图，退出后重新打开工作副本，确认标记和线条仍在，源文件未修改。请只用可信测试图，当前原生解析器尚未通过完整异常文件测试。

## 依赖与许可

项目按 [GPL-3.0](LICENSE) 发布。Git 子模块 [LibreDWG](https://github.com/LibreDWG/libredwg/tree/a8f182c481137408f413fed77194ef3e1d40c193) 保留上游 GPL-3.0-or-later 声明。对照实验使用 MIT 许可的 [ACadSharp](https://github.com/DomCR/ACadSharp) 和 [ezdxf](https://github.com/mozman/ezdxf)，均不打包进 iPhone 应用。Studio 为本项目合成样图。
