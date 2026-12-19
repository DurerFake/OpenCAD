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
- C++ 测试检查空间距离 5、夹角 90°、矩形面积 12、平移及无效参数。原生编辑实验使用单一直线和四个其他图元组成的合成图。分别读取 DWG 和 DXF，向右移动 120，先写 DWG，再由 DWG 生成 DXF。四个输出的抽查字段与独立构造的预期相符，两个原文件 SHA-256 不变。尚未验证复杂对象或直接编辑写出 DXF。

## 复跑

将 [LibreDWG 0.15 Windows x64](https://github.com/LibreDWG/libredwg/releases/tag/0.15) 解压到 `.local`。该版本压缩包 SHA-256 为 `d1470a554df855d6adc6423e6e6dc564ff1ac64506d552c34816ce6b454e23da`。需 PowerShell 7、Python 3.12 和 .NET 8 SDK。

```powershell
git submodule update --init Vendor/libredwg
python -m pip install --target .local/compiler ziglang==0.13.0 -r Research/requirements.txt
$env:PYTHONPATH = "$PWD/.local/compiler"
./Scripts/test-windows.ps1 -Compare
```

脚本生成 `.build/results.json`。几何断言或基础 LibreDWG 转换失败会导致脚本失败。复杂图的差异保留在报告中，脚本退出成功不代表所有样图兼容。
