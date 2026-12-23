# 分文件下载的波形怎样一起校准

从 [Maule 三分量样例](https://github.com/kent131452777/stationresp/releases/download/v0.10.0/multifile-example.zip) 开始。将对应系统的独立程序放入解压目录。Windows 用户把下列命令开头换为 `./stationresp.exe`，使用单文件脚本时换为 `node stationresp.cjs`。

```sh
./stationresp inspect-mseed anmo.xml --input BHZ.mseed --input BH1.mseed --input BH2.mseed -o my-report.json
./stationresp correct-zne anmo.xml --input BHZ.mseed --input BH1.mseed --input BH2.mseed --channels IU.ANMO.00.BH1,IU.ANMO.00.BH2,IU.ANMO.00.BHZ --band 0.02,0.04,4,8 -o my-zne.csv
```

报告中三个通道的采样率均为 20 Hz。第二条命令把三支仪器的 10,800 个计数还原为 3,600 个时刻的地面速度，单位为 m/s。换成自己的资料时先看报告中的通道名、采样率和连续时段，按仪器与研究频段选择四个带通拐点。示例频带只用于这批记录。

## 按任务选命令

| 手里的文件 | 命令与选择 | 产物 |
| --- | --- | --- |
| 同一通道的相邻时段 | `correct-mseed`，有其他通道时指定 `--id` | 一条连续波形，可用 `--context` 从相邻文件取得事件余量 |
| 不同通道或多个台站 | `correct-archive` | 各通道按连续时段编号 |
| 同站同位置的三支仪器 | `correct-zne --channels …` | 共同连续时段内的向上、北、东分量 |
| 三支仪器各自有缺测 | `correct-zne-archive --channels …` | 每个共同连续时段一组三分量 |

以上四条命令都支持 `--format sac -o 新目录`。多文件的 [SAC 清单](sac.md) 和[预检报告](inspection.md#追溯到具体文件)共用输入编号。按编号可以区分来自不同目录的同名文件。清单只记录文件名，保留输入文件与命令可复现整次处理。

## 哪些边界会影响结果

- 每个 `--input` 对应一个非空文件，文件名中可以有逗号、空格和中文。StationXML 仍是一份，需覆盖选中通道和时段。清单或任意一份波形可用 `-` 从标准输入读取，整条命令限一次。
- 文件可混用 miniSEED 2 和 3。每个文件从记录头开始，到完整记录结束。读取每份文件时单独检查记录边界，截断会给出文件编号、文件名和该文件中出错记录的起始字节。偏移从 0 开始。
- 程序按实际样点时间排序，输入次序不决定通道方向。连续样点跨文件一起去均值、加窗和去响应。重叠记录仍会报告，重复给出同一个文件会造成重叠。缺测不补零，分段规则见[响应与数据约定](response.md)。
- 一次调用把输入载入内存，波形文件总计最多 2,147,483,647 字节。实际能处理的规模还受解码样点、FFT 工作空间、输出格式与可用内存限制。选时间窗可以减少处理的样点，仍需扫描所有记录头。

## MoonBit

在 `moon.pkg` 导入 `"kent131452777/stationresp" @station` 和 `"kent131452777/stationresp/mseed" @archive`。下面的 `xml` 是 XML 文本，`bhz`、`bh1` 和 `bh2` 分别是三个文件的 `Bytes`。

```moonbit
let inventory = @station.parse_oriented(xml).unwrap()
let trace = @archive.calibrate_zne(
  inventory, bhz,
  ["IU.ANMO.00.BH1", "IU.ANMO.00.BH2", "IU.ANMO.00.BHZ"],
  { low_stop: 0.02, low_pass: 0.04, high_pass: 4.0, high_stop: 8.0 },
  extra_inputs=[bh1, bh2],
).unwrap()
println(trace.times.length())
```

`extra_inputs` 接受 `Array[Bytes]`，省略时只读第一个缓冲区。库的 `InspectionIssue.byte_offset` 按参数顺序累计。某文件内的偏移等于该值减去排在它之前的所有输入长度。

## 复现实验

仓库中的 [ANMO 原始下载与独立参考](../tests/reference/zne/) 保留了地震波形、StationXML、来源和校验值。运行以下命令可生成三个样例文件并复测，目标目录需尚不存在。

```sh
python tests/multifile_reference.py --write-example anmo-files
python tests/multifile_reference.py
```

测试还在三支仪器各自不同的记录边界分卷，以打乱的顺序读取六份文件。完整事件逐点对照独立参考，CSV 同时与单文件结果逐字节比较。两组[人工移除完整记录的实验](../tests/reference/zne-archive/)分别保留 2,900 和 3,216 个共同采样时刻。安装 ObsPy 后加 `--obspy` 可以读回三组实验导出的 21 个 SAC 文件。
