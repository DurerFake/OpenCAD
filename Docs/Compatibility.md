# 文件兼容性实验

## Windows 实测

在 Windows x64 使用 LibreDWG 0.15、Zig 0.13、.NET SDK 8.0.428、ACadSharp 3.8.67、ezdxf 1.4.5。完整数据见 [results.json](results.json)。

| 输入 | LibreDWG → DWG / DXF | ACadSharp → DWG / DXF |
|---|---|---|
| 合成基础 DXF | 一致 / 一致 | 一致 / 一致 |
| 合成二进制 DXF | 一致 / 一致 | 一致 / 一致 |
| 合成基础 DWG | 一致 / 一致 | 一致 / 一致 |
| 2000/Line.dwg | 一致 / 一致 | 一致 / 一致 |
| 2018/Arc.dwg | 一致 / 一致 | 一致 / 一致 |
| example_2018.dwg | 差异 / 一致 | 差异 / 差异 |
| example_2000.dxf | 差异 / 差异 | 差异 / 差异 |

“一致”仅表示检查的模型空间实体字段多重集合一致。比较类型、图层、部分坐标、名称、角度、文字及轻量多段线顶点等，数值保留六位小数。DWG 先用 LibreDWG 转成 DXF 再用 ezdxf 读取，因此没有独立验证 DWG 解码。LibreDWG 的 DWG 输出指定 R2000，ACadSharp 使用库默认输出，版本差异也会影响结果。这份统计不能作为引擎优劣排名。

初始基础 DXF 的头部引用未定义的 ISO-25 样式，ACadSharp 写 DWG 两次报错。生成器改为显式引用 Standard 后重测，共 21 组抽查一致、7 组差异。部分差异可能是默认值表达不同。重点追踪 ACAD_TABLE 插入坐标归零、INSERT 名称变空及 LIGHT 缺失。ezdxf 还报告过重复句柄和块结束符异常。需用桌面 CAD 核对对象关联和实际显示。

## 原生读取与编辑

- C/C++ 读取器对 7 个文件完成非空几何检查。Studio 两种格式均产生 661 条预览线段并提取 Symbols 层的 OpenCAD 文本。生成该 DWG 时 LibreDWG 报告句柄 0x1F 未解析，故它只用于预览测试。
- example_2018.dwg 返回警告码 4，即未处理的类。当前报告不是完整对象清单。曲线采用固定角度细分，超过预览容量会停止载入。
- C++ 测试检查空间距离 5、夹角 90°、矩形面积 12、平移及无效参数。原生编辑实验使用单一直线和四个其他图元组成的合成图。分别读取 DWG 和 DXF，向右移动 120，直接写出 DWG 和 DXF。四个输出的抽查字段与独立构造的预期相符，两个原文件 SHA-256 不变。该试验未验证复杂对象，应用不会据此开放通用写入。

## 文本 DXF 新增图元

在有模型空间记录、图层表和安全编号范围的 AC1015、AC1018、AC1021、AC1024、AC1027、AC1032 文本文件中，按模型空间归属追加 LINE、CIRCLE、ARC 或 LWPOLYLINE，单次最多 10,000 个对象。检查已有编号、引用及 $HANDSEED，保留原文件范围缓存。旧版文件限 ASCII 图层名。矩形按闭合多段线写入，圆保留圆心和输入半径，曲线预览分段数不参与参数比较。导出副本必须经本地读取器重开复核。DWG 暂不支持新增图元。

混合样本基于 Layers.dxf，独立构造编号 46 至 4A 的两条直线、半径 0.1 的真彩色圆、矩形和带凸度及变宽的开放多段线。ezdxf 审计参考文件时读取了 14 个模型空间对象，报告 0 个错误及 0 项修复。模拟器测试 testNativeGeometryExport 将导出文件统一为 LF 后与参考文件的 SHA-256 对照。此用例未覆盖所有版本和桌面 CAD 显示效果。

圆弧测试以 Layers.dxf 为底图，追加跨零短弧和三点长弧。参考文件经 ezdxf 检查，11 个模型空间对象、0 个错误、0 项修复。圆角根据两条直线的切点确定逆时针起止角。重读时要求圆心和半径相同，起止角和扫过角的误差小于 1e-13 弧度。

## AC1015 同格式直线写回

此测试独立于上方 28 组格式转换。Formats/DWGPatch.c 使用 LibreDWG 解码出的对象地址和公共字段长度定位坐标，验证原记录长度、类型、起终点、尾部字段与 CRC16，只在内存副本内替换坐标并更新对象 CRC。记录长度保持不变，原图和其余对象不重写。应用重开候选副本，比较线段、图层、文字、面片、多段线和解析警告后才允许交付。

Windows 合成样图 Studio.dwg 中，将 #3B 向右平移 120，将 #3E 绕起点旋转 90°。6010 字节中 15 字节发生变化，均位于这两个对象的坐标和校验字段内。LibreDWG 重新读取无警告，ACadSharp 直接读取两个 DWG，核对了 19 个模型空间对象的编号、类型、图层及所有直线端点。另测拒绝原校验值损坏、记录截断、坐标编码超长、非有限值、未知编号和含尺寸图。原文件 SHA-256 保持一致。

此项验证尚未覆盖全部 DWG 版本、桌面 CAD 重生成、缩略图与范围缓存、隐含约束或第三方自定义对象。测试中的尺寸 DWG 从合成 DXF 临时生成，转换器提示未解析编号 0x1F，仅用于预览与拒绝写回测试。

## 图层状态与配色

Layers.dxf 与由它临时转换的 R2000 DWG 均保留关闭、冻结、锁定和不可见标记。两者均读取 9 段可切换图层的线，跳过单独设为不可见的第 10 段。测试还核对了嵌套图层和随块色。旧版转换时 LibreDWG 提示未解析编号 0x1F，Services 图层从索引 3 变为 253，真彩色 #3377AA 变为索引色 #527CA5。该临时 DWG 只用于读取测试，不用于证明无损转换。

## 复跑

将 [LibreDWG 0.15 Windows x64](https://github.com/LibreDWG/libredwg/releases/tag/0.15) 解压到 `.local`。该版本压缩包 SHA-256 为 `d1470a554df855d6adc6423e6e6dc564ff1ac64506d552c34816ce6b454e23da`。需 PowerShell 7、Python 3.12 和 .NET 8 SDK。

```powershell
git submodule update --init Vendor/libredwg
python -m pip install --target .local/compiler ziglang==0.13.0 -r Research/requirements.txt
$env:PYTHONPATH = "$PWD/.local/compiler"
./Scripts/test-windows.ps1 -Compare
```

脚本生成 `.build/results.json`。几何断言或基础 LibreDWG 转换失败会导致脚本失败。复杂图的差异保留在报告中，脚本退出成功不代表所有样图兼容。
