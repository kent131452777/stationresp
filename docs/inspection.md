# 校准前检查波形与台站配置

`inspect-mseed` 将 miniSEED 2/3 记录与 StationXML 的有效时段、采样率和记录单位配对，列出实际连续段、缺口与错误。它解码所选样点并检查时钟；无需先选择去响应频带。

```sh
node bin/stationresp.cjs inspect-mseed tests/reference/anmo.xml --input tests/reference/anmo.mseed -o inspection.json
```

此记录应有 15 条原始记录、6,000 个样点、一个 20 Hz 连续段，`has_errors` 为 `false`。独立程序使用相同参数，把开头替换为 `./stationresp` 或 `./stationresp.exe`。`--input -` 读取二进制标准输入；`--id`、`--from`、`--until` 可限定检查范围。

## 有缺测时继续完成校准

```sh
python tests/archive_reference.py --write-example recordings
node bin/stationresp.cjs inspect-mseed recordings/stations.xml --input recordings/recordings.mseed -o inspection.json
node bin/stationresp.cjs correct-archive recordings/stations.xml --input recordings/recordings.mseed --band 0.02,0.04,4,8 -o calibrated.csv
```

示例由真实 ANMO、COLA 记录分别移除一条原始记录，并打乱排列得到。预检报告列出 29 条记录、11,180 个有效样点、四个连续段。两处 `gap` 分别为 **20.45 秒、20.55 秒**。`correct-archive` 随后按段校准，保留同样的全部样点。[独立对照与样本来源](../tests/reference/inspection/README.md)

[下载 0.10.0 的 inspection-example.zip](https://github.com/kent131452777/stationresp/releases/tag/v0.10.0) 可直接得到输入文件、预检报告和校准结果，解压后无需安装 Python 来准备样例。

`gap` 的起点是前段应有的下一个采样时刻，终点是后段实际开始时刻。跨度的 `first_time`、`last_time` 则都指实际样点，包含最后一个样点。若按跨度调用校准命令，要注意 `--until` 排除终点；需要精确包含最后一点时，可使用 `last_time` 后一纳秒。

## 追溯到具体文件

重复 `--input` 后，顶层 `inputs` 按传入顺序列出编号 `index`（从 1 开始）、文件名 `name`、起始偏移 `byte_offset`、长度 `byte_length`。每个问题增加 `input_index` 和 `file_byte_offset`。例如首文件有 512 字节，问题落在第二个文件的第一个记录头，则问题的 `byte_offset` 为 512，`input_index` 为 2，`file_byte_offset` 为 0。单文件报告保留原字段。[多文件示例](multifile.md)

## 读报告与退出码

顶层 `schema_version` 为 `1`，`record_count`、`sample_count` 表示本次选择的原始记录数与样点数；重叠样点仍计入，并明确报错。`spans` 按来源与 UTC 排序，每段给出源标识、匹配的通道名、首末样点、采样率、样点数、记录数及响应的有效起止时刻。未匹配到的通道与不存在的时间边界使用 JSON `null`。

原始记录内部换机时会切成多个段，因此同一条原始记录可以出现在不同段的 `record_count` 中，顶层只计一次。报告不修改记录、不补缺测、不去重，也不执行频域反卷积；频带和处理时段仍由用户按研究任务选择。

| 退出码 | 含义与下一步 |
| --- | --- |
| `0` | 没有 error；可能有缺口、采样率或配置交接。多个连续段可用 `correct-archive` 处理。 |
| `2` | JSON 已完整输出，但存在 error。根据来源、UTC 和原始字节偏移修正输入后再处理。 |
| `1` | 输入不可读取、记录损坏、参数不合法或无法写出报告。已有输出保持原内容。 |

`metadata` 表示台站配置缺失、同一时刻存在冲突或继承的起止时间不相容；`sample_rate` 表示记录与配置采样率不符；`recorded_unit` 表示响应单位与输入单位不符；`overlap` / `clock_overlap` 表示重复样点或无法连续衔接的时钟。`gap` 为 warning，正常的 `rate_change` / `response_change` 为 info。连续的同类配置问题合并报告，多来源的独立问题会集中列出。换机之前已确定缺失的采样仍会报告为缺口。

## MoonBit API

在 `moon.pkg` 导入 `kent131452777/stationresp/mseed`，解析 StationXML 后调用：

```moonbit
let report = @archive.inspect_archive(inventory, bytes).unwrap()
for span in report.spans {
  println((span.source_id, span.first_time, span.last_time, span.sample_count))
}
```

可选参数为 `source_id`、`from`、`until`、`recorded_unit` 和 `extra_inputs`。库中的样点计数使用 `Int64`；CLI 输出精确的 JSON 整数。不可读档案返回 `Err`，可读档案的配置错误保存在报告的 `issues` 中，汇总到 `has_errors`。
